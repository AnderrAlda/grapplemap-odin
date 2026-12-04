### Added
- Keyboard routing for phase 5 (`src/ui/focus.odin`, not wired yet): one owner per key per frame (help overlay, search field, bindings and camera), typed `/` and `?` aliases; bindings for P, Ctrl+F, Alt+←/→, 1–5 and F1, whose panel, search, presets, help and history arrive with #281–#284 (#280).

### Changed
- Bindings match their modifiers exactly: Ctrl or Alt plus a viewer key (Ctrl+N, Alt+M) no longer fires it (ADR 0009 d5, #280).
