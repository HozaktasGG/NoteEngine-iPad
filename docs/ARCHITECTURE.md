# Architecture

## Two layers

| | `NoteEngineCore` | `NoteEngine` app |
|---|---|---|
| Contains | Models, file format, storage, backup, layout maths, autosave timing | Interface, PencilKit, PDF rendering, export |
| May import | Foundation | Everything from Apple |
| Builds on | Windows, Linux, macOS | macOS with Xcode |
| Swift mode | 6, strict concurrency | 5 |

Whatever can lose a note belongs in the core, where it can be tested without an iPad.

## Data flow

```
SwiftUI views ── AppModel ── LibraryModel ──┐
                    │                       ├── WorkspaceStore (actor) ── files
NotebookCanvas ── NotebookSession ──────────┘
 Controller          document, ink, undo, Autosaver
```

- **`WorkspaceStore`** is the only code that touches workspace files. As an actor it serializes them, so a backup never sees half an operation.
- **`NotebookSession`** is one open notebook. It outlives its view, so tabs keep position, zoom and undo.
- **`LibraryModel`** and **`AppModel`** hold interface state. A change is shown after it is on disk; folder edits are shown at once and reverted if saving fails.

## Decisions

### Documents are files; SwiftData holds only what can be rebuilt

The specification suggests SwiftData for metadata. Titles, folders and page structure are stored as JSON next to the notebook instead, and SwiftData keeps PDF search text and reading positions. Reasons: one source of truth, notebooks that stay readable if the database is damaged, simple backups, and storage code that can be tested outside Apple platforms. The database can be deleted at any time without losing a note.

### Undo belongs to the notebook, not to PencilKit

PencilKit registers undo steps with the canvas that was drawn on, but canvases are recycled while scrolling. `NotebookSession` records steps itself. Ink and page changes share one history, and layers in that history are never released from memory.

### Zoom rebuilds the layout

During a pinch UIKit magnifies the views. When it ends, the layout is rebuilt at the new scale, so paper, PDF and ink are sharp. A canvas allocates buffers for its full size, so at high zoom it covers only a window around the visible part of the page (`CanvasWindow`).

### Only nearby pages exist

`PageLayout` finds visible pages by bisection. Views exist for those plus half a screen on each side. Ink is loaded on demand and released again.

### One live canvas per page

Only the active layer is a PencilKit canvas. The layers below and above it are two images, redrawn when a layer, its ink or the zoom changes. Like the canvas, they cover only a window around the visible part of the page, so they are sharp at any zoom. Switching layers covers the page with a snapshot until the new images are ready, so nothing flickers.

### A small image lies below the tiles

Page backgrounds are tiles (`CATiledLayer`). New tiles are needed after every zoom, and the system may drop them at any time. `PagePreviewView` shows the whole page as an image of one megapixel until they are there, so a page is never empty.

### PDFKit stays out of page drawing

Pages are drawn by Core Graphics, as tiles, on several threads and again at every zoom step. Annotations already in a PDF need PDFKit, which is slower and not documented as thread-safe. They are therefore drawn once, in the background, into a transparent second PDF that lies on top (`PDFAnnotationOverlay`). The page appears at once and is redrawn when they are ready. Highlights are multiplied with the page, so the text below stays readable.

### Ink ignores dark mode

PencilKit inverts ink in dark mode. Here paper colour is independent of the app theme, so canvases and exports always use light traits.

## Split workspace

`AppModel.panes` lists the one or two notebooks on screen. Toolbar, menus and shortcuts act on the pane that was touched last. A `NotebookSession` has one canvas, so a notebook appears in one pane at most.

## Extending the canvas

Objects of the lowest layer are drawn as part of the background tiles and stay sharp at any zoom. Objects of other layers are drawn into the same images as the ink around them, so that the order of layers is kept. Object types so far:

- PDF clip: a small PDF asset in the notebook that shows it, so it survives without its source
- Picture: re-encoded when it is added, without location and other metadata
- Group: other objects and ink. The ink is an asset in the format of a layer's ink file

A layer holds one ink drawing and a list of `CanvasObject`s. An object has a frame, a rotation, a `type` string and a JSON payload. A new tool in a later phase adds a type, a renderer and an editor; the file format, page model, undo and backup stay as they are. Older builds keep objects they do not recognise.

## Selection

`SelectionEngine` is a value: a page and its drawings go in, changes are made, and page and changed ink come out. `NotebookSession.replace` then applies both as one undo step. It selects strokes and objects of one or all layers with a loop or a tap, filtered by kind and colour. Hidden and locked layers are left out. The geometry (what is inside a loop, aligning, distributing) is in the core. `SelectionView` only draws the loop and the frame and reports what the user does; the document changes when the finger lifts.

A stroke or object counts as selected when most of it is inside the loop.

## Whiteboards

A whiteboard is a page of 10 000 × 10 000 points. Everything that works on a page therefore works there. Canvas, layer images and tiles only ever cover the visible part. Thumbnails and exports show the used area.

## What needs a custom engine later

Apple's frameworks do not cover these. They must be built and tested as separate modules.

| Feature | Available from Apple | To be built |
|---|---|---|
| Expression parsing, symbolic maths | Nothing | Parser, simplifier, differentiation, exact and approximate results kept apart |
| Numerical maths | Accelerate for linear algebra | Root finding, integration, error reporting |
| 2D graphs | Swift Charts plots functions | Implicit curves, intersections, interaction inside a page |
| 3D graphs | Metal, RealityKit | Surface meshing, axes, picking |
| Technical drawing | Core Graphics | Snapping, geometric constraint solver |
| Circuits, free body diagrams | Nothing | Symbol library, connection model, solvers |
| Handwritten maths | Vision reads text, not equations | Separate recognition subsystem |

## Hardware limits

- Hover needs an M2 iPad Pro or newer with a matching Pencil; squeeze needs Apple Pencil Pro and iPadOS 17.5. PencilKit provides hover previews.
- On-device language models need recent Apple silicon and a newer system version than 17. Phase 5 features must check availability and have a fallback.
