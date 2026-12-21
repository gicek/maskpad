### Fixed

- Auto-mask checks for activity again before covering the screen. If masking fails or Screen Sharing cannot be checked, normal display sleep can resume.
- MaskPad now reports Keychain read and deletion errors so a failed reset no longer appears successful.
- If keyboard and mouse blocking stops and cannot be restored, MaskPad keeps the cover visible and requests a macOS lock. This may interrupt remote access.
