# Known issues

## Open problems

- **The page is a little soft for a moment now and then.** The system drops page tiles, even while nothing changes, and draws them again. Measured on the simulator: all were back at the next look, two seconds later, and still there after ten. `PagePreviewView` covers the gap. How often it happens on a real iPad is unknown.
- **The selection frame ignores the accent colour.** `SelectionView` uses fixed colours, always the default violet and the dark toolbar colour, whatever theme and accent are set.
- **GitHub sometimes has no macOS machine.** The job then ends without a step. See [TESTING.md](TESTING.md#github-actions).

## Not verified

The simulator has no Pencil and more memory than an iPad. Until the owner reports results, these are unknown: Pencil latency, palm rejection, pinch zoom, three-finger undo, memory with long PDFs, the time a long export takes, restoring through the system file picker. The checklist is in [ROADMAP.md](ROADMAP.md#verification-status).

## Limits by design

- Highlights, comments and form entries already inside an imported PDF are displayed and exported, but cannot be edited.
- Password-protected PDFs cannot be imported.
- Handwriting in exported PDFs is an image at 216 dpi; PDF text and paper stay vector.
- Zooming redraws at full sharpness only when the fingers lift.
- The palette actions of double tap and squeeze do nothing yet.
- One window at a time.
- Layers belong to one page.
- A whiteboard is very large (3.5 × 3.5 m), not endless. It is exported as one page or picture.
- A group is an object. Its handwriting lies below the other handwriting of the layer and can be erased or changed only after ungrouping.
- Selections cannot be rotated.
- Pasting works inside the app only.
- Search does not cover handwriting or scanned pages.
- A notebook cannot be shown twice in the split workspace.
- Clips do not include the user's handwriting.
