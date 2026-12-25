<img src="icon.png" width="128" alt="Controller Mic icon">

# Controller Mic

Turn your Mac's microphone on and off with a **game controller button**, and always see whether it's on.

Press the button and your Mac's input switches from a silent device to your mic. Press again, or let go in hold mode, and it switches back. It's a small menu bar app that isn't tied to any one game or service.

## Why use this instead of an app's own mute key?

Most games and streaming apps already have a mute or push-to-talk key. Those keys are usually made for a keyboard, which doesn't help much when you're holding a controller.

- **You can talk without letting go of the controller.**
- **You can see when you're live.** A **MIC ON** badge sits on top of full-screen apps, and a PS4 controller's light turns bright blue.
- **One button for everything.** You don't have to learn or set up a different key in each app.
- **The real mic isn't the selected input until you press the button.** With a silent default input, an app set to open mic has nothing to pick up.
- **It turns off by itself** when a controller disconnects, the Mac sleeps or the screen locks. If the app is force-quit while live, it restores your input the next time it opens.

**When the built-in key is enough:** if you play with a keyboard and are happy with your mic as the default input, use the app's own key. You don't need this.

## Controllers

| | Default button | Live indicator |
|---|---|---|
| PS4 (DualShock 4) | Touchpad click | Badge and blue light |
| Xbox over USB | View | Badge |
| Xbox over Bluetooth | Share, or View if it has no Share button | Badge |
| PS5 (DualSense) | Touchpad click | Badge |

Xbox controllers have no color light, so they use the badge. You can pick another button in the menu: Share / View, a stick click or a D-pad direction.

**Why View over USB:** in testing on macOS 27.4, the system's USB driver for Xbox controllers left the Share button out of the data it passes on, so apps never saw it. The app switches to View when an Xbox controller is plugged in. The menu shows which button is in use.

**What's been tested,** on an Apple silicon MacBook Pro with macOS 27.4:

- DualShock 4 over Bluetooth: button, light and badge
- Xbox Series controller over USB: View button and badge
- Xbox Series controller over Bluetooth: Share button and badge

**Not tested yet:** older Xbox controllers without a Share button, PS5, and the PS4 light over USB. Reports are welcome in the issues.

If an Xbox controller is connected but no button responds, it may still be linked to another device, such as a TV. Unplug it, hold the Xbox button until the light goes off, then plug it back in.

## How it works, and where BlackHole fits in

A Mac has one default input at a time. Apps that follow it hear whatever that device hears. This app turns your mic "on" and "off" by changing which device that is:

| | Default input | What apps hear |
|---|---|---|
| **Mic on** | Your real mic | You |
| **Mic off** | A silent device, such as BlackHole 2ch | Nothing |

[BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) is a free virtual audio device. It has no microphone: it passes along only the sound that another app plays *into* it. If nothing plays into it, it's silent, which makes it a good "off" position. The game still sees a working input, so it doesn't complain about a missing mic.

Two things to know:

- **If you send sound to BlackHole**, for example to record your Mac's audio, apps will hear that sound while your mic is "off".
- **BlackHole isn't required.** Any input that stays silent works. A real microphone doesn't: apps could still hear you, so the menu labels those.

### Choosing the inputs

Click the mic icon in the menu bar:

- **Input when mic is on:** the built-in mic by default. A Bluetooth headset's mic works too, but it usually lowers the headset's sound quality while it's in use.
- **Input when mic is off:** by default, whatever was selected before you pressed the button. Choose BlackHole 2ch here to always end up on it, even if your real mic was already selected when you pressed.

## Requirements

- A Mac with a microphone, and Xcode or its Command Line Tools
- A silent input device, such as [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole). Select it as your default input in System Settings > Sound, or choose it under **Input when mic is off**.
- An app that uses the Mac's default input and follows it when it changes. If an app has its own microphone setting, choose "Default" or "System" there.

## Install

```bash
git clone https://github.com/egomaster33/controller-mic.git
cd controller-mic
./build.sh
open "/Applications/Controller Mic.app"
```

In your game, turn voice chat on and choose **open mic**.

## Use

- **Controller:** press the talk button
- **Keyboard:** Control-Option-M

Click the mic icon in the menu bar to change the button or the inputs, choose **Hold to talk** or **Press once on, again off**, hide the badge, or turn on **Open at login**.

Good to know:

- The button works in every app, so a press outside a game turns the mic on too.
- In press-once mode, the mic stays on when you switch apps.
- The game still sees the button, so pick one that does nothing important there.
- Wait a beat after pressing. Switching takes about 0.1 seconds.
- The badge and light only follow this app. They won't show a mic you selected yourself, or a mute inside another app.

## Privacy and security

- It never records or reads audio. It only changes which input device macOS uses, so it needs no microphone permission.
- It has no network code.
- It registers one keyboard shortcut and doesn't monitor other typing.
- It writes a small log of when the mic switched to `~/Library/Logs/ControllerMic.log`. The log stays on your Mac and can include the IDs of your audio devices.
- `build.sh` signs the app locally. It isn't notarized by Apple, so build it from source rather than trusting a copy from someone else.

The code was reviewed by Claude, the AI that wrote it. That isn't an independent audit.

## Uninstall

Turn off **Open at login** in the menu, quit the app, then delete it from Applications.

## License

[MIT](LICENSE)

---

Not affiliated with Sony or Microsoft. Built with [Claude Code](https://claude.com/claude-code).
