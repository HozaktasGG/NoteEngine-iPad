# Instructions for coding agents

NoteEngine is a native, offline iPad notebook for engineering students. It is a working app that its owner uses on a real iPad with real notes. Extend it; do not restart or restructure it.

The owner speaks Turkish and works on Windows without a Mac. Talk to the owner in plain Turkish. Code, comments, interface texts, commit messages and these documents are in English.

## Read before you start

| Always | When it matters |
|---|---|
| This file | [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing the editor or rendering |
| [docs/HANDOFF.md](docs/HANDOFF.md): state of the work, next steps | [docs/DOCUMENT_FORMAT.md](docs/DOCUMENT_FORMAT.md) before changing anything that is saved |
| [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md) | [docs/DECISIONS.md](docs/DECISIONS.md) before "simplifying" something that looks odd |
| | [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) before changing the interface |
| | [docs/TESTING.md](docs/TESTING.md) before claiming that something works |
| | [docs/FEATURE_STATUS.md](docs/FEATURE_STATUS.md), [docs/ROADMAP.md](docs/ROADMAP.md), [docs/SPECIFICATION.md](docs/SPECIFICATION.md) before planning a feature |

## Rules that are not negotiable

1. **Native only.** Swift, SwiftUI, UIKit, PencilKit, PDFKit. No web views, no Electron, no PWA.
2. **Offline only.** No account, server, analytics or cloud dependency. Notes, PDFs and handwriting never leave the iPad.
3. **No third-party packages** without the owner's explicit approval.
4. **Never risk notes.** Follow the safety rules in [docs/DOCUMENT_FORMAT.md](docs/DOCUMENT_FORMAT.md#safety-rules). Existing notebooks must open in every later version. The owner's app is updated over the old one, never reinstalled.
5. **No fake features.** Something that does not work yet is left out or marked as planned, never a button that pretends.
6. **Keep the bundle identifier** `app.noteengine.personal`. Another one makes iPadOS treat the app as new, with an empty library.
7. **No bypassing of code signing** or other device security.
8. **The repository is public.** No personal data, tokens, e-mail addresses or signing files in files or commits.
9. **Report honestly.** See the levels in [docs/TESTING.md](docs/TESTING.md#what-counts-as-verified). On Windows and Linux the app target cannot be compiled; never say it builds or works because it looks right.

## Where code goes

```
Packages/NoteEngineCore/   models, file format, storage, backup, geometry. Foundation only, Swift 6 mode
NoteEngine/App/            app state (AppModel), root view
NoteEngine/Core/           design system, rendering, search index
NoteEngine/Features/       Library, NotebookEditor, PencilEngine, PDFEngine, Settings
NoteEngine/Shared/         small shared views
NoteEngineTests/           app tests; NoteEngineUITests/ interface tests with screenshots
```

- Whatever can lose a note, and all geometry, belongs in the core, with tests that run on Linux.
- New files in these folders join the build by themselves. Do not edit `NoteEngine.xcodeproj` for them.
- `WorkspaceStore` is the only code that touches workspace files. `NotebookSession` is the only code that changes an open notebook.
- Every change to a notebook is one undo step through `NotebookSession`.
- New kinds of content are new `CanvasObject` types, not new fields in the page model.

## Conventions

- Minimum iPadOS 17.0. Newer APIs need an availability check and a fallback.
- `async`/`await` and actors; no Combine. Heavy work stays off the main thread and can be cancelled.
- Colours, radii and fonts come from `Theme` and `HexColor`, never as literals in views.
- Comments say why, not what. Prefer few, short files with clear names over layers of abstraction.
- Interactive views get an accessibility label; tests find views through identifiers such as `tool-eraser`.
- Use `Log` (OSLog) without note content.

## Working in this repository

1. Keep changes small and in one topic. Do not reformat code you do not change.
2. Run the core tests and the syntax check locally ([docs/TESTING.md](docs/TESTING.md#local-checks)).
3. The real build and the app tests run on GitHub after a push. Read the result before calling something done.
4. For interface changes, look at the screenshots of that run.
5. Commit messages: one imperative sentence in English. Push to `main` only with the owner's approval.
6. Only one agent changes files at a time. Others review.
7. At the end, update [docs/HANDOFF.md](docs/HANDOFF.md), and the other documents if they are no longer true.

## Roles

**Lead developer (Claude):** plans, writes code, keeps architecture, design and documents consistent.

**Reviewer (Codex):** reads the actual diff and reports defects. Suggests; does not rewrite. For each finding: file and line, what goes wrong, with which input, and how sure you are. Order of importance:

1. Lost or damaged notes: write order, migration, undo, deletion, backup
2. Concurrency: main actor work, actor reentrancy, cancelled tasks, PDF access outside its lock
3. Memory with long PDFs, high zoom and whiteboards
4. Wrong behaviour that the owner would notice
5. Missing tests

Style preferences are not findings. If something looks wrong but [docs/DECISIONS.md](docs/DECISIONS.md) explains it, it is not a finding either, unless the reason no longer holds.
