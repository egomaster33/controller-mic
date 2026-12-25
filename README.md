<img src="icon.png" width="128" alt="GFN Push to Talk icon">

# GFN Push to Talk

Push to talk for GeForce NOW on a Mac, from a **PS4 controller** or the keyboard. The controller's light turns bright blue while your mic is live.

It's a small menu bar app. Your Mac's input stays on a silent device until you press the talk button. Then it switches to the built-in mic, and switches back when you're done.

## Why use this instead of the built-in options?

GeForce NOW and many games already have mic controls. They're made for the keyboard, which doesn't help much when you're holding a controller.

| | GeForce NOW (Cmd+M) | Call of Duty: Black Ops 7 on PC (Z) | This app |
|---|---|---|---|
| Hold to talk | No, on/off only | Yes | Yes |
| Press once on, again off | Yes | Not checked | Yes |
| Controller button | None found | None found | Touchpad, Share or D-pad |
| Live indicator on the controller | None found | None found | Blue light |
| Switches the Mac's input device | No | No | Yes |
| Works in any GeForce NOW game | Yes | No | Yes, if the game uses open mic |

What that means in practice:

- **You can talk without letting go of the controller.**
- **You can tell when you're live.** The menu bar is hidden in a full-screen game, but the controller's light isn't.
- **The real mic isn't the selected input until you press the button.** With a silent default input, a game set to open mic has nothing to pick up.
- **It stops by itself** when you leave GeForce NOW, the controller disconnects, the Mac sleeps or the screen locks. If the app is force-quit while live, it restores your input the next time it opens.

**When the built-in options are enough:** if you play with a keyboard and are happy with your mic as the default input, use Cmd+M or the game's own key. You don't need this app.

The comparison was made in December 2026 from [NVIDIA's voice chat page](https://nvidia.custhelp.com/app/answers/detail/a_id/4514/), GeForce NOW 2.0.91 for Mac and published key lists for the game. "None found" means exactly that. If you know of a built-in controller option, please open an issue.

## Requirements

- A Mac with a built-in microphone, and Xcode or its Command Line Tools
- GeForce NOW for Mac
- A silent input device, such as [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole), **selected as your default input** in System Settings > Sound. If the built-in mic is already the default, the app has nothing to switch and does nothing.

Tested on one setup: an Apple silicon MacBook Pro, macOS 27.4 and a DualShock 4 over Bluetooth. The light over USB is written but untested. DualSense buttons should work, but its light isn't supported.

## Install

```bash
git clone https://github.com/egomaster33/gfn-push-to-talk.git
cd gfn-push-to-talk
./build.sh
open "/Applications/GFN Push to Talk.app"
```

In the game, turn voice chat on and choose **open mic**.

## Use

- **Controller:** click the touchpad
- **Keyboard:** `` ` `` (left of 1), only while GeForce NOW is in front

Click the mic icon in the menu bar to pick another controller button, choose hold or press-once mode, or turn on **Open at login**.

Good to know:

- The game still sees the controller button. In Call of Duty the touchpad also opens the scoreboard.
- Wait a beat after pressing. Switching takes about 0.1 seconds.
- Cmd+M still mutes you inside GeForce NOW, even while the light is blue.
- The light only follows this app. It won't show a mic you selected yourself.

## Privacy and security

- It never records or reads audio. It only changes which input device macOS uses, so it needs no microphone permission.
- It has no network code.
- It registers one hotkey and doesn't monitor other typing.
- It writes a small log of when the mic switched to `~/Library/Logs/GFNPushToTalk.log`. The log stays on your Mac and can include the IDs of your audio devices.
- `build.sh` signs the app locally. It isn't notarized by Apple, so build it from source rather than trusting a copy from someone else.

Before release, the code was reviewed by Claude, the AI that wrote it. That isn't an independent audit.

## Uninstall

Turn off **Open at login** in the menu, quit the app, then delete it from Applications.

## License

[MIT](LICENSE)

---

Not affiliated with NVIDIA, Activision or Sony. Built with [Claude Code](https://claude.com/claude-code).
