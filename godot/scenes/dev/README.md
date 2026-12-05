# Godot Journey emulator proof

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

## Host-side visual proof without Android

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
