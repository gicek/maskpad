# MaskPad

[![CI](https://github.com/gicek/MaskPad/actions/workflows/ci.yml/badge.svg)](https://github.com/gicek/MaskPad/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/gicek/MaskPad)](https://github.com/gicek/MaskPad/releases/latest)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

**Cover every display and keep your work running.** MaskPad is a macOS menu bar app that blocks local keyboard and mouse input while builds, downloads, remote sessions and AI agents keep working.

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/lock-screen.png" alt="MaskPad keypad on the screen mask"><br>
      <sub>Enter the passcode to unlock</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/message-screen.png" alt="MaskPad message on the screen mask"><br>
      <sub>An optional message, shown before the keypad</sub>
    </td>
  </tr>
</table>

## Download MaskPad for Mac

**[↓ Download the latest release from GitHub](https://github.com/gicek/MaskPad/releases/latest)**

Requires macOS 14 or later on Apple silicon or Intel.

Under **Assets**, download `MaskPad-<version>.dmg`. Open the file and drag MaskPad to Applications.

## Get started

1. Open MaskPad from Applications. In Settings, follow the prompts to allow system-wide input access so MaskPad can block the keyboard and mouse.
2. Set a six-digit passcode in **Settings > Unlock & Security**.
3. Press **⌃⌘L** or choose **Turn On Screen Mask** from the menu bar. To unlock, enter your passcode or rest a finger on Touch ID while the keypad is visible.

<details>
<summary>How to grant or revoke input access</summary>

Open MaskPad again to return to Settings. Grant this permission only if you trust MaskPad with full control of your Mac.

- **macOS 27.3 or later.** Choose **Allow**, then **Open System Settings**. Under **System & App Protection Override**, click **+** and select MaskPad from **Recently Requested** or use **Choose App**. Choose **Override System Protections**.
- **Earlier versions.** Choose **Open System Settings**, drag MaskPad into the Accessibility list and enable it.

MaskPad uses this access to block local input across apps while masked. It doesn’t use it to view photos, messages, email, files or browsing history. You can revoke access in the same pane.

</details>

## Using MaskPad

The mask covers every display, including full-screen apps, notifications, the Dock and the menu bar. It blocks local shortcuts, gestures and hot corners. Apps underneath keep rendering, and the Mac stays awake while masked.

| In Settings | What you can do |
| --- | --- |
| General | Change the shortcut, launch at login, choose a language or start masking after an idle delay. |
| Screen Mask | Leave a message, dim the screen after 20 seconds or show media with optional playback controls. |
| Unlock & Security | Set or reset your passcode and manage Touch ID. |
| Integrations | Install the command-line tool or copy [automation URLs](#automation). |
| About | Check for updates, manage automatic checks or report an issue. |

**Forgot your passcode?** Choose **Unlock with Mac Password** to lock the Mac. Sign back in with your Mac password, then set a new MaskPad passcode.

<details>
<summary>Idle behavior, messages and playback</summary>

- **Idle delay.** By default, the countdown restarts after a video, call, presentation, game or screen recording stops keeping the display awake.
- **Message.** Write up to 120 characters across three lines. Choose **Unlock** before entering digits. The message returns after 30 seconds without input.
- **Status.** The mask shows the date, time and battery level. The battery turns red below 20% when unplugged. An **Offline** indicator appears if the Mac loses its network connection.
- **Now Playing.** Anyone at the Mac can see the title, artist, artwork and progress when the card is visible. Disable playback controls separately or hide the entire card. Browsers and video players only offer play/pause. The card starts on for new installs and stays off when upgrading from versions that lacked it.

</details>

<details>
<summary>Languages and updates</summary>

Choose English, 简体中文, 繁體中文, 日本語, Español, 한국어, Français or Deutsch. Changes take effect immediately.

Sparkle checks daily when automatic updates are enabled. You can also choose **Check for Updates** from the menu bar. MaskPad defers checks and relaunches until the mask is off.

</details>

## Automation

Any app can turn the mask on with `maskpad://on` or `maskpad on`. Neither interface can turn it off. If the passcode or input permission is missing, MaskPad opens Settings.

<details>
<summary>URL schemes, Terminal commands and exit codes</summary>

Copy a URL from **Settings > Integrations > URL Scheme** for use in Shortcuts, a launcher or a script.

| URL | Action |
| --- | --- |
| `maskpad://on` | Turn on the mask. Try `open -g maskpad://on` in Terminal. |
| `maskpad://status` | Query the mask without showing a result on screen. Run `maskpad status` for a visible result. |

Debug builds use `maskpad-debug://`.

In **Settings > Integrations > Command line tool**, choose **Install** to link `/usr/local/bin/maskpad` to the app. macOS may ask for an administrator password. Reinstall the link if you move the app, or choose **Remove** to delete it.

```sh
maskpad on        # turn the mask on, starting MaskPad if needed
maskpad status    # print "on" or "off"
maskpad version   # print the MaskPad version
```

`maskpad on` waits until the mask is on and exits with 0, or with 1 if it can't be turned on (no
available passcode or input blocking unavailable). If input blocking fails while masked,
`maskpad status` reports an error and exits with 3. Both commands exit
with 3 if MaskPad doesn't answer within 15 seconds, and an unknown command exits with 2.

</details>

## Security

**MaskPad leaves your Mac signed in.** If the app quits or crashes, the mask disappears. Remote input and tools that send events directly to apps can still reach them. You can see and unlock the keypad through macOS Screen Sharing. Use the macOS lock screen when you need to secure your session.

<details>
<summary>Passcode attempts, Touch ID and system lock behavior</summary>

The keypad shows the number of failed attempts since the mask turned on. Five wrong passcodes trigger a 30-second cooldown. After 30 seconds of inactivity, MaskPad clears partially entered digits.

- **Input.** MaskPad accepts physical keyboard input, clicks and touches on the mask, and clicks through Screen Sharing. It ignores simulated presses and Accessibility actions from other processes and logs which process sent them.
- **Touch ID.** Rest your finger on the sensor without pressing the power key. macOS checks enrolled fingerprints only while the keypad is visible. After five failed scans, use the passcode or enter your Mac password in Settings to re-enable Touch ID.
- **Passcode storage.** MaskPad stores a salted SHA-256 hash in the Keychain.
- **Restart and lock.** Restarting or locking the Mac removes the mask. Anyone at the keyboard can use **Unlock with Mac Password** to lock the Mac and interrupt running tasks. Closing the lid removes the mask only when macOS requires a password on wake.
- **System dialogs.** macOS shows some system windows above every app window, including the mask. These include authorization prompts and crash reports. Anyone at the Mac can read them while masked. Lock the Mac if they shouldn't see these prompts.
- **Compatibility.** MaskPad relies on private macOS frameworks including SkyLight, DisplayServices, login.framework and MediaRemote. Future macOS releases may change them.

</details>

## Build and run

With Xcode 27 or later and Python 3 installed, run these commands from the repository root.

```sh
brew install xcodegen
make run
```

See [Development](docs/DEVELOPMENT.md) for signing, testing and releases, and [Architecture](docs/ARCHITECTURE.md) for how the mask works.

[Contributing](CONTRIBUTING.md) · [Report a security issue](SECURITY.md) · [MIT license](LICENSE)
