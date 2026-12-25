// Controller Mic: a game controller button turns the Mac's mic on and off in any app.
// On = the chosen mic becomes the macOS default input. Off = a silent or previous input returns.
import AppKit
import Carbon.HIToolbox
import CoreAudio
import GameController
import IOKit.hid
import ServiceManagement

let builtInUID = "BuiltInMicrophoneDevice"
let blackHoleUID = "BlackHole2ch_UID"
/// Input used while the mic is on.
var micUID: String { UserDefaults.standard.string(forKey: "onUID") ?? builtInUID }
/// Input used while the mic is off. nil = go back to whatever was selected before.
var offUID: String? { UserDefaults.standard.string(forKey: "offUID") }
let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ControllerMic.log")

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
func allDevices() -> [AudioDeviceID] {
    var a = addr(kAudioHardwarePropertyDevices), n = UInt32(0)
    let sys = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr else { return [] }
    var ds = [AudioDeviceID](repeating: 0, count: Int(n) / 4)
    guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ds) == noErr else { return [] }
    return ds
}
func device(uid want: String) -> AudioDeviceID? { allDevices().first { uid($0) == want } }
func number(_ d: AudioDeviceID, _ s: AudioObjectPropertySelector) -> UInt32 {
    var a = addr(s), v = UInt32(0), n = UInt32(4)
    return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v : 0
}
func name(_ d: AudioDeviceID) -> String {
    var a = addr(kAudioObjectPropertyName), s: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
    guard AudioObjectGetPropertyData(d, &a, 0, nil, &n, &s) == noErr, let s else { return "Unknown" }
    return s.takeRetainedValue() as String
}
/// Selectable inputs, without the hidden devices macOS creates for itself.
func inputs() -> [AudioDeviceID] {
    allDevices().filter { d in
        var a = addr(kAudioDevicePropertyStreams), n = UInt32(0)
        a.mScope = kAudioObjectPropertyScopeInput
        return AudioObjectGetPropertyDataSize(d, &a, 0, nil, &n) == noErr && n > 0
            && number(d, kAudioDevicePropertyIsHidden) == 0 && !uid(d).hasPrefix("CADefaultDevice")
    }
}
func isVirtual(_ d: AudioDeviceID) -> Bool { number(d, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeVirtual }

/// macOS's USB driver for Xbox controllers drops the Share button from its reports, so apps never see it.
func xboxOnUSB() -> Bool {
    let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: 0x045E, kIOHIDTransportKey: "USB"] as CFDictionary)
    return ((IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>) ?? []).isEmpty == false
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

// MARK: on-screen badge
/// "MIC ON" in the top right of every screen, above full-screen apps. Clicks pass through it.
final class Badge {
    private var panels: [NSPanel] = []
    func show() {
        hide()
        for screen in NSScreen.screens {
            let size = NSSize(width: 92, height: 28)
            let p = NSPanel(contentRect: NSRect(x: screen.frame.maxX - size.width - 16, y: screen.frame.maxY - size.height - 44, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isOpaque = false; p.backgroundColor = .clear; p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
            let v = NSView(frame: NSRect(origin: .zero, size: size))
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor(srgbRed: 0, green: 0.2, blue: 0.85, alpha: 0.9).cgColor
            v.layer?.cornerRadius = size.height / 2
            let t = NSTextField(labelWithString: "\u{25CF} MIC ON")
            t.font = .systemFont(ofSize: 13, weight: .bold); t.textColor = .white
            t.sizeToFit()
            t.setFrameOrigin(NSPoint(x: (size.width - t.frame.width) / 2, y: (size.height - t.frame.height) / 2))
            v.addSubview(t); p.contentView = v
            p.orderFrontRegardless(); panels.append(p)
        }
    }
    func hide() { panels.forEach { $0.close() }; panels = [] }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    var restoreUID: String?          // non-nil while talking
    var hotKey: EventHotKeyRef?
    var signals: [DispatchSourceSignal] = []
    let badge = Badge()
    var talkNames: [ObjectIdentifier: String] = [:]   // shown in the menu
    // The first choice is the touchpad on PlayStation and Share on Xbox, or View on Xbox where Share is missing or on USB.
    let pads = ["Touchpad / Xbox Share", "Share / View", "Left stick click", "Right stick click",
                "D-pad up", "D-pad down", "D-pad left", "D-pad right", "None"]
    var pad: String { UserDefaults.standard.string(forKey: "pad") ?? pads[0] }
    var toggleMode: Bool { UserDefaults.standard.bool(forKey: "toggle") }
    var showBadge: Bool { UserDefaults.standard.object(forKey: "badge") as? Bool ?? true }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        recoverFromCrash()
        installSafetyStops()
        refresh()
        if CommandLine.arguments.contains("--selftest") { selftest(); return }

        if CommandLine.arguments.contains("--ledtest") { ledtest(); return }

        installKeyHandler()
        GCController.shouldMonitorBackgroundEvents = true
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            if let c = n.object as? GCController { self?.attach(c); self?.refresh() }
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in self?.stopTalking(); self?.refresh() }
        GCController.controllers().forEach(attach)
        refresh()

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

    // MARK: live indicators: screen badge, and DualShock 4 light (85% blue while the mic is live, previous color afterwards)
    let led = DS4Light()
    func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(1, v.isFinite ? v : 0)) * 255) }
    func setLED(live: Bool) {
        live && showBadge ? badge.show() : badge.hide()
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
        let old: String
        if before == mic {
            // The mic was already on without us. With an "off" input chosen, take over; otherwise leave it alone.
            guard let off = offUID, off != micUID, device(uid: off) != nil else { return }
            old = off
        } else { old = uid(before) }
        // Saved before switching, so a crash can't leave the mic on for good.
        UserDefaults.standard.set(old, forKey: "liveRestore"); UserDefaults.standard.set(micUID, forKey: "liveMic")
        if setDefaultInput(mic) { restoreUID = old; setLED(live: true); log("talk ON") } else { log("switch failed") }
        refresh()
        // In press-once mode, a press while the mic is already on means "turn it off".
        if before == mic && toggleMode { stopTalking() }
    }
    func stopTalking() {
        guard let u = restoreUID else { return }
        // If the input was changed by hand while talking, respect that.
        if uid(defaultInput()) == micUID {
            guard let d = [offUID, u, blackHoleUID].compactMap({ $0 }).filter({ $0 != micUID }).lazy.compactMap(device(uid:)).first, setDefaultInput(d) else {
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

    // MARK: keyboard (Control-Option-M, works in any app)
    func installKeyHandler() {
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, e, ctx in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().button(GetEventKind(e) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
        let r = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x434D4943, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        log("keyboard shortcut registered: \(r == noErr)")
    }
    // MARK: controller
    func attach(_ c: GCController) {
        guard let g = c.extendedGamepad else { return }
        let touchpad = (g as? GCDualShockGamepad)?.touchpadButton ?? (g as? GCDualSenseGamepad)?.touchpadButton
        let xboxShare = (g as? GCXboxGamepad)?.buttonShare
        let usableShare = xboxOnUSB() ? nil : xboxShare
        let main = touchpad ?? usableShare ?? g.buttonOptions
        let mainName = touchpad != nil ? "Touchpad" : usableShare != nil ? "Share" : g is GCXboxGamepad ? "View" : "Share / View"
        talkNames[ObjectIdentifier(c)] = pad == pads[0] ? mainName : pad
        log("controller: \(c.vendorName ?? "?"), \(c.productCategory), talk button: \(talkNames[ObjectIdentifier(c)] ?? "?")")
        let choices: [(String, GCControllerButtonInput?)] = [
            (pads[0], main), (pads[1], g.buttonOptions), (pads[2], g.leftThumbstickButton), (pads[3], g.rightThumbstickButton),
            (pads[4], g.dpad.up), (pads[5], g.dpad.down), (pads[6], g.dpad.left), (pads[7], g.dpad.right)]
        for (_, b) in choices { b?.pressedChangedHandler = nil }
        // Share can also be a macOS screenshot gesture: turn that off only for the talk button.
        g.buttonOptions?.preferredSystemGestureState = .enabled
        xboxShare?.preferredSystemGestureState = .enabled
        guard let talk = choices.first(where: { $0.0 == pad })?.1 else { return }
        talk.preferredSystemGestureState = .disabled
        talk.pressedChangedHandler = { [weak self] _, _, down in self?.button(down) }
    }

    // MARK: menu
    func refresh() {
        let on = restoreUID != nil
        item.button?.image = NSImage(systemSymbolName: on ? "mic.fill" : "mic.slash", accessibilityDescription: on ? "Talking" : "Muted")
        let m = NSMenu()
        m.addItem(withTitle: on ? "Mic is LIVE" : "Mic is off", action: nil, keyEquivalent: "")
        m.addItem(withTitle: "Keyboard: Control-Option-M", action: nil, keyEquivalent: "")
        let names = GCController.controllers().map { "\($0.vendorName ?? "Controller"): \(talkNames[ObjectIdentifier($0)] ?? "no button")" }
        m.addItem(withTitle: names.isEmpty ? "No controller connected" : names.joined(separator: ", "), action: nil, keyEquivalent: "")
        m.addItem(.separator())
        for (t, tag) in [("Input when mic is on", 1), ("Input when mic is off", 0)] {
            let i = m.addItem(withTitle: t, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: t); sub.delegate = self; sub.autoenablesItems = false
            i.submenu = sub; i.tag = tag
        }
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
        let o = m.addItem(withTitle: "Show MIC ON badge", action: #selector(toggleBadge), keyEquivalent: "")
        o.target = self; o.state = showBadge ? .on : .off
        let l = m.addItem(withTitle: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
        l.target = self; l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
    }
    /// Fills the two input submenus when they open, so newly connected devices show up.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let on = menu.title == "Input when mic is on"
        let chosen = on ? micUID : offUID, other = on ? offUID : micUID
        menu.removeAllItems()
        func add(_ title: String, _ id: String?, enabled: Bool = true) {
            let i = menu.addItem(withTitle: title, action: on ? #selector(pickOn(_:)) : #selector(pickOff(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = id; i.state = id == chosen ? .on : .off; i.isEnabled = enabled
        }
        if !on { add("Whatever was selected before", nil); menu.addItem(.separator()) }
        let ds = inputs()
        for d in ds {
            // A real microphone as the "off" input means apps can still hear you.
            add(name(d) + (!on && !isVirtual(d) ? " (real mic, can still be heard)" : ""), uid(d), enabled: uid(d) != other)
        }
        if let c = chosen, !ds.contains(where: { uid($0) == c }) { add("Chosen input (not connected)", c) }
    }
    @objc func pickOn(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        stopTalking(); UserDefaults.standard.set(id, forKey: "onUID"); log("on input: \(id)")
    }
    @objc func pickOff(_ i: NSMenuItem) {
        stopTalking()
        guard let id = i.representedObject as? String else { UserDefaults.standard.removeObject(forKey: "offUID"); log("off input: previous"); return }
        UserDefaults.standard.set(id, forKey: "offUID"); log("off input: \(id)")
        if let d = device(uid: id) { setDefaultInput(d) }   // the mic is off now, so apply it now
    }
    @objc func toggleBadge() {
        UserDefaults.standard.set(!showBadge, forKey: "badge")
        restoreUID != nil && showBadge ? badge.show() : badge.hide()
        refresh()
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

    /// Pass "-onUID <silent device>" to run this without opening the real mic.
    /// Ends the "held" phase with a screen-sleep notification, which must stop talking.
    func selftest() {
        print("before:", uid(defaultInput())); button(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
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
