# Testing and builds

## What counts as verified

Use exactly these words when reporting. Each level includes the ones above it only if they were really done.

| Level | Meaning | Where |
|---|---|---|
| Written | Code exists | anywhere |
| Syntax checked | `swiftc -parse` accepts it. Says nothing about types or Apple's frameworks | Docker |
| Core tested | `NoteEngineCore` compiles and its tests pass | Docker, GitHub |
| Built | Xcode compiles the app for iPad | GitHub |
| Simulator tested | App and interface tests pass on an iPad simulator | GitHub |
| Seen | Someone looked at the screenshots of that run | GitHub |
| Device tested | The owner tried it on the iPad and said so | iPad |

Pencil latency, palm rejection and real memory use can only be judged on the device.

## Local checks

Both need Docker, on Windows in PowerShell from the repository folder:

```bash
docker run --rm -v "${PWD}:/w" -w /w/Packages/NoteEngineCore swift:6.1-noble swift test
```

```bash
docker run --rm -v "${PWD}:/w" swift:6.1-noble swiftc -frontend -parse /w/NoteEngine/Features/PencilEngine/PageView.swift
```

The first creates `Packages/NoteEngineCore/.build`, which Git ignores. Build folders of Windows and Linux do not mix; delete it after switching.

## GitHub Actions

`.github/workflows/build.yml` runs on every push to any branch. A new push to the same branch cancels the run before it.

| Job | Machine | Does |
|---|---|---|
| Core tests | Linux | `swift test` for the core |
| App and UI tests | macOS 15, Xcode 16.4 | Builds the app for iPad and uploads the unsigned IPA, then waits for a quiet simulator, runs all tests and exports screenshots |

The IPA is uploaded before the tests run. An IPA alone does not mean that the tests passed.

Words in the commit message:

| Text | Effect |
|---|---|
| `[skip ci]` | No run. For changes to documents only |
| `[screenshots]` | Prints small screenshots into the log as base64 (`SHOT-BEGIN`, `SHOT-DATA`), and the element tree of failed tests, for reviewers who can read logs but not download artifacts |
| `[repeat testName]` | Runs one interface test five more times, to tell a flaky test from a fault |

Reading results with the GitHub CLI:

```bash
gh run list --limit 5
```

```bash
gh run view RUN_ID --log | grep -E "error:|Test Case.*failed|TEST (FAILED|SUCCEEDED)"
```

```bash
gh run download RUN_ID
```

A run normally takes about half an hour. If the macOS job ends as cancelled or failed **without a single step**, GitHub had no free machine. That is not a fault in the code; start it again:

```bash
gh run rerun RUN_ID --failed
```

## What the tests cover

- **Core** (`Packages/NoteEngineCore/Tests`): file format and migration, damaged files, versions, trash, backup and restore, folders, layers, objects, selection geometry, page layout, toolbar layout.
- **App** (`NoteEngineTests`): rendering, ink, undo, layers, versions, PDF navigation and export, clips, split workspace, selection, merging PDFs, copying pages, templates, pictures. Base class `AppTestCase` offers a temporary workspace, sample PDFs and strokes.
- **Interface** (`NoteEngineUITests`): whole user flows with screenshots (`capture`). The launch argument `-uiTesting` uses an empty temporary workspace; `-importSamplePDF` adds a three-page PDF. Both exist in debug builds only.

A bug fix comes with a test that fails without it, in the core if possible. Interface tests must find views by identifier: labels such as "Select" exist more than once.
