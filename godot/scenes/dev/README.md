# SceneRouter developer tools

Two flat-colour screens (`router_test_a.tscn`, `router_test_b.tscn`) stand in for
real screens. Both implement `setup(params)`, so the smoke test can prove the
router hands params over before the target enters the tree.

## Headless smoke test

```sh
~/.local/bin/godot --headless --path godot --import   # once per worktree
~/.local/bin/godot --headless --path godot --script res://scenes/dev/router_smoke.gd
```

Asserts: `go_to` preloads and swaps; a second `go_to` during the transition is
ignored; params reach the target before `add_child`; `back()` returns to the
previous screen; a missing route logs one error and stays put; and every frame
sampled during both transitions has exactly one current scene. Prints
`router_smoke: PASS` and exits 0 on success, exits 1 on any failure.

## Frame-by-frame capture (no empty frame proof)

`router_capture.gd` records one PNG per rendered frame from one idle frame
before the tap through six frames after the reveal, then measures the share of
non-background pixels per frame. The background is sampled from an empty
viewport first, so a frame rendered with no scene would score 0.0 and fail the
run. It writes `frame_NNN.png`, `empty_reference.png`, `strip.png` (all frames
side by side), `shares.txt` and `report.json`.

The capture needs a real renderer, so use a virtual X display. Nothing is opened
on the user's desktop and no sudo is needed: only the missing xvfb package is
downloaded and unpacked into the scratch cache.

```sh
mkdir -p "$HOME/.cache/opencode-scratch/scene-router/xvfb"
cd "$HOME/.cache/opencode-scratch/scene-router/xvfb"
for package in xvfb libxfont2 xauth; do
  dpkg -s "$package" >/dev/null 2>&1 || apt-get download "$package"
done
mkdir -p root
for package in ./*.deb; do
  [ -f "$package" ] && dpkg -x "$package" root
done

LD_LIBRARY_PATH="$PWD/root/usr/lib/x86_64-linux-gnu" \
  root/usr/bin/Xvfb :97 -screen 0 1080x1920x24 -nolisten tcp &
xvfb_pid=$!

cd /path/to/advx2026-project
~/.local/bin/godot --headless --path godot --import
DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
  --resolution 1080x1920 --fixed-fps 60 --script res://scenes/dev/router_capture.gd \
  -- /home/projacktor/Projects/hack/advx26/refs/godot_router

kill "$xvfb_pid"
```

`--fixed-fps 60` makes the capture deterministic and dense: the ~370 ms
transition yields roughly 22 rendered frames between idle frames. Expected
output: a `frame=.. share=..` line per frame and
`router_capture: PASS (no empty frame)`. Every share should stay near 1.0; the
run exits 1 if any frame falls below 0.5, which is what an unpainted frame would
look like. Lower the X display number if `:97` is taken (or the X lock file is
stale), and always kill the Xvfb process afterwards.

Software rendering proves frame ordering and the absence of a blank frame; it
does not measure phone GPU performance.
