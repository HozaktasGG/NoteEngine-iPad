# Document format

## Workspace

```
Documents/Workspace/
  library.json                 folders
  settings.json                preferences
  Notebooks/<uuid>.noteengine/ one directory per notebook
```

## Notebook package, schema version 1

```
manifest.json        title, kind, folder, favourite, archive and trash state, dates, page count
document.json        pages → layers → objects; assets; default paper
ink/<layer>.ink      one drawing per layer
assets/<uuid>.pdf    imported files and clips, never modified
versions/            version history, see below
```

- Every entity has a stable UUID. The directory name is the notebook's identity.
- Lengths are PDF points (1/72 inch) with the origin at the top left. Colours are `#RRGGBBAA` in sRGB.
- `.ink` is a 20-byte header (`NEIK`, version, length, CRC-32) followed by PencilKit's `PKDrawing` data.
- A page may have a `bookmark`, which is its title in the bookmark list.
- An object of type `pdfClip` shows an asset. Its payload holds `assetID` and the source: `sourceNotebookID`, `sourcePageID`, `sourceTitle`, `sourcePageNumber`.
- A layer without an `.ink` file has never been drawn on. A damaged file is reported, shown read-only and never overwritten.

## Version history

```
versions/<uuid>.json            date, reason, name, page count, ink file of every layer
versions/<uuid>.document.json   page structure at that time
versions/ink/<layer>-<checksum>-<length>.ink
```

- Files in `versions/ink` are hard links to the files in `ink/`, which are only ever replaced, never changed. A version therefore costs space only for layers edited after it, and versions share files.
- A version is made at the first change after opening a notebook and then every ten minutes, always from the state on disk before it is overwritten. All versions of the last day are kept, then one per day for a month, then one per week for a year. Versions the user saves are kept until deleted.
- Restoring first saves the current state as a version. Ink that differs is written under new layer ids, so the notebook changes in one atomic step.
- Backups include the history. Single exported notebooks do not, so that deleted content is not handed to others.

## Shared files

| Extension | Content |
|---|---|
| `.noteengine` | ZIP archive of one package |
| `.noteenginebackup` | ZIP archive with `backup.json` and the complete workspace under `Workspace/` |

Both use uncompressed ZIP, so any ZIP program can open them after renaming. Repacking them with compression makes them unreadable to the app.

## Safety rules

1. JSON and ink are written to a temporary file, flushed, then renamed over the old one.
2. The previous version of each JSON file is kept as `.prev` and used if the current one is damaged.
3. Ink is written before the page structure that refers to it.
4. New notebooks are assembled in `.staging` and moved into place when complete. Permanent deletion works the other way round.
5. Deleting a page edits `document.json` only. Its ink is removed the next time the notebook is opened, and never after a recovery.
6. A backup is verified completely before a restore changes anything. Restoring never deletes current notebooks.
7. A file from a newer schema is refused, never downgraded or overwritten.

## Changing the schema

Adding an optional setting to `AppSettings` needs nothing. For other changes:

1. Raise `currentSchemaVersion` of the type.
2. Add a step to `SchemaMigrator` keyed by the version it upgrades from. Never edit an existing step.
3. Keep the old fixture in `SerializationTests` and add one for the new version.

New canvas object types need no schema change.
