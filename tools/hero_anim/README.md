# Hero animation rig

The Pillow and NumPy generator builds four idle and eight walk frames from one 256×256 source frame. It draws the approved two-bone legs on a 2-pixel logical grid and upscales with nearest-neighbour sampling. Walk is 6.15 fps; the idle preview is 8 fps and the Godot pack uses the knight's 2 fps idle cadence.

## Parallel hero recipe

Each hero worker may commit exactly three files: `tools/hero_anim/profiles/<class>.json`, `assets/pixellab/sprites/hero_<class>.png`, and `assets/pixellab/sprites/hero_<class>_walk.png`. The integrator produces the pack export, manifest, 1-bit strips and widget portraits after collecting the heroes. Do not edit another worker's profile or assets.

1. Copy `profiles/knight.json` to `profiles/<class>.json`. Set the source, output prefix, frame and cutout polygons for the artwork. Inspect the source enlarged with nearest-neighbour scaling and sample its own armour and trim colours for the leg ramps and outline.
2. Set `parts` and `blit_order`, joints, anchors and motion. Empty or absent accent, front prop, weapon, body, support or exclusion polygons are skipped. Enable `shield_cleanup` only for a knight-style shield, and `legacy_upper_leg` only for the approved knight.
3. Generate and inspect all twelve frames, source comparison, lower-body crops and Journey-scale preview:

   ```bash
   python3 tools/hero_anim/generate.py --hero <class> --preview-dir /path/to/preview
   ```

4. Commit the profile and two colour strips after checking the previews and metrics. The integrator updates a single hero with `python3 tools/hero_anim/generate.py --hero <class> --update-manifest`, or all profiles with `python3 tools/hero_anim/generate.py --update-manifest --all`, then regenerates the pack and other outputs.

The source is a horizontal sheet; coordinates are in 256×256 source-frame pixels. `--source` overrides its path, `--output-dir` directs strips elsewhere for iteration, and `--block-size` is available for grid comparisons. The generator does not read or write TypeScript. `heroes.json` is the historical knight profile; active profiles live in individual files.

## Profile

- `canonical_source`, `source_frame`, `output_prefix`, `frame_size`, `baseline`, `facing`, `block_size` identify input, output and grid.
- `parts` contains polygons `headgear_accent`, `front_prop`, `weapon`, `body`, `legs_clear`, `torso_support`, `head_support`, `pelvis_support`; `weapon_widen` optionally includes connected light blade texels and `front_prop_clear` removes source remnants. `cleanups` describes a source speck polygon.
- `blit_order` lists `headgear_accent`, `body`, `front_prop`, `weapon` once each; support and procedural legs are behind these. `shield_cleanup` opts in to shield-specific scrubbing, tip stripping and the tip sweep.
- `outline` and `leg.steel` (seven bright-to-dark RGB stops) and `leg.gold` (five trim stops) control outline, armour and cuff colours. The approved dimensions are thigh 17, shin 15, and boot 24 logical pixels wide by 10 rows at block size 2.
- `joints`, `anchors`, and `motion` specify IK, interior rigid-part checks and integer translations; missing optional part motion defaults to zero. Accent wave is deliberately deformable; other layers are rigid translations.

The generator checks binary alpha, exact pixel blocks, at most 32 colours, a single connected silhouette, the row 243 baseline, rigid layers and configured anchors, shield-tip cleanup when enabled, and approved leg dimensions. Small detached source specks are removed by silhouette cleanup and reported in metrics; a detached component larger than 80 source pixels aborts. Inspect the result visually, including identity and blade separation, rather than treating automated checks as artwork approval.
