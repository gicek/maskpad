# MaskPad development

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

See [Architecture](ARCHITECTURE.md) for session ownership, failure handling and regression tests.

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
