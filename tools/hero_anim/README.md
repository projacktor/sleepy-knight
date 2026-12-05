# Hero animation generator

This directory contains the reusable pure-Python cutout rig for the chibi hero strips. It uses only Pillow and NumPy; no image-generation service or API key is required.

## Generate the knight

From the repository root:

```bash
python3 tools/hero_anim/generate.py --update-manifest
```

The default run reads frame 0 of `/home/projacktor/Projects/hack/advx26/sprite/hero_knight_walk.png`, writes `assets/pixellab/sprites/hero_knight.png` and `hero_knight_walk.png` atomically, regenerates the two knight manifest entries, and writes approval previews plus `metrics.json` and `METRICS.md` to `/home/projacktor/Projects/hack/advx26/sprite/knight_v3_preview/`.

For iteration without touching repository assets:

```bash
python3 tools/hero_anim/generate.py \
  --output-dir "$HOME/.cache/opencode-scratch/sprites-knight/iter" \
  --preview-dir "$HOME/.cache/opencode-scratch/sprites-knight/iter"
```

`--source` overrides the canonical sheet. `--hero` selects a profile from `heroes.json`. `--update-manifest` is intentionally knight-specific until the other profiles are approved.

## Method

1. The canonical frame is partitioned into source-art cutouts: plume, body/head, shield arm, sword arm and blade, and front-leg upper/lower/boot pieces. Small occluded leg areas are repaired from nearby source pixels; configured specks are removed before cutting.
2. The rear leg reuses the unobstructed front-leg art with darker shading. This avoids inventing hidden pixels from the canonical pose and keeps both legs volumetrically consistent.
3. Each leg uses two-bone inverse kinematics from hip to ankle. The boot is a separate rigid cutout, so planted boots remain flat on the 243 baseline while the swinging boot follows a raised arc.
4. The torso and head share one transform. The shield follows the torso, the sword arm has a small counter-phase shoulder rotation, and the plume has a delayed rotation around its root. Dark support shapes behind the cutouts prevent holes when joints move.
5. Every transform uses nearest-neighbor sampling and alpha is thresholded by construction, preserving hard pixel edges and binary alpha. No semi-transparent halo is introduced.
6. After compositing, retain the largest four-connected opaque component; abort if a detached part exceeds 80 pixels. Validation independently rejects multiple components, non-binary alpha, and any frame whose lowest opaque row differs from 243. Metrics include both feet, lift, body top, bounding box, pelvis x, and loop-inclusive difference energy.

## Motion and cadence

The walk samples the eight original contact/down/passing/up poses and their half-steps. Foot targets follow the continuous stance and swing curves; body, plume and sword values interpolate cyclically. Contacts are frames 1 and 9, down 3 and 11, passing 5 and 13, up 7 and 15.

At **9.84 fps**, each 5 px stance interval matches 49.2 frame-px/s of scroll: 40 px per stance and 80 px per 16-frame cycle (1.62601626 s). `sprites.hero_knight_walk.fps` in `assets/manifest.data.json` records the rate. RN still uses its own 8 fps constant. GIF delays are rounded on a cumulative centisecond clock. The generator removes four-disconnected fragments and independently validates and reports eight-connectivity per frame.

The idle strip has four frames at 8 fps. Its body offsets are `[0, -1, -3, -1]` px, with delayed plume motion and both feet fixed on the baseline. This is a side-view breathing idle consistent with the walk. A front-facing idle is not derivable from the available canonical side-view art and would require new artwork.

## Per-hero profile

Add one entry to `heroes.json` after the knight is approved. Coordinates are in canonical 256×256 frame space:

- `canonical_source`, `source_frame`, `output_prefix`: source sheet, frame index, and output names.
- `frame_size`, `baseline`, `facing`: canvas and ground contract.
- `parts`: polygons for plume, shield, sword, leg clearing, front-leg pieces, and body support shapes.
- `repairs`: small polygons whose occluded pixels are filled from the nearest valid pixels in the same leg part.
- `cleanups`: isolated source-art specks to replace before cutting.
- `plume_color`: for the knight, selects the red plume plus its outline while leaving the blue helmet and gold crest in the body.
- `joints`: front/back hips, knee, ankle, sole reference, pelvis, plume root, and sword shoulder.
- `motion`: playback rates, ground speed, foot center/lift, body bob, lean, plume lag, sword counter-swing, and idle poses.

Keep the canonical character recognizable: adjust cutout polygons and motion amplitudes rather than repainting the design. Inspect `contact_sheet.png`, `idle.gif`, and `walk.gif` on every iteration, then review `METRICS.md` for foot travel, baseline, body top, bounding-box stability, and seam energy.
