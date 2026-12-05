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
