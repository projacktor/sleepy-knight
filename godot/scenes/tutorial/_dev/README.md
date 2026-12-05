# Luma tutorial — dev harness

Everything in `_dev/` is developer tooling for `scenes/tutorial/LumaTutorial.tscn`.
It is **not** the project main scene (`scenes/main.tscn` and `run/main_scene`
are owned by another agent and must stay untouched).

## Run the scene

```sh
godot --headless --path godot res://scenes/tutorial/_dev/TutorialDev.tscn
```

`TutorialDev.tscn` opens the tutorial fullscreen, prints the step it starts on
and prints `LumaTutorial.finished(skipped=…)` when the player taps "Got it" or
"Skip" (a small banner also shows the final state).

## Smoke test

```sh
godot --headless --path godot --script res://scenes/tutorial/_dev/tutorial_smoke.gd
```

Walks the three steps through the same code path as the Next button
(`LumaTutorial.next_pressed`) and asserts that (a) the ambient fire and candle
keep advancing monotonically with the wall clock and are never reset or stopped
by step changes, (b) the background node's transform is identical before and
after every step, (c) the shown text changes on every step and equals the
strings.ts msgids, (d) `finished(skipped=false)` fires after the last step
("Got it") and `finished(skipped=true)` fires from Skip. Exits non-zero on
failure.

## Screenshots

An Android emulator is not used on this host (the SwiftShader fragment-uniform
limits make the emulator render Godot blank, and the emulator route was
dropped by coordinator decision). Instead the screenshots are captured from
inside Godot on a virtual X display with software GL — nothing opens on the
user's desktop.

Xvfb without root (unpack into a scratch dir; only packages not yet installed
need downloading — `libxfont2` and `xauth` are usually already there):

```sh
cd $HOME/.cache/opencode-scratch/tutorial/xvfb
apt-get download xvfb            # plus libxfont2 xauth if missing
for f in *.deb; do dpkg -x "$f" root; done
LD_LIBRARY_PATH=$PWD/root/usr/lib/x86_64-linux-gnu \
  root/usr/bin/Xvfb :98 -screen 0 1080x1920x24 -nolisten tcp &
```

Capture the three steps and the final states:

```sh
DISPLAY=:98 LIBGL_ALWAYS_SOFTWARE=1 godot --path godot \
  --script res://scenes/tutorial/_dev/capture_shots.gd
```

This opens the dev scene in a 1080x1920 window, steps through the tutorial
with the same code path as the buttons and saves
`get_root().get_texture().get_image()` to
`/home/projacktor/Projects/hack/advx26/refs/godot_tutorial/` (outside the
repository): `step1.png`, `step2.png`, `step3.png`, `final_got_it.png`,
`final_skipped.png`. Kill the Xvfb afterwards.

## Scene notes

- Layers (bottom to top): fixed `tavern_welcome` background (cover, never
  moves), `env_fire` / `env_candle` ambient flames (autoplay, never touched
  again), one `Luma` (blink + talk strips, pose swap via SpriteFrames only),
  nameplate, speech panel text, step dots, Next/Skip buttons on the two baked
  wood slots. Layout constants live in `LumaTutorial.gd` in 1080x1920 art
  pixels (mirroring `src/ui/lumaTavernLayout.ts`).
- The nameplate plaque of the background is text-free (the exporter inpaints
  the baked "LUMA, THE SLEEPY FAIRY"); the scene typesets
  `tr("Luma") + ", " + tr("Sleep Oracle")` there.
- msgids used: `tutorial_card1..3_title/body`, `tutorial_done` ("Got it"),
  `oracle_skip` ("SKIP"), `oracle_name` ("Luma"), `oracle_role`
  ("Sleep Oracle") and the new `Next`. No catalogs are created here — the
  ru/en/zh-Hans `.po` files are another worktree's job.
