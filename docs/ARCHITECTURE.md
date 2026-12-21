# Mask lifecycle

The menu, shortcut and URL handler enter through `MaskActions`. Idle activation uses
`MaskAutoEngage`. Both call `MaskController.engage()` on the main actor. A successful
session owns one input tap, one unlock model and a window for each display. Rebuilding
windows reuses the model so changing displays preserves failed attempts and cooldowns.

## Ownership and failure handling

| Owner | Responsibility | Failure behavior |
| --- | --- | --- |
| `MaskAutoEngage` | Poll HID idle time, check media and Screen Sharing, manage the standby sleep assertion | Discard stale results after activity or configuration changes. Release the assertion on failure and retry on later polls. |
| `MaskPasscodeStore` | Read the current Keychain item on engagement | Distinguish absence from unreadable data. Announce a reset only after deletion succeeds or the item is already absent. |
| `MaskController` | Start the input tap before displaying windows and monitor it while masked | Refuse to start without input blocking. If recovery fails mid-session, keep the cover, release both sleep assertions and request a system lock. |
| `MaskDisplayCoordinator` | Manage activity, brightness and display overlays | Wake on display changes or an inconclusive sharing check. Ignore probes from an earlier session. |
| `SystemLockTracker` | Distinguish a real lock from a brief sleep within the password grace period | Keep the mask while the lock is unconfirmed. |

Use `MaskClock` for elapsed time across sleep. Use wall time for the clock shown to the user.
Screen Sharing detection looks for inbound TCP connections on port 5900. Other remote
desktop protocols may be invisible to it.

## Verifying a change

Run `make check`. Start with `ProtectionRegressionTests.swift` for injected service failures,
`MaskTapPolicyTests.swift` for event routing and `SystemLockTrackerTests.swift` for sleep transitions.
Use a test Mac for the following checks. The last check can interrupt a remote session.

1. Start a mask, enter a partial code and reconnect a display. Check that all displays are covered
   and the same keypad state appears on each.
2. Let the display dim, wake it with a click and check that the click does not select a digit.
3. Check a short sleep within the password grace period and a full lock followed by login.
4. Revoke Accessibility access during a mask. If input blocking fails, check that macOS receives
   a lock request. Restore access and confirm a new session starts normally.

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
