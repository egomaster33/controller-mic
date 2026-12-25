// GFN Push to Talk: while the talk button is held (and GeForce NOW is in front),
// the macOS default input is the built-in mic; on release the previous input returns.
import AppKit
import Carbon.HIToolbox
import CoreAudio
import GameController
import IOKit.hid
import ServiceManagement

let env = ProcessInfo.processInfo.environment
let micUID = env["PTT_MIC_UID"] ?? "BuiltInMicrophoneDevice"
let gfnBundleID = "com.nvidia.gfnpc.mall"
let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/GFNPushToTalk.log")

func log(_ s: String) {
    let line = "\(Date()) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
}

// MARK: Core Audio
func addr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}
func defaultInput() -> AudioDeviceID {
    var a = addr(kAudioHardwarePropertyDefaultInputDevice), d = AudioDeviceID(0), n = UInt32(4)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &d)
    return d
}
@discardableResult func setDefaultInput(_ dev: AudioDeviceID) -> Bool {
    var a = addr(kAudioHardwarePropertyDefaultInputDevice), d = dev
    return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, 4, &d) == noErr
}
func uid(_ d: AudioDeviceID) -> String {
    var a = addr(kAudioDevicePropertyDeviceUID), s: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
    guard AudioObjectGetPropertyData(d, &a, 0, nil, &n, &s) == noErr, let s else { return "" }
    return s.takeRetainedValue() as String
}
func device(uid want: String) -> AudioDeviceID? {
    var a = addr(kAudioHardwarePropertyDevices), n = UInt32(0)
    let sys = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr else { return nil }
    var ds = [AudioDeviceID](repeating: 0, count: Int(n) / 4)
    guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ds) == noErr else { return nil }
    return ds.first { uid($0) == want }
}

// MARK: DualShock 4 light
/// Writes the light color straight to the controller. GCDeviceLight reports success
/// here but the light never changes, so HID output reports are used instead.
final class DS4Light {
    typealias RGB = (UInt8, UInt8, UInt8)
    private let q = DispatchQueue(label: "ds4light")
    private var timer: DispatchSourceTimer?
    private var pads: [IOHIDDevice] = []
    private var old: RGB = (0, 0, 0)

    /// Re-sent 10x a second so a game changing the color can't hide that the mic is live.
    func hold(_ c: RGB, thenRestore o: RGB) {
        q.async { [self] in
            guard timer == nil else { return }
            let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
            IOHIDManagerSetDeviceMatchingMultiple(m, [0x05C4, 0x09CC].map { [kIOHIDVendorIDKey: 0x054C, kIOHIDProductIDKey: $0] } as CFArray)
            pads = ((IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>) ?? []).filter { IOHIDDeviceOpen($0, 0) == kIOReturnSuccess }
            old = o
            log("LED live, pads: \(pads.count), results: \(pads.map { send($0, c) })")
            let t = DispatchSource.makeTimerSource(queue: q)
            t.schedule(deadline: .now() + 0.1, repeating: 0.1)
            t.setEventHandler { [self] in pads.forEach { _ = send($0, c) } }
            t.resume(); timer = t
        }
    }
    func release() {
        q.sync {
            guard let t = timer else { return }
            t.cancel(); timer = nil
            log("LED restored to \(old), results: \(pads.map { send($0, old) })")
            pads.forEach { IOHIDDeviceClose($0, 0) }
            pads = []
        }
    }
    private func send(_ d: IOHIDDevice, _ c: RGB) -> IOReturn {
        // Flag 0x02 = "light color only", so rumble is left alone.
        if IOHIDDeviceGetProperty(d, kIOHIDTransportKey as CFString) as? String == "USB" {
            var p = [UInt8](repeating: 0, count: 32)
            p[0] = 0x05; p[1] = 0x02; (p[6], p[7], p[8]) = c
            return IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, 0x05, p, p.count)
        }
        var p = [UInt8](repeating: 0, count: 78)
        p[0] = 0x11; p[1] = 0xC0; p[3] = 0x02; (p[8], p[9], p[10]) = c
        var crc: UInt32 = 0xFFFF_FFFF    // Bluetooth reports end in a CRC32
        for x in [0xA2] + p[0..<74] {
            crc ^= UInt32(x)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 != 0 ? 0xEDB8_8320 : 0) }
        }
        crc = ~crc
        for i in 0..<4 { p[74 + i] = UInt8(truncatingIfNeeded: crc >> (8 * UInt32(i))) }
        return IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, 0x11, p, p.count)
    }
}

final class App: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    var restoreUID: String?          // non-nil while talking
    var hotKey: EventHotKeyRef?
    var signals: [DispatchSourceSignal] = []
    let pads = ["Touchpad click", "Share", "D-pad up", "D-pad down", "D-pad left", "D-pad right", "None"]
    var pad: String { UserDefaults.standard.string(forKey: "pad") ?? pads[0] }
    var toggleMode: Bool { UserDefaults.standard.bool(forKey: "toggle") }
    var gfnInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == gfnBundleID }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        recoverFromCrash()
        installSafetyStops()
        refresh()
        if CommandLine.arguments.contains("--selftest") { selftest(); return }

        if CommandLine.arguments.contains("--ledtest") { ledtest(); return }

        installKeyHandler()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        frontChanged()

        GCController.shouldMonitorBackgroundEvents = true
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            if let c = n.object as? GCController { self?.attach(c) }
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in self?.stopTalking() }
        GCController.controllers().forEach(attach)

        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume(); signals.append(src)
        }
        if CommandLine.arguments.contains("--enable-login") { setLogin(true) }
        log("started")
    }
    func applicationWillTerminate(_ n: Notification) { stopTalking() }

    // MARK: controller LED (85% blue while the mic is live, previous color afterwards)
    let led = DS4Light()
    func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(1, v.isFinite ? v : 0)) * 255) }
    func setLED(live: Bool) {
        if live {
            let old = GCController.controllers().compactMap { $0.light?.color }.first
            led.hold((0, 0, 217), thenRestore: old.map { (byte($0.red), byte($0.green), byte($0.blue)) } ?? (23, 8, 3))
        } else { led.release() }
    }

    // MARK: safety
    /// If the app was killed while live, the mic is still the default input: put the old one back.
    func recoverFromCrash() {
        let d = UserDefaults.standard
        guard let old = d.string(forKey: "liveRestore"), let mic = d.string(forKey: "liveMic") else { return }
        if uid(defaultInput()) == mic {
            guard let dev = device(uid: old), setDefaultInput(dev) else { log("RECOVERY FAILED"); NSSound.beep(); return }
            log("recovered input after unclean exit -> \(old)")
        }
        d.removeObject(forKey: "liveRestore"); d.removeObject(forKey: "liveMic")
    }
    /// Never stay live across sleep, screen lock or a user switch.
    func installSafetyStops() {
        let c = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            c.addObserver(self, selector: #selector(safetyStop), name: n, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(safetyStop), name: Notification.Name("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
    }
    @objc func safetyStop() { stopTalking() }

    // MARK: talk state
    func button(_ down: Bool) {
        if toggleMode {
            if down { restoreUID == nil ? startTalking() : stopTalking() }
        } else { down ? startTalking() : stopTalking() }
    }
    func startTalking() {
        guard restoreUID == nil else { return }
        guard let mic = device(uid: micUID) else { log("mic not found"); NSSound.beep(); return }
        let before = defaultInput()
        guard before != mic else { return }   // already on the mic: leave it alone
        let old = uid(before)
        // Saved before switching, so a crash can't leave the mic on for good.
        UserDefaults.standard.set(old, forKey: "liveRestore"); UserDefaults.standard.set(micUID, forKey: "liveMic")
        if setDefaultInput(mic) { restoreUID = old; setLED(live: true); log("talk ON") } else { log("switch failed") }
        refresh()
    }
    func stopTalking() {
        guard let u = restoreUID else { return }
        // If the input was changed by hand while talking, respect that.
        if uid(defaultInput()) == micUID {
            guard let d = device(uid: u) ?? device(uid: "BlackHole2ch_UID"), setDefaultInput(d) else {
                // Still on the mic: keep the light and icon showing live. Pressing again retries.
                log("RESTORE FAILED, mic still live"); NSSound.beep(); return
            }
            log("talk OFF -> \(uid(d))")
        }
        restoreUID = nil
        UserDefaults.standard.removeObject(forKey: "liveRestore"); UserDefaults.standard.removeObject(forKey: "liveMic")
        setLED(live: false)
        refresh()
    }

    // MARK: keyboard (` key, claimed only while GeForce NOW is in front)
    func installKeyHandler() {
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, e, ctx in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().button(GetEventKind(e) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
    @objc func frontChanged() {
        if gfnInFront {
            if hotKey == nil {
                let r = RegisterEventHotKey(UInt32(kVK_ANSI_Grave), 0, EventHotKeyID(signature: 0x50545421, id: 1), GetApplicationEventTarget(), 0, &hotKey)
                log("GeForce NOW in front, key registered: \(r == noErr)")
            }
        } else {
            if let h = hotKey { UnregisterEventHotKey(h); hotKey = nil }
            stopTalking()
        }
    }

    // MARK: controller
    func attach(_ c: GCController) {
        guard let g = c.extendedGamepad else { return }
        log("controller: \(c.vendorName ?? "?") touchpad: \(g is GCDualShockGamepad || g is GCDualSenseGamepad)")
        func bind(_ b: GCControllerButtonInput?, _ name: String) {
            // Stop macOS from treating Share as a screenshot gesture when it is the talk button.
            if name == "Share" { b?.preferredSystemGestureState = pad == "Share" ? .disabled : .enabled }
            b?.pressedChangedHandler = { [weak self] _, _, down in
                guard let self, self.pad == name else { return }
                if down && !self.gfnInFront { return }
                self.button(down)
            }
        }
        bind((g as? GCDualShockGamepad)?.touchpadButton ?? (g as? GCDualSenseGamepad)?.touchpadButton, "Touchpad click")
        bind(g.buttonOptions, "Share")
        bind(g.dpad.up, "D-pad up"); bind(g.dpad.down, "D-pad down")
        bind(g.dpad.left, "D-pad left"); bind(g.dpad.right, "D-pad right")
    }

    // MARK: menu
    func refresh() {
        let on = restoreUID != nil
        item.button?.image = NSImage(systemSymbolName: on ? "mic.fill" : "mic.slash", accessibilityDescription: on ? "Talking" : "Muted")
        let m = NSMenu()
        m.addItem(withTitle: on ? "Mic is LIVE" : "Push to talk is off", action: nil, keyEquivalent: "")
        m.addItem(withTitle: "Keyboard: ` (left of 1)", action: nil, keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Controller button", action: nil, keyEquivalent: "")
        for p in pads {
            let i = m.addItem(withTitle: p, action: #selector(pickPad(_:)), keyEquivalent: "")
            i.target = self; i.state = p == pad ? .on : .off; i.indentationLevel = 1
        }
        m.addItem(.separator())
        for (t, v) in [("Hold to talk", false), ("Press once on, again off", true)] {
            let i = m.addItem(withTitle: t, action: #selector(pickMode(_:)), keyEquivalent: "")
            i.target = self; i.tag = v ? 1 : 0; i.state = v == toggleMode ? .on : .off
        }
        m.addItem(.separator())
        let l = m.addItem(withTitle: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
        l.target = self; l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
    }
    @objc func toggleLogin() { setLogin(SMAppService.mainApp.status != .enabled) }
    func setLogin(_ on: Bool) {
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { log("login item error: \(error)"); NSSound.beep() }
        log("open at login status: \(SMAppService.mainApp.status.rawValue) (1 = on, 2 = needs approval)")
        refresh()
    }
    @objc func pickPad(_ i: NSMenuItem) {
        stopTalking(); UserDefaults.standard.set(i.title, forKey: "pad")
        GCController.controllers().forEach(attach); refresh()
    }
    @objc func pickMode(_ i: NSMenuItem) { stopTalking(); UserDefaults.standard.set(i.tag == 1, forKey: "toggle"); refresh() }

    /// Flashes the LED three times without touching the microphone.
    func ledtest() {
        GCController.shouldMonitorBackgroundEvents = true
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(i) * 3) { self.setLED(live: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5 + Double(i) * 3) { self.setLED(live: false) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 11) { NSApp.terminate(nil) }
    }

    /// Set PTT_MIC_UID to a silent device to run this without opening the real mic.
    /// Ends the "held" phase with a screen-sleep notification, which must stop talking.
    func selftest() {
        print("before:", uid(defaultInput())); startTalking()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            print("held:  ", uid(defaultInput())); NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { print("after: ", uid(defaultInput())); NSApp.terminate(nil) }
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
