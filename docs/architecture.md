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
