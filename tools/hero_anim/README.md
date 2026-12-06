# Hero animation rig

The Pillow and NumPy generator builds four idle and eight walk frames from one 256×256 source frame. It draws the approved two-bone legs on a 2-pixel logical grid and upscales with nearest-neighbour sampling. Walk is 6.15 fps; the idle preview is 8 fps and the Godot pack uses the knight's 2 fps idle cadence.

## Parallel hero recipe

Base each hero fix on `godot/sprites-heroes-all`. Each hero worker may commit exactly three files: `tools/hero_anim/profiles/<class>.json`, `assets/pixellab/sprites/hero_<class>.png`, and `assets/pixellab/sprites/hero_<class>_walk.png`. The integrator produces the pack export, manifest, 1-bit strips and widget portraits after collecting the heroes. Do not edit another worker's profile or assets.

1. Start from the hero's existing profile or copy the closest profile to `profiles/<class>.json`. Set the source, output prefix, frame and cutout polygons for the artwork. Inspect frame 0 at 6–10× with nearest-neighbour scaling and mark the garment polygon, trim colours and outline.
2. Set `parts` and `blit_order`, joints, anchors and motion. Empty or absent accent, front prop, weapon, body, support or exclusion polygons are skipped. Enable `shield_cleanup` only for a knight-style shield, and `legacy_upper_leg` only for the approved knight.
3. Generate and inspect all twelve frames, source comparison, lower-body crops and Journey-scale preview:

   ```bash
   python3 tools/hero_anim/generate.py --hero <class> --preview-dir /path/to/preview
   ```

4. Commit the profile and two colour strips after checking the previews and metrics. The integrator updates a single hero with `python3 tools/hero_anim/generate.py --hero <class> --update-manifest`, or all profiles with `python3 tools/hero_anim/generate.py --update-manifest --all`, then regenerates the pack and other outputs.

The source is a horizontal sheet; coordinates are in 256×256 source-frame pixels. `--source` overrides its path, `--output-dir` directs strips elsewhere for iteration, and `--block-size` is available for grid comparisons. The generator does not read or write TypeScript. `heroes.json` is the historical knight profile; active profiles live in individual files.

## Profile

- `canonical_source`, `source_frame`, `output_prefix`, `frame_size`, `baseline`, `facing`, `block_size` identify input, output and grid.
- `parts` contains polygons for `headgear_accent`, `front_prop`, `weapon`, `body`, `legs_clear`, `torso_support`, `head_support` and `pelvis_support`. `weapon_widen` optionally includes connected light blade texels and `front_prop_clear` removes source remnants. `cleanups` describes a source speck polygon.
- `blit_order` lists `headgear_accent`, `body`, `front_prop`, `weapon` once each; support and procedural legs are behind these. `shield_cleanup` opts in to shield-specific scrubbing, tip stripping and the tip sweep.
- `outline` and `leg.steel` (seven bright-to-dark RGB stops) and `leg.gold` (five trim stops) control outline, armour and cuff colours. The approved dimensions are thigh 17, shin 15, and boot 24 logical pixels wide by 10 rows at block size 2.
- `joints` locates IK joints in source coordinates. Keep `anchors` inside rigid sections of a layer so validation can compare the translated pixels in each frame.

### `leg_colour_sample`

- List the vertices of a polygon in source-frame pixels, inside the original trousers or lower robe.
- Include lit and shaded fabric. Keep the polygon away from accessories, skin, boot leather and contrasting trim.
- The generator samples opaque pixels from the predominant garment hue and orders seven stops by Rec. 709 luma.
- An explicit `leg.steel` takes precedence. Remove the inherited ramp when you want the source to supply the colours.
- A sample enables the hip blend and seam validation, including when a ramp is pinned. The first two visible contact rows copy the hem stop in their column.

### `parts.back_cloth`

- List the source polygon for the hanging cloak or robe tail and retain its full visible hem.
- Trace around boots, hands, weapons and front panels in the source.
- The cutout draws between the far and near legs. The torso and front accessories can cover both legs and cloth.
- The default cloth motion shifts one logical pixel and adds a one-pixel wave over its trailing columns.
- Check the cloak attachment at its extreme offsets and compare the hem against the source boot tops.

### `motion` part offsets and waves

- Set `<part>_dx` and `<part>_dy` to eight integer logical-pixel offsets for walk. Add the `idle_` prefix for four idle offsets.
- Part names are `body`, `support`, `weapon`, `front_prop`, `headgear_accent` and `back_cloth`.
- The body sets the base offset. Other parts add their motion to it. `body_y` and the older knight aliases are still accepted.
- Use `<part>_wave_dy` for the vertical shift and `<part>_wave_col` for the first affected source column. The default start is the horizontal midpoint of the cutout.
- An omitted offset gives weapons and front props a one-pixel counter-shift and accents a one-pixel wave. Explicit motion arrays take precedence.

### `leg_decorations`

- Add one object for each motif, with a `polygon` and an `offset` pair.
- Trace the source star, clasp or other detail tightly so its original colours and edges survive.
- `offset` is the stamp's top-left relative to the moving knee, in source pixels.
- The stamp is clipped to the leg silhouette. The far leg uses darker palette colours for the same stamp.
- Check the motif through the stride, especially where the cloak, weapon or near leg crosses it.

## Hero fixer checklist

- **Seam.** Validate all 12 frames. Each frame should report zero differing hip stops and a leg median at or below the hem median. The leg median uses visible garment-ramp pixels. The hem median samples the six rows through the seam edge above the leg, excluding the rig outline and near-black pixels when fabric is present.
- **Cloth.** Compare source frame 0 with each rendered lower body at 10× over x=20–200 and y=100–250. Look for an attached tail that reaches as far as the source, sways and passes behind the near leg.
- **Motion.** Review the walk and idle loops on the logical grid and in the Journey-scale preview. Verify the prop and accent movement without a broken grip, attachment or silhouette.
- **Decorations.** Verify that the source motifs move with both legs and read at Journey scale when visible. Confirm the far motif is darker.
- **Specks.** Inspect the head and the full silhouette at high zoom. Head supports are clipped to the silhouette. Cleanup removes detached 4-connected components below 12 logical pixels and fails on larger detached cutouts.

The generator also checks binary alpha, exact pixel blocks, at most 32 colours, one connected silhouette, the row 243 baseline, configured anchors and shield-tip cleanup when enabled. After editing the rig, regenerate the Knight into a temporary directory and compare both PNGs byte for byte with `cb36d06`.
