### Changed
- `--ui-timing` separates the UI's CPU work from the render-batch submission: new `Minimap_Submit`/`Panel_Submit` sections (forced `rlgl.DrawRenderBatchActive` after each draw), a `Pre_Flush` line outside the total and the scissor cuts per frame (#317).
