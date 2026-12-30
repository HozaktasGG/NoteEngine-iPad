# Decisions and lessons

The larger decisions are explained in [ARCHITECTURE.md](ARCHITECTURE.md#decisions). This list holds the others, mostly things that look odd in the code but were learned the hard way. Add an entry when you find another.

## Editor

| Decision | Reason |
|---|---|
| The canvas controller never becomes first responder; undo swipes are own gesture recognizers | As first responder, iPadOS opened the keyboard with every toolbar menu |
| `PageView`, not the canvas controller, is the delegate of the PencilKit canvas | `PKCanvasViewDelegate` includes `UIScrollViewDelegate`; every canvas would have driven the notebook's scrolling |
| A layer is not editable until its ink is loaded | A stroke on a page that only looks empty would replace the ink on disk |
| Ink that cannot be read is shown as damaged and never overwritten | It may be recoverable from a version or backup |
| Ink of the active layer lies above the objects of that layer | PencilKit draws the canvas as one view; ink in a group is therefore an object |
| The document changes when a drag ends, not while it moves | One drag is one undo step and one save |
| A thin selection, such as a straight line, gets a padded frame and is resized by its length | Its handles lay on top of each other, and touching one enlarged the line six times |
| A whiteboard is a very large page, not an endless one | Every tool, export and the file format work without a second code path |

## PDF

| Decision | Reason |
|---|---|
| All access to a `CGPDFDocument` goes through the lock in `PDFSource` | It is not documented as thread-safe, and tiles are drawn on several threads |
| Annotation overlays are shared per file and outlive `PDFSource` | Loading them again redrew pages that already showed them |
| Highlights are drawn with multiply | Otherwise they cover the text |
| Overlays account for crop box and page rotation | Annotations were misplaced on cropped or rotated pages |
| Handwriting in exported PDFs is an image | PencilKit offers no vector path that looks the same |

## Storage

| Decision | Reason |
|---|---|
| Encode numbers in object payloads with `JSONValue(encoding:)` | `3` and `3.0` changed type after saving, so that equal objects compared as different |
| Geometry in the core uses `CGSize` for offsets | `CGVector` does not exist in Foundation on Linux |
| Pictures are re-encoded when added | Photos contain the place where they were taken |
| `NSCache` holds what can be loaded again; undo history is never dropped | Memory pressure must not cost work |

## Process

| Decision | Reason |
|---|---|
| One macOS job for build and tests | A second macOS job often waited in vain for a machine |
| Spotlight is switched off and the job waits for a quiet machine | Fresh machines are so busy that interface tests time out, whatever the app does |
| Generous timeouts for the first export and the first new notebook | Measured: old and new versions are equally slow on such machines |
| The project moved to a new public repository | macOS builds are free there, and the old history contained a private e-mail address. The old repository stays private |
