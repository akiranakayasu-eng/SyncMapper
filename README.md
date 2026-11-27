# SyncMapper

**Under development / 開発中.** A simple projection mapping app for macOS: draw surfaces, drop footage on them, line them up. Sister app of [SyncPlayer](https://github.com/akiranakayasu-eng/SyncPlayer).

シンプルなプロジェクションマッピングのソフト。やることは「面を描いて、素材を落として、合わせる」だけ。兄弟ソフトの SyncPlayer と同期の仕組みを共有し、複数のプロジェクター・複数の機械で動かすことを目指す。

Site: https://lecture.nakayasu.com/syncmapper/ (in preparation / 準備中)

## What works now (stage 1, one Mac) / 今できること

- Surfaces on a **Stage** (one plane for all projectors): quad (four corners) or mesh (grid points for curved objects). 面は四角（四隅）かメッシュ（格子の点）。
- Footage: movies (loop), images, test grid, white. Crop the part of the footage to show. 素材の一部だけを貼れる。
- Masks: click points on a surface to cut out a shape (invert to hide). マスク。
- **Screens** (projectors): each shows a part of the Stage (its four corners), so one big surface can be split over several projectors; edge blend per edge. 大きい面を複数のプロジェクターで分担、エッジブレンド。
- Outputs full screen on the chosen display, or in a window when no display is chosen.
- Save / open `.syncmap` (JSON). A safety copy keeps your work if the app quits unexpectedly.

Keys: arrows move the picked point 1 px (⇧ 10 px), Space play/pause, Delete removes the selected surface or mask point, Esc closes outputs, ⌘F outputs on/off, ⌘G guides on outputs, ⌘T test grid on all surfaces, ⌘Z / ⇧⌘Z undo / redo.

Saving: ⌘S writes the .syncmap only when you ask. A safety copy is kept in `~/Library/Application Support/SyncMapper/last.syncmap` and brings back unsaved work after a crash. Choosing Don't Save when quitting throws the changes away: the next launch opens the saved file, or a new show if it was never saved. Footage files that moved are found again when they sit next to the .syncmap or in a `footage` folder beside it.

## Roadmap / 作る順番

1. Stage 1: one Mac (this). 段 1: Mac 1 台で面を合わせる
2. Stage 2: several machines in sync, sharing SyncPlayer's sync core (as a Swift package). 段 2: 複数台の同期
3. Stage 3: exhibitions (autostart, footage distribution, cues). 段 3: 会期中の運用
4. Stage 4: camera auto-calibration (structured light), click a person or object to map onto it, slow-moving targets. 段 4: カメラでの自動合わせ・動的マッピング
5. Stage 5: Windows and Linux (Raspberry Pi 5) machines mixed in. 段 5: Mac・Windows・Linux の混在

## Build / ビルド

```
sh tools/make-app.sh      # -> build/SyncMapper <version>.app
```

Every push is built by GitHub Actions (artifact "SyncMapper …"). Not notarized: right-click → Open the first time.

## License

MIT
