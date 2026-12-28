# Roadmap

## Phase 1: native foundation (complete)

- Library: nested folders with colours, icons, pinning and drag and drop; search across titles, folders and PDF text; filters, sorting, grid and list; multi-selection; duplicate, move, archive, export; Recently Deleted for 30 days
- Editor: continuous scrolling, zoom from 25 % to 600 %, page strip, page overview, full screen, basic tabs
- Tools: ballpoint, fountain pen, technical pen, pencil, highlighter, object and partial eraser, lasso, undo and redo, Pencil double tap and squeeze
- Paper: seven templates, five colours, adjustable spacing, A4, A3, Letter and custom sizes
- PDF: import from Files, share sheet and drag and drop; handwriting and highlighting on pages; original kept untouched
- Safety: autosave, saving in the background, recovery, backup and restore
- Export: annotated PDF, original PDF, page as PNG, editable notebook file

Basic tabs were moved up from Phase 2 because the editor layout depends on them.

### Known limitations

- Highlights, comments and form entries already inside an imported PDF are displayed and exported, but cannot be edited.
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
| iPad app | Builds with Xcode 16.4. Unit and interface tests pass on an iPad Pro 13-inch simulator, on every push: drawing, undo, reopening, layers, version history, PDF import, search, bookmarks and export, cutting out questions, split workspace, movable objects, toolbar position, backup creation, tabs, portrait |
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
8. Two layers with different opacity, writing on the lower one, zooming in
9. Split workspace: writing on one side while the other scrolls, moving the divider, rotating the iPad
10. Moving and resizing a clip with finger and Pencil
11. Exporting a long annotated PDF. On overloaded build machines this once took over a minute; on an iPad it should take seconds

## Phase 2: advanced editor

Done:

- Layers: add, rename, reorder, hide, lock, opacity, duplicate, merge. Pens and erasers change the active layer only.
- Version history with preview, restore and named versions
- PDFs: table of contents, bookmarks, text search with marked results, annotations already in the file
- Split workspace: two notebooks side by side, or one above the other in portrait
- Exercise extraction: an area of a PDF page becomes a movable clip on a new page, with a link back to its source
- Objects on the page: select, move, resize, duplicate, delete
- Writing tools at the top, left or right; order and visibility can be changed

Limits: layers belong to one page. Layers that are not active are images, sharp up to about 200 % zoom on an A4 page. Search does not cover handwriting or scanned pages. A notebook cannot be shown twice in the split workspace. Clips do not include the user's handwriting. The lasso selects ink, the object tool selects objects; one selection across both does not exist yet.

Next: selection filters and grouping, layer transfer, infinite canvas, custom paper templates, PDF merging and page extraction.

## Phase 3: engineering toolkit

Calculator, unit converter, Formula Vault, equations, numerical maths, 2D and 3D graphs, technical drawing, free body diagrams, schematics. The tool rail on the right of the design reference arrives here, when its buttons do something.

## Phase 4: academic productivity

Flashcards, spaced repetition, active recall, exam mode, audio with synchronized ink, internal links, knowledge graph.

## Phase 5: offline intelligence

Handwriting recognition and search, handwritten maths, transcription, summaries, semantic search.
