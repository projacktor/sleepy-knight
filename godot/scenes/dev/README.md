# Godot developer tools

Two proof harnesses live here: the SceneRouter smoke/capture tools and the
Journey stage visual proof.

## SceneRouter developer tools

Two flat-colour screens (`router_test_a.tscn`, `router_test_b.tscn`) stand in for
real screens. Both implement `setup(params)`, so the smoke test can prove the
router hands params over before the target enters the tree.

### Headless smoke test

```sh
~/.local/bin/godot --headless --path godot --import   # once per worktree
~/.local/bin/godot --headless --path godot --script res://scenes/dev/router_smoke.gd
```

Asserts: `go_to` preloads and swaps; a second `go_to` during the transition is
ignored; params reach the target before `add_child`; `back()` returns to the
previous screen; `dismiss_to()` clears history unless the router is busy or
its destination is missing; a missing route logs an error and stays put; and
every sampled frame has exactly one current scene. Prints
`router_smoke: PASS` and exits 0 on success, exits 1 on any failure.

### Frame-by-frame capture (no empty frame proof)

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

## Godot Journey emulator proof

This Android-only proof uses the emulator named `advx_journey`. The RN reference emulator
`advx_rn_ref` is a separate device and must not be touched.

```sh
export ANDROID_HOME="$HOME/Android/Sdk"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

avdmanager create avd -n advx_journey -k "system-images;android-36;default;x86_64" -d pixel_7

"$ANDROID_HOME/emulator/emulator" -avd advx_journey -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -no-snapshot

adb devices
adb -s <serial> emu avd name
adb -s <serial> shell getprop sys.boot_completed

~/.local/bin/godot --headless --path godot --import
~/.local/bin/godot --headless --path godot --export-debug "Android Emulator" \
  build/android/the-sleepy-knight-emulator.apk

adb -s <serial> install -r build/android/the-sleepy-knight-emulator.apk
# The exported manifest currently resolves to the generated launcher activity.
adb -s <serial> shell am start -n com.eightbitsleep.app.godotemu/com.godot.game.GodotAppLauncher
sleep 3
adb -s <serial> exec-out screencap -p > /home/projacktor/Projects/hack/advx26/refs/godot_journey/knight-hp5.png

adb -s <serial> emu kill
```

### Host-side visual proof without Android

Use the downloaded Xvfb package in the shared scratch cache to render at a 1080×1920
virtual display. This needs no sudo and does not open a window on the desktop.

```sh
mkdir -p "$HOME/.cache/opencode-scratch/journey/xvfb"
cd "$HOME/.cache/opencode-scratch/journey/xvfb"
for package in xvfb libxfont2 xauth; do
  dpkg -s "$package" >/dev/null 2>&1 || apt-get download "$package"
done
mkdir -p root
for package in ./*.deb; do
  [ -f "$package" ] && dpkg -x "$package" root
done

LD_LIBRARY_PATH="$PWD/root/usr/lib/x86_64-linux-gnu" \
  root/usr/bin/Xvfb :99 -screen 0 1080x1920x24 -nolisten tcp &
xvfb_pid=$!

cd /path/to/advx2026-project
~/.local/bin/godot --headless --path godot --import
DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
  --resolution 1080x1920 --script res://scenes/dev/journey_screenshot.gd \
  -- knight 5 /absolute/path/to/refs/godot_journey/knight-hp5.png

kill "$xvfb_pid"
```

The script accepts a hero type, HP, and absolute PNG path after `--`. Repeat its Godot
command for other hero/HP combinations. This checks layout and software rendering only;
status/navigation bar insets under Android target SDK 36, device GPU compatibility, and
on-device performance still require a real Android device.
