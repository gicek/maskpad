# MaskPad

[![CI](https://github.com/gicek/MaskPad/actions/workflows/ci.yml/badge.svg)](https://github.com/gicek/MaskPad/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/gicek/MaskPad)](https://github.com/gicek/MaskPad/releases/latest)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

MaskPad is a macOS menu bar app that covers your screens and blocks the keyboard and mouse without
locking the Mac. Everything underneath keeps running — downloads, builds, remote sessions and AI agents
that operate your apps — while anyone walking by can neither see nor use the Mac. Unlock it with a
6-digit passcode.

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

## Features

- **Covers every display**, including full-screen apps, the menu bar, the Dock and notifications.
- **Blocks local input**: keyboard shortcuts, app switching, Force Quit, right-click, scrolling and
  gestures all stop working, and hot corners don't fire (the pointer can't reach the screen corners).
  Only the mouse pointer and clicks or touches on the mask's buttons get through.
- **Can show your own message** in large type on the mask, such as "‼️Please don't shut down or
  close the lid‼️ Thanks": up to 120 characters and 3 lines, with an Unlock button that leads to the
  keypad. Keyboard digits only count after Unlock, and the mask returns to the message after 30
  seconds without input.
- **Unlocks with a 6-digit passcode**, typed on the on-screen keypad or on the keyboard. Five wrong
  attempts trigger a 30-second cooldown, and digits left half-entered are cleared after 30 seconds.
- **Unlocks with Touch ID** on a Mac that has it: while the keypad shows, rest a finger on the sensor.
  Pressing the key (it is also the power key) stays blocked. Can be turned off in Settings.
- **Shows the date, time and battery level** in the top-right corner of the mask, formatted for the
  app's language. The battery turns red below 20 % when not plugged in, and a red "Offline" appears
  while the Mac has no network connection.
- **Controls the current media player** from the mask: a compact card shows the title, artist,
  available artwork and playback progress, with previous, play/pause and next buttons. For browsers
  and video players it shows play/pause only, so the mask can't move a window to another video. It
  follows macOS Now Playing across supported music apps and browsers, and hides when no media is
  available. In Settings > Screen Mask, hide the card entirely or show information without playback
  controls. On for new installs; after upgrading from an earlier version it stays off until you turn
  it on.
- **Shows that someone tried**: the keypad says how many wrong passcodes were entered since the mask
  turned on.
- **Keeps your work running**: apps under the mask keep rendering, and tools that operate individual
  windows (such as Computer Use agents) keep working. The Mac doesn't sleep or lock on its own while
  masked.
- **Works with remote access**: through macOS Screen Sharing you see the keypad and can unlock
  remotely.
- **Forgot your passcode?** "Unlock with Mac Password" locks the Mac; after you log in with your Mac
  password the mask is gone and you can set a new passcode.
- **Optional**: turn on automatically after a period of inactivity, dim the screens after 20 seconds,
  launch at login, and a global shortcut (⌃⌘L by default). Like the macOS idle lock, turning on when
  idle waits while a video, a call, a presentation, a game or screen recording keeps the display awake.
- **Turns on from other apps**: the `maskpad` command line and the `maskpad://on` URL, so a script, an
  AI agent or a launcher can cover the screen, for example when a long task starts.
- **Updates itself** through Sparkle: checks daily (can be turned off in Settings), or choose
  **Check for Updates** from the menu bar icon. Updates never check or relaunch while the mask is on;
  a check that came due meanwhile runs when the mask turns off.
- Available in English, 简体中文, 繁體中文, 日本語, Español, 한국어, Français and Deutsch.
  Choose a language in Settings > General; the interface changes immediately. Settings > About shows
  the version, build number, update controls, source code and feedback links. The settings window stays at
  750 × 530 points, with scrolling for longer pages.

## Getting Started

1. Download `MaskPad-<version>.dmg` from the
   [latest release](https://github.com/gicek/MaskPad/releases/latest), open it and drag MaskPad to
   Applications (or build it yourself, see [Building](#building)). MaskPad needs macOS 14 or later and
   runs on Apple silicon and Intel. Launch it; its icon appears in the menu bar.
2. In **Settings** on macOS 27.3 or later, click **Allow** to review how MaskPad uses
   system-wide input access. Click **Open System Settings** to start the guide. Under
   **System & App Protection Override**, click **+** and select MaskPad under **Recently Requested**
   or use **Choose App**. Choose **Override System Protections** only if you trust MaskPad
   with full control of your Mac. MaskPad uses this access to block local input across apps while masked.
   It doesn’t use it to view photos, messages, email, files or browsing history. You can revoke access in the same pane.
   On earlier versions, click **Open System Settings**, drag MaskPad into the list and enable it.
3. Set a 6-digit passcode.
4. Choose **Turn On Screen Mask** from the menu bar icon, or press ⌃⌘L.

Opening MaskPad again while it is running shows Settings.

## Turning the Mask On from Other Apps

MaskPad can be turned on, but never off, from outside: any app can cover the screen, and only a person
at the Mac (or through Screen Sharing) can remove the mask, with the passcode. If there is no passcode
or no Accessibility permission yet, MaskPad opens Settings instead.

**Command line.** In Settings > Integrations > Command line tool, **Install** adds the `maskpad`
command to `/usr/local/bin` (it may ask for an administrator password); **Remove** takes it away. The
command is a link to MaskPad's own executable, so Settings offers to install it again if MaskPad moves.

```sh
maskpad on        # turn the mask on, starting MaskPad if needed
maskpad status    # print "on" or "off"
maskpad version   # print the MaskPad version
```

`maskpad on` waits until the mask is on and exits with 0, or with 1 if it can't be turned on (no
available passcode or input blocking unavailable). If input blocking fails while masked,
`maskpad status` reports an error and exits with 3. Both commands exit
with 3 if MaskPad doesn't answer within 15 seconds, and an unknown command exits with 2.

**URL.** `maskpad://on` turns the mask on and `maskpad://status` does nothing visible; open them with
`open -g maskpad://on` or from any app that opens links.

Third-party launchers and automation tools that can run a command or open a URL can use either one.

## Security

MaskPad protects an unattended Mac from someone sitting down at it. It is not a replacement for the
macOS login password or FileVault.

- **Any app can turn the mask on**, through `maskpad://on` or the `maskpad` tool; none can turn it off.
- **The media card shows what is playing.** When it is on, anyone at the Mac sees the title, artist and
  artwork of the current media (for a browser, the page or video title) and can play or pause it.
- **Remote input is not blocked.** Input from macOS Screen Sharing and from tools that send events
  directly to apps bypasses the mask by design, so anyone with remote access to the Mac can still use
  it.
- **Only a person can use the mask's buttons.** The mask's buttons accept clicks from a real mouse or
  trackpad, touches on a touch screen and clicks through Screen Sharing; the passcode can also be typed
  on a physical keyboard. Clicks, key presses and Accessibility actions from other processes, such as
  Computer Use agents working under the mask, are ignored, so they can't enter digits, start the
  wrong-passcode cooldown or lock the Mac. Ignored presses are logged with the process that sent them.
- **Touch ID uses the fingerprints that unlock the Mac.** They are matched by the system (the Secure
  Enclave), only while the keypad shows, with no fallback to the Mac password or an Apple Watch. After
  five unrecognized fingers macOS locks Touch ID, for the mask and the lock screen alike, until the Mac
  password is entered; until then only the passcode is left, and Settings offers to enter the password.
- **The passcode is 6 digits.** It is stored in the Keychain as a salted SHA-256 hash.
- **Restarting removes the mask.** After a restart (for example by holding the power button) the Mac
  falls back to its login password. If MaskPad itself crashes or is killed, the mask disappears and the
  Mac is left unlocked.
- **Locking the Mac removes the mask.** Anyone at the keyboard can use "Unlock with Mac Password" to
  lock the Mac, which interrupts whatever was running; getting back in still requires the Mac password.
  Closing the lid only removes the mask when macOS actually asks for the password on wake.
- **Private frameworks.** MaskPad uses SkyLight, DisplayServices, login.framework and MediaRemote, which future
  macOS versions may change.

## How It Works

- **Mask windows** sit at the shielding window level on every display and Space. They use a 99 %
  opaque black background with `isOpaque = false`: fully opaque windows make WindowServer treat the
  apps beneath as occluded, and Chromium-based apps stop rendering.
- **Input blocking** is an HID-level `CGEventTap`. The pass/swallow rules live in `MaskTapPolicy`:
  pointer moves and left clicks pass, digits and Delete feed the keypad and are swallowed, everything
  else is swallowed. The key that triggered the shortcut gets its physical key-up through once, because
  macOS tracks key state per event source and would otherwise treat the next press as a repeat.
  If input blocking cannot be restored, MaskPad keeps the cover visible, releases its sleep
  assertions and requests a macOS lock. This can interrupt remote access.
- **Auto-mask** checks for activity again after probing Screen Sharing. If the probe fails or times
  out, MaskPad postpones masking, allows normal sleep and retries on the next idle poll.
- **Kiosk mode** uses `NSApplication.presentationOptions` to hide the Dock and menu bar and disable
  app switching, Force Quit and logging out. A `PreventUserIdleDisplaySleep` assertion keeps the Mac
  awake.
- **Real lock detection** (`SystemLockTracker`): closing the lid locks the session immediately, but
  within the "require password after N minutes" grace period macOS unlocks again without a password.
  The mask is removed only after MaskPad's own lock request, a sleep longer than the password delay,
  or a lock that persists for 3 seconds.
- **Dimming** lowers brightness through DisplayServices and covers screens with a black overlay.
  Original brightness is saved before dimming and restored on wake or on the next launch.
- **The status bar** formats the date and time with the app's localization language and the system
  region's conventions (12/24-hour clock), and reads the internal battery from IOKit power sources.
  Macs without a battery show only the date and time. "Offline" comes from `NWPathMonitor`: it means no
  usable network path over Wi‑Fi, Ethernet or cellular for 5 seconds (a VPN's tunnel interface alone
  doesn't count), not that a particular server is unreachable.
- **The global shortcut** uses Carbon `RegisterEventHotKey`, which needs no extra permission.
- **Now Playing** uses [MediaRemoteAdapter](https://github.com/ejbills/mediaremote-adapter), a
  BSD-3-Clause Swift package based on [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter).
  Its bundled helper reads the system MediaRemote session through `/usr/bin/perl`, including on macOS
  15.4 and later. All mask windows share one listener, stopped when the mask is dismissed. Track
  display and playback controls have separate saved preferences, both on by default. Turning off the
  display also stops the listener; the control preference is retained for when the card is enabled again.
  Track information is displayed only on the mask and is never logged. Playback controls accept the same
  person-originated clicks as the keypad. Apps must publish Now Playing metadata to appear; video
  sessions may appear too. The integration uses private system APIs and can be affected by macOS updates.
- **Auto-engage** polls the HID idle time. Unlocking the mask and an active Screen Sharing session
  count as activity, since remote input doesn't reset the HID idle time. So does an app that holds a
  `PreventUserIdleDisplaySleep` power assertion (`DisplaySleepBlockers`), which is how macOS itself
  knows someone is watching; the idle time starts over when it ends. Keep-awake tools such as
  `caffeinate` and Amphetamine are recognized by name and don't count, because unattended tasks run
  under them. This can be turned off in Settings.

## Building

Requirements: Xcode 27 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and Python 3 for
the string catalog. MaskPad runs on macOS 14 or later.

```sh
brew install xcodegen
make            # list all targets
make build      # build the Debug app into build/debug
make run        # build and open Debug; reuse an existing Debug instance
make test       # run the unit tests
make check      # string catalog check and unit tests; run before committing
make clean      # remove build output, fetched packages and Xcode's DerivedData for this project
make distclean  # clean, then remove the generated MaskPad.xcodeproj
```

Everything lands in `build/`, one folder per kind of build:

| Folder | Made by | Contents |
| --- | --- | --- |
| `build/debug` | `make build`, `make run` | `MaskPad.app`, Debug |
| `build/release` | `make release` (and `dist`) | `MaskPad.app` and `MaskPad-<version>-unnotarized.zip`, Developer ID–signed, not notarized |
| `build/dist` | `make dist`, `make publish` | `MaskPad-<version>.dmg`, `MaskPad-<version>.zip`, `appcast.xml`, notarized and stapled |

`build/release` and `build/dist` also hold `SHA256SUMS` and `BUILD_INFO`: version, build number, Git
commit (and whether the tree had uncommitted changes), build time, Xcode, architectures, signing
identity and notarization. The two folders can come from different runs, so check `BUILD_INFO` before
sharing a file. Only `build/dist` is for distribution: an unnotarized app downloaded from the internet is
blocked by Gatekeeper.

`build/DerivedData`, `build/SourcePackages` and `build/intermediates` hold intermediates.

None of these need Xcode open: they build with `xcodebuild` and generate the `.xcodeproj` from
`project.yml` themselves (it is not committed). Swift packages are fetched once into
`build/SourcePackages`, and Sparkle and MediaRemoteAdapter are pinned in `project.yml`. Builds use the
Xcode selected with `xcode-select`, or `/Applications/Xcode.app` when that is the Command Line Tools;
set `DEVELOPER_DIR` to choose another. For full `xcodebuild` output, pass `XCODEBUILD_FLAGS=`.

### Developing in Xcode

To edit, debug or use SwiftUI previews in Xcode:

```sh
make open       # generate MaskPad.xcodeproj and open it in Xcode
make project    # regenerate it only
```

Regenerate after changing `project.yml` or adding, removing or renaming source files; the project picks
up files from disk only when it is generated. Builds started in Xcode go to Xcode's own DerivedData
folder, not `build/`; `make clean` removes that too.

### Signing

Without local configuration the app is ad-hoc signed. macOS then ties the Accessibility permission to
each build, so every rebuild has to be granted again. To avoid that, copy
`Config/MaskPad.local.xcconfig.example` to `Config/MaskPad.local.xcconfig` (ignored by Git) and set your
team and certificate. The test target uses the same signing, because the hardened-runtime app only
loads test code signed by the same team.

MaskPad is not sandboxed and uses private frameworks, so it is distributed with Developer ID rather
than through the Mac App Store.

### Release

Publishing a new version to GitHub:

```sh
make bump VERSION=1.2.3   # set the version, raise the build number, create release notes templates
                          # write the release notes in every language, then commit and push
make publish              # build, notarize and upload a draft GitHub release (not live yet)
make verify-release       # download the draft and check everything users and Sparkle will get
make go-live              # verify again, publish the draft, wait until the update feed serves it
```

Only the first three lines and testing the downloaded DMG are manual; `make bump` without `VERSION`
raises only the build number. Until `make go-live`, the release is a draft: nobody can see it, and
installed copies don't offer the update. `make verify-release` also works on a published release
(`VERSION=x.y.z` for an older one); for the latest release it also checks the live feed.

To build without publishing:

```sh
make release   # archive, export with Developer ID -> build/release (app and zip, not notarized)
make dist      # release, then DMG, notarize, staple, zip, appcast -> build/dist
```

`release`, `dist` and `publish` run `make check` first, then `scripts/release/package.sh`; `verify-release` and
`go-live` run `scripts/release/github_release.sh`. Release builds are universal (Apple silicon and Intel). In
`build/dist`, the DMG is for downloads and the zip is for Sparkle; `publish` uploads both with
`appcast.xml` and `SHA256SUMS`.

Sparkle compares the build number, so every release needs a higher one; `dist` and `publish` refuse a
build number that isn't higher than the live one.

Release notes are written in every language the app supports, one folder per version:
`docs/release-notes/<version>/en.md` and `<lang>.md` for each language in `scripts/localization/translations.py`
(`zh-Hans`, `zh-Hant`, `ja`, `es`, `ko`, `fr`, `de`). The appcast embeds all of them, and the update window shows the notes in
MaskPad's current language, or in English for other languages; the GitHub release shows the English
notes. `publish` refuses notes that are missing, empty or still the template, and `dist` warns.
`verify-release` checks that the appcast has every language.

The script checks everything it needs before the slow build, and says how to fix what is missing:

- a Developer ID Application certificate for the team in `Config/MaskPad.local.xcconfig`
- for `dist` and `publish`: [uv](https://docs.astral.sh/uv/) (`brew install uv`), which runs a pinned
  [dmgbuild](https://github.com/dmgbuild/dmgbuild) to lay out the DMG from `scripts/release/dmg_settings.py`,
  and the DMG art in `design/dmg` (`make icons`)
- for `dist` and `publish`: a `notarytool` keychain profile, and the Sparkle private key in the login
  Keychain matching `SUPublicEDKey` (see [Updates](#updates))
- for `publish`: [gh](https://cli.github.com), logged in; a clean, pushed working tree; a version
  without a GitHub release (or draft) yet; release notes

The notarytool profile is the `NOTARY_PROFILE` environment variable, else `NOTARY_PROFILE` in
`Config/MaskPad.local.xcconfig`, else `MaskPad`:

```sh
xcrun notarytool store-credentials MaskPad --apple-id <apple-id> --team-id <team-id>
```

One notarization covers both files: the DMG is submitted, and its ticket is stapled to the DMG and to the
app before it is zipped (the app in `build/release` stays unstapled). If Apple rejects the submission,
the script prints the notary log. Before notarizing, the app inside the DMG is checked with
`codesign --strict`, so the DMG layout can't add anything that breaks the signature.

### Updates

MaskPad updates through [Sparkle](https://sparkle-project.org). The app reads
`https://github.com/gicek/MaskPad/releases/latest/download/appcast.xml`, so the appcast attached to the
newest GitHub release is the live feed. Every update is verified against the EdDSA public key
(`SUPublicEDKey` in `project.yml`); the private key is in the release Mac's login Keychain, and
`generate_appcast` signs with it. Back it up — without it, existing installs can't be updated (the
tool is in `build/SourcePackages` after any build):

```sh
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-key.txt
```

Debug uses `com.gicek.maskpad.debug` and `maskpad-debug://`; Release keeps `com.gicek.maskpad`
and `maskpad://`. Each identity has its own preferences, Keychain passcode, permissions and instance
lock. Copies of the same identity share one GUI process, including direct executable launches.
Opening another copy asks the existing process to show Settings; it cannot remove an active mask.
The lock is released by the OS on exit or crash. Debug never checks the production update feed.
`make run` leaves running apps alone; quit Debug first when you need to load a newly built binary.

### Tests

Unit and integration tests cover the passcode, keypad, input-tap rules, lock detection, brightness recovery, idle
detection, power assertions and shortcuts. Tests use memory or injected Keychain responses, settings use a separate defaults domain, and no global shortcut or menu bar item is created.
The instance-lock tests also exercise contention and crash recovery with a separate process.

For the launch/URL/CLI integration smoke test, run after `make build`:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift scripts/macos/verify_single_instance.swift build/debug/MaskPad.app build/instance-tests
```

This re-signs two temporary copies with a fresh test identity, checks concurrent launches, cross-copy
URL forwarding, the symlink CLI and relaunch, then quits the fixture apps. Their artifacts remain in
the printed directory; real app credentials and permissions are untouched.

## Localization

Strings live in `scripts/localization/translations.py` and are compiled into the string catalog:

```sh
make strings         # regenerate the catalog
make check-strings   # validate only
```

The script fails when a string in the code has no translation, a translation is unused, placeholders
don't match, or an interpolated value's type isn't registered in `INT_VARS` / `STRING_VARS`.

## Icons

The source artwork is in `design/logo`, and the DMG window background in `design/dmg/background.svg`.
Regenerate the app icon, the menu bar icon and the DMG art (background and volume icon) with:

```sh
make icons   # requires Node and uv; runs scripts/assets/build_icons.sh
```

The volume icon is drawn by `scripts/assets/build_dmg_volume_icon.py` with Pillow (which uv installs on the fly)
from this Mac's removable disk icon and the logo; `design/dmg/volume.png` is a preview of it.

## Logging

```sh
/usr/bin/log show --predicate 'subsystem == "com.gicek.maskpad"'
```

MaskPad logs when the mask turns on or off, when a real system lock is detected, when the shortcut
can't be registered, when an update relaunch or check waits for the mask to turn off, when a press on
the mask comes from another process and is ignored, when the network goes offline or comes back while
masked, and each `maskpad://` command with its result. It never logs key input. Use `/usr/bin/log`,
because zsh has a built-in `log` command.

## Project Layout

See [Architecture](docs/architecture.md) for session ownership, failure handling and regression tests.

```
MaskPad/App          app entry, menu bar menu, settings model, updater, logging, maskpad command
MaskPad/Mask         mask windows, input blocking, keypad, passcode, lock detection, dimming
MaskPad/HotKeys      global shortcut
MaskPad/Permissions  Accessibility onboarding
MaskPad/Views        settings window
MaskPad/Resources    asset catalog and string catalog
Tests                unit tests
scripts/assets       app, menu bar and DMG artwork
scripts/localization translations, string catalog and Sparkle release notes
scripts/release      versioning, signing, packaging and GitHub releases
scripts/macos        Launch Services cleanup and single-instance checks
.github/workflows    CI checks for main and pull requests
design/logo          source artwork
design/dmg           DMG background and volume icon
docs/images          README images
docs/release-notes   localized notes for GitHub and Sparkle
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security issues privately, as described in
[SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
