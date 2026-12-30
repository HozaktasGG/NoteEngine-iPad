# NoteEngine

A native, offline iPad notebook for engineering students: handwriting, PDF annotation and local file ownership, designed to grow into the engineering and study tools described in [docs/ROADMAP.md](docs/ROADMAP.md).

**Status: Phases 1 and 2 are complete. The app builds with Xcode, is tested on an iPad simulator and has been installed on a real iPad.** Writing with Apple Pencil has not been measured systematically yet; see [Verification status](docs/ROADMAP.md#verification-status).

| | |
|---|---|
| Minimum system | iPadOS 17.0, iPad only |
| Build tools | Xcode 16.0 or newer on macOS |
| Dependencies | None beyond Apple's frameworks |
| Network use | None: no account, no server, no analytics |

## Develop on Windows, build in the cloud

Xcode runs only on macOS, so Windows is for editing and a macOS runner does the building.

1. Put this folder into a GitHub repository. Builds are free in a public one. In a private one, macOS minutes count ten times against the free monthly allowance.
2. Edit the Swift files with any editor. New files inside `NoteEngine/`, `NoteEngineTests/` and `NoteEngineUITests/` join the build automatically; the Xcode project does not need to be edited.
3. Push. `.github/workflows/build.yml` runs the tests and attaches two artifacts to the run:
   - `NoteEngine-unsigned-ipa`: the app, ready to be signed with your Apple ID
   - `test-results`: screenshots of the interface and the test log

   Add `[screenshots]` to a commit message to print small copies of the screenshots into the log as well.

The storage core has no Apple-only code and can be tested on Windows directly, with the [Swift toolchain](https://www.swift.org/install/windows/) or Docker:

```bash
docker run --rm -v "${PWD}:/w" -w /w/Packages/NoteEngineCore swift:6.1-noble swift test
```

## Install on your iPad

### From Windows

1. Download and unzip the `NoteEngine-unsigned-ipa` artifact.
2. Sign and install the IPA with a sideloading tool that uses your own Apple ID, such as Sideloadly or AltStore. These are third-party programs that ask for your Apple ID; a separate Apple ID keeps your main account out of it.
3. On the iPad, trust the certificate in **Settings › General › VPN & Device Management**.
4. Turn on **Settings › Privacy & Security › Developer Mode** and restart. The switch appears once a development-signed app has been installed.

### From a Mac

1. Create `Config/Local.xcconfig` with your own values. Git ignores this file.
   ```
   NOTEENGINE_BUNDLE_ID = com.yourname.noteengine
   DEVELOPMENT_TEAM = ABCDE12345
   ```
2. In **Xcode › Settings › Accounts**, add your Apple ID. A free account is enough; the app uses no paid capabilities. Your team ID is shown in the account's details, or on the Membership page of a paid account.
3. Open `NoteEngine.xcodeproj`, select your iPad and press Run. Xcode creates the certificate and profile.
4. Turn on Developer Mode on the iPad when asked, as in steps 3 and 4 above.

### Signature renewal

| Apple ID | Signature lasts |
|---|---|
| Free | 7 days |
| Paid Apple Developer Program | 1 year |

When a signature expires the app stops opening, **but its notes stay on the iPad. Do not delete the app.** Install it again over the existing one and everything is there.

### Updating without losing notes

- Install the new version **over** the old one, with the same Apple ID, bundle identifier and tool. iPadOS treats a different bundle identifier as a new app with an empty library.
- Make a backup first: **Settings › Back up everything…**, saved somewhere outside the iPad.
- Deleting the app deletes its notes. After a reinstall, **Settings › Restore from backup…** brings them back.
- Without a backup, the raw files can also be copied over USB: in Finder or Apple Devices, open the iPad's file sharing, choose NoteEngine and copy the `Workspace` folder.

## Project layout

```
Packages/NoteEngineCore/   Document format, storage, backup, editor geometry (Foundation only)
NoteEngine/                The iPad app: SwiftUI, UIKit, PencilKit, PDFKit, SwiftData
NoteEngineTests/           Rendering, ink, undo and export tests (simulator)
NoteEngineUITests/         User flows, with screenshots
Config/                    Bundle identifier, signing, Info.plist
docs/                      Architecture, format, design, decisions, testing, status, roadmap
AGENTS.md                  Rules for coding agents; CLAUDE.md points to it
```

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing the editor, and [docs/DOCUMENT_FORMAT.md](docs/DOCUMENT_FORMAT.md) before changing anything that is saved.
