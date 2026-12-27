# Roadmap

## Phase 1: native foundation (this version)

- Library: nested folders with colours, icons, pinning and drag and drop; search across titles, folders and PDF text; filters, sorting, grid and list; multi-selection; duplicate, move, archive, export; Recently Deleted for 30 days
- Editor: continuous scrolling, zoom from 25 % to 600 %, page strip, page overview, full screen, basic tabs
- Tools: ballpoint, fountain pen, technical pen, pencil, highlighter, object and partial eraser, lasso, undo and redo, Pencil double tap and squeeze
- Paper: seven templates, five colours, adjustable spacing, A4, A3, Letter and custom sizes
- PDF: import from Files, share sheet and drag and drop; handwriting and highlighting on pages; original kept untouched
- Safety: autosave, saving in the background, recovery, backup and restore
- Export: annotated PDF, original PDF, page as PNG, editable notebook file

Basic tabs were moved up from Phase 2 because the editor layout depends on them.

### Known limitations

- Highlights, comments and filled form fields that already exist inside an imported PDF are not displayed or included in the annotated export. The original file keeps them.
- Password-protected PDFs cannot be imported.
- Handwriting in exported PDFs is an image at 216 dpi; PDF text and paper stay vector.
- Zooming redraws at full sharpness only when the fingers lift.
- The palette actions of double tap and squeeze do nothing yet.
- One window at a time.

## Verification status

| Part | Status |
|---|---|
| Storage core | Unit tests pass with Swift 6.1 on Linux, on every push |
| Crash safety | Process killed 180 times while writing; workspace intact every time |
| Large backups | 5.4 GB backup written and verified |
| iPad app | Builds with Xcode 16.4. Unit and interface tests pass on an iPad Pro 13-inch simulator, on every push: drawing, undo, reopening, PDF import and export, backup creation, tabs, portrait |
| Import and restore through the system file picker | Not tested automatically; the code behind both is |
| Pencil latency, palm rejection, pinch zoom, three-finger undo, memory, large PDFs | **Not tested; needs a real iPad** |

First checks on a real iPad:

1. Writing at 100 %, 300 % and 600 % zoom, including while the page is still moving
2. Scrolling with one finger while writing with Pencil; two-finger scrolling with finger drawing on
3. Undo by button, keyboard and three-finger swipe
4. A 300-page PDF: opening, fast scrolling, memory in Xcode's debugger
5. Force-quitting directly after a stroke, then reopening
6. All of it in airplane mode
7. Backup, delete the app, reinstall, restore

## Phase 2: advanced editor

Layer panel, selection filters and grouping, split workspace, table of contents and bookmarks for PDFs, exercise extraction, existing PDF annotations, infinite canvas, custom templates, version history, custom toolbars with left-handed layout.

## Phase 3: engineering toolkit

Calculator, unit converter, Formula Vault, equations, numerical maths, 2D and 3D graphs, technical drawing, free body diagrams, schematics. The tool rail on the right of the design reference arrives here, when its buttons do something.

## Phase 4: academic productivity

Flashcards, spaced repetition, active recall, exam mode, audio with synchronized ink, internal links, knowledge graph.

## Phase 5: offline intelligence

Handwriting recognition and search, handwritten maths, transcription, summaries, semantic search.
