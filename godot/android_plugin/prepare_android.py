"""Materialize the official Godot build template and Gradle wrapper, not build outputs."""

import hashlib
import os
from pathlib import Path
import shutil
import sys
import tempfile
import zipfile

PLUGIN = Path(__file__).resolve().parent
ANDROID = PLUGIN.parent / "android"
VERSION = "4.7.2.stable"
TEMPLATE_SHA256 = "a15416b528efb0a19a7d187e4d9f4e5336d0689144b111329fb4bd12c4447ad3"


def template_source():
    if "GODOT_ANDROID_SOURCE_ZIP" in os.environ:
        return Path(os.environ["GODOT_ANDROID_SOURCE_ZIP"])
    if sys.platform == "darwin":
        data = Path.home() / "Library/Application Support/Godot"
    elif os.name == "nt":
        data = Path(os.environ["APPDATA"]) / "Godot"
    else:
        data = Path(os.getenv("XDG_DATA_HOME", Path.home() / ".local/share")) / "godot"
    return data / "export_templates" / VERSION / "android_source.zip"


def install_template(build):
    source = template_source()
    if not source.is_file():
        sys.exit(f"Install Godot {VERSION} Android templates or set GODOT_ANDROID_SOURCE_ZIP.")
    digest = hashlib.sha256()
    with source.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != TEMPLATE_SHA256:
        sys.exit(f"Not the official {VERSION} android_source.zip: {source}")
    with tempfile.TemporaryDirectory(dir=ANDROID) as tmp:
        stage = Path(tmp) / "build"
        with zipfile.ZipFile(source) as z:
            z.extractall(stage)
        (stage / "gradlew").chmod(0o755)
        (stage / ".gdignore").touch()
        stage.rename(build)
    (ANDROID / ".build_version").write_text(VERSION + "\n")


def prepare():
    local = PLUGIN / "local.properties"
    sdk = Path.home() / "Android/Sdk"
    if not local.exists() and not os.getenv("ANDROID_HOME") and not os.getenv("ANDROID_SDK_ROOT") and sdk.is_dir():
        local.write_text(f"sdk.dir={sdk.as_posix()}\n")
    build = ANDROID / "build"
    if not build.exists():
        install_template(build)
    marker = ANDROID / ".build_version"
    if not marker.exists() or marker.read_text().strip() != VERSION:
        sys.exit(f"Refusing to change an unknown Android template in {build}")
    config = build / "config.gradle"
    original = config.read_text()
    adapted = original.replace("buildTools         : '36.1.0'", "buildTools         : '36.0.0'").replace(
        "ndkVersion         : '29.0.14206865'", "ndkVersion         : '27.1.12297006'"
    )
    if original != adapted:
        config.write_text(adapted)
    gradle = build / "build.gradle"
    hook = "apply from: '../plugin-dev.gradle'"
    script = gradle.read_text()
    if hook not in script:
        gradle.write_text(script + "\n" + hook + "\n")
    wrapper = Path("gradle/wrapper/gradle-wrapper.jar")
    if not (PLUGIN / wrapper).exists():
        shutil.copyfile(build / wrapper, PLUGIN / wrapper)


if __name__ == "__main__":
    prepare()
