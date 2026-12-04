"""Build the permission-free Android intent sink with installed SDK tools.

Development verification only; not bundled with JNext or its release APK.
"""
from pathlib import Path
import os
import subprocess
import zipfile

root = Path(__file__).resolve().parent.parent
sdk = Path(os.environ.get("ANDROID_SDK_ROOT", Path.home() / "Library/Android/sdk"))
java = Path("/Applications/Android Studio.app/Contents/jbr/Contents/Home")
build_tools = sdk / "build-tools/36.0.0"
android = sdk / "platforms/android-36/android.jar"
source = root / "tool/android_magnet_probe"
output = root / "build/magnet-probe"
for folder in (output, output / "classes", output / "dex"):
    folder.mkdir(parents=True, exist_ok=True)


def run(*args):
    subprocess.run([str(arg) for arg in args], check=True,
                   env={**os.environ, "JAVA_HOME": str(java)})


run(java / "bin/javac", "--release", "8", "-classpath", android,
    "-d", output / "classes", source / "ProbeActivity.java")
run(build_tools / "d8", "--min-api", "24", "--lib", android,
    "--output", output / "dex", output / "classes/io/github/jnext/magnetprobe/ProbeActivity.class")
run(build_tools / "aapt2", "link", "-I", android, "--manifest", source / "AndroidManifest.xml",
    "-o", output / "base.apk")
with zipfile.ZipFile(output / "base.apk", "a") as apk:
    apk.write(output / "dex/classes.dex", "classes.dex")
run(build_tools / "zipalign", "-f", "4", output / "base.apk", output / "probe.apk")
run(build_tools / "apksigner", "sign", "--ks", Path.home() / ".android/debug.keystore",
    "--ks-key-alias", "androiddebugkey", "--ks-pass", "pass:android", output / "probe.apk")
print(output / "probe.apk")
