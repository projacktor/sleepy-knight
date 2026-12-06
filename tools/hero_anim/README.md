# Hero animation generator

This directory contains the reusable pure-Python cutout rig for the chibi hero strips. It uses only Pillow and NumPy; no image-generation service or API key is required.

Revision 7 renders every frame on a strict logical pixel grid and upscales with NEAREST, so the output is true pixel art: every `block_size x block_size` block of the 256x256 frame is 100% uniform, alpha is binary, and each frame quantizes to a compact palette (32 colors for the knight). The procedural legs are shaded in the same navy armour palette as the torso and helmet (no separate steel colour): straight thick columns with a one-pixel lit front edge, a mid-tone field, a shaded back third and a deep core shadow on the back edge, into side-view boots whose top edge reads light toe cap | gold ankle cuff | dark heel, with a rounded front-top corner and a stepped-in heel, pitching gently with the stride, plus a hip tasset and a short tasset cast shadow across the top of each leg. The shield polygon is a single simple loop with zero interior holes, and the cutout is scrubbed of specular texels and every texel below its gold tip before compositing.

## Generate the knight

From the repository root:

```bash
python3 tools/hero_anim/generate.py --update-manifest
```

The default run reads frame 0 of `/home/projacktor/Projects/hack/advx26/sprite/hero_knight_walk.png`, writes `assets/pixellab/sprites/hero_knight.png` and `hero_knight_walk.png` atomically, regenerates the two knight manifest entries, and writes approval previews plus `metrics.json` and `METRICS.md` to `/home/projacktor/Projects/hack/advx26/sprite/knight_v5_preview/`. It updates only `assets/manifest.data.json`; the Godot integration tree has no TypeScript sources left, so `assets/manifest.ts` is never read or written. `grid_comparison.png` renders frame 0 at both block sizes on a Journey-scale mock (HERO_SCALE 0.52 on a 360x640 viewport upscaled 3x, on `godot_assets/journey/tiles/tile_01.png`) so the block-size choice stays auditable.

For iteration without touching repository assets:

```bash
python3 tools/hero_anim/generate.py \
  --output-dir "$HOME/.cache/opencode-scratch/sprites-knight/iter" \
  --preview-dir "$HOME/.cache/opencode-scratch/sprites-knight/iter"
```

`--source` overrides the canonical sheet. `--hero` selects a profile from `heroes.json`. `--block-size` overrides the configured logical grid (2 = 128x128, 4 = 64x64). `--update-manifest` is intentionally knight-specific until the other profiles are approved.

## Method

1. The canonical frame is partitioned into source-art cutouts: plume, body/head, shield arm, sword arm and blade, plus dark support shapes behind the torso. Small configured specks are removed before cutting. The `sword_widen` window (x=102..142, y=178..212) plus a connectivity pass captures every silver/white blade texel around the blade tip and edge into the sword cutout, and the widened exclusion keeps those texels out of every other part — zero blade pixels can leak into leg art (the blade predicate is also asserted against the leg palette).
2. Every cutout is downsampled onto the logical grid: one median color and one all-or-nothing alpha decision per block. All colors then snap to one compact median-cut palette (plus forced outline/armor/gold entries), giving razor-sharp blocks with no anti-aliased gradients.
3. Legs are procedural shaded armor posed per frame by two-bone IK on the logical grid. The thigh capsule keeps Rev 7's geometry exactly (`upper_radius 17` source px = a 17-logical-pixel column), because everything it paints above source row 182 is frozen; the shin capsule (`lower_radius 15` source px = a 15-logical-pixel column) meets it at the knee so the two read as one straight thick column, with a lighter three-row steel knee plate over the joint. The boot is a side-view foot, 24 logical pixels wide at its widest row and 10 rows tall: `toe_reach 6` past the shin towards `-x`, `heel_reach 3` past it towards `+x`, the front-top corner stepped back `toe_corner 1` pixel so the toe box reads rounded, and the heel stepped in `heel_taper 1` pixel over the bottom `heel_taper_rows 4` rows. Its top edge reads, left to right, the light steel toe cap (`STEEL_HI` on the outer row, `STEEL_LIT` under it), the gold ankle cuff (`#deaf31` front, `#c1962f` mid, `#ae7405` back) exactly as wide as the shin, and the dark heel (`STEEL_SHADE`); below that a `STEEL_MID`/`STEEL_BODY` field with a dark heel column, and one flat dark `STEEL_SOLE`/`STEEL_DARK` sole row on row 243. The hip tasset keeps its Rev 7 curved gold trim edge. A lifted boot rotates around the ankle with the stride (`-12°` kick-off behind the body, `-4°` mid-swing, `+12°` forward heel-strike reach -- softened from Rev 7's +/-30 so the plate does not read as a paddle); a planted boot stays flat, so `lowest_row == 243` holds. Anything the hyperflexed knee of a lifted foot leaves under the sole is dropped so the boot keeps one clean flat bottom edge. The far leg paints every ramp one stop darker for silhouette depth. Each posed leg gets a clean 1-logical-pixel dark outline `(7, 18, 34)` re-applied around its silhouette before the torso composites over the hip joint.
4. Rigid parts never rotate: `body`, `shield` and `sword` only translate by whole logical pixels (integer `dx`/`dy` multiples of `block_size`), the plume trails with an integer logical-pixel column wave, and the upper body bobs 1 logical pixel per step. No affine resampling is applied anywhere, so interior helmet visor, shield cross and blade pixels stay pixel-identical across frames — validated per frame against interior anchor boxes.
5. The shield polygon is one simple clockwise loop around the outer perimeter, with the gauntlet bulge spliced between `[87, 129]` and `[78, 197]`; there is no self-intersection, so the even-odd `ImageDraw.polygon` fill can never XOR-cut a hole in the shield face. The cutout is then cleaned before compositing: cool specular texels clipped in from the belt/blade mask boundary are repainted to the nearest shield field color (no white/silver scratch across the rim), every texel below the lowest gold row is dropped (the gold tip is the bottom point), and a final frame pass erases any non-shield opaque pixel in the window directly below the placed tip. Validation asserts zero interior shield alpha holes, that the composited shield pixels in every idle and walk frame match idle frame 0 at their placed offset, and rejects any stray texel below the tip.
6. After compositing, retain the largest four-connected opaque component; abort if a detached part exceeds 80 pixels. Validation independently rejects multiple components, non-binary alpha, any frame whose lowest opaque row differs from 243 (HERO_SOLE = 244/256 stays exact), block non-uniformity (`block_exactness == 1.0`), palette overflow (<= 36 colors per frame), non-integer part offsets, and any rigid-part pixel change inside the anchor boxes. Metrics include both feet, lift, body top, bounding box, pelvis x, block exactness, color counts, and loop-inclusive difference energy.

## Motion and cadence

The walk is 8 crisp frames at **6.15 fps**: 32 px stance travel per step, 8 px per stance frame (an exact multiple of both block sizes, so the planted boot advances whole logical pixels every frame), 64 px per 2-frame-step cycle at 49.2 frame-px/s of scroll — `walk_fps = round(8 * 49.2 / 64, 2) = 6.15`. `sprites.hero_knight_walk.fps` in `assets/manifest.data.json` records the rate. RN still uses its own 8 fps constant. GIF delays are rounded on a cumulative centisecond clock. The generator removes four-disconnected fragments and independently validates and reports eight-connectivity per frame.

The idle strip has four frames at 8 fps: a 1-logical-pixel breathing bob on the torso/head/arms while both boots stay planted on the baseline, with the sword/shield counter-shift and plume column wave from `heroes.json`. A front-facing idle is not derivable from the available canonical side-view art and would require new artwork.

## Per-hero profile

Add one entry to `heroes.json` after the knight is approved. Coordinates are in canonical 256×256 frame space; motion amplitudes are in **logical pixels** (multiplied by `block_size` at render time):

- `canonical_source`, `source_frame`, `output_prefix`: source sheet, frame index, and output names.
- `frame_size`, `baseline`, `facing`, `block_size`: canvas, ground contract, and logical grid.
- `parts`: polygons for plume, shield, sword (plus the `sword_widen` tip/edge window), leg clearing, and body support shapes.
- `cleanups`: isolated source-art specks to replace before cutting.
- `plume_color`: for the knight, selects the red plume plus its outline while leaving the blue helmet and gold crest in the body.
- `joints`: front/back hips, knee, ankle, sole reference, pelvis, plume root, and sword shoulder.
- `leg`: capsule radii, the `boot` block (`top` row offset from the ankle, `rows`, `toe_reach`, `heel_reach`, `cuff_rows`, `toe_corner`, `heel_taper`, `heel_taper_rows` and kick-off/mid-swing/forward `pitch_deg`), steel and gold ramp stops (bright to dark), and optional tasset span overrides (silver/white blade-like colors are rejected).
- `anchors`: interior boxes (helmet visor, shield cross, sword blade) used to prove rigid-part translation per frame.
- `motion`: playback rates, ground speed, foot center/lift (which also drives the boot pitch phase), integer body bob, sword/shield counter-shifts, plume wave, and idle poses.

Keep the canonical character recognizable: adjust cutout polygons and motion amplitudes rather than repainting the design. Inspect `contact_sheet.png`, `frames_1x.png`, `legs_3x.png`, `walk_in_game_right_3x.png`, `grid_comparison.png`, `idle.gif`, `walk.gif` and `walk_right.gif` on every iteration, then review `METRICS.md` for foot travel, baseline, body top, bounding-box stability, palette size, tip-sweep counts and seam energy.
