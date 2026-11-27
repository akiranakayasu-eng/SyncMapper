# Changelog

## Unreleased (0.1-dev)

- Stage 1 started (2026-11-27): surfaces (quad / mesh), masks, crop, footage (movie / image / test grid / white), Screens with corners and edge blend, full-screen outputs, .syncmap files.
- Fixes after code check 1: no crash when arrow keys follow adding / deleting a surface or changing the mesh; the opened file is written only on ⌘S (safety copy separate); Undo / Redo (a drag is one step); unsaved-changes mark and question on close / open / quit.
- Points no longer jump to the pointer when picked; masks and surface picking follow the mesh bend; masks drawn at 2048 px; mesh points always fall on drawn vertices.
- Files from other versions or edited by hand open with defaults and repaired counts instead of failing or crashing; save errors are shown.
- Footage: drag from the list or from Finder onto a surface, missing-file mark, Replace…, colors. Guides and test grid for lining up. Displays of the same model are told apart (#1, #2) and outputs follow plugging / unplugging. Displays stay awake while outputs are on.
- Fixes after code check 2: clicking the Stage leaves a name / number field (value set, keys back to the Stage); Delete on mask points keeps removing points and never deletes the surface while a point is picked or Mask is on; the last opened file is remembered at launch (footage next to it is found, differences from it count as unsaved); hidden surfaces' points cannot be nudged; starter surfaces are 16:9.
- Fixes after code check 3: holding Delete on mask points stops when the outline is gone (the surface is kept); Don't Save on quit really throws the changes away (the next launch opens the saved file).
