"""
Adds DigiArht's Android settings to the android/ folder that `flutter create` generates.
Safe to run more than once.

    cd app
    flutter create --org pk.edu.uet --project-name digiarht --platforms android .
    python tools/patch_android.py

What it changes
  * AndroidManifest.xml: internet, camera, location and notification permissions; the Google Maps key
    placeholder; app name "DigiArht"; <queries> so call / WhatsApp / maps links open (Android 11+).
  * app/build.gradle(.kts): minSdk 26 (Android 8.0, NFR-04) and MAPS_API_KEY read from android/local.properties.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "android"
MANIFEST = ROOT / "app/src/main/AndroidManifest.xml"

PERMS = ["android.permission.INTERNET", "android.permission.CAMERA", "android.permission.ACCESS_FINE_LOCATION",
         "android.permission.ACCESS_COARSE_LOCATION", "android.permission.POST_NOTIFICATIONS"]
INTENTS = """        <intent><action android:name="android.intent.action.DIAL" /><data android:scheme="tel" /></intent>
        <intent><action android:name="android.intent.action.VIEW" /><data android:scheme="https" /></intent>
        <intent><action android:name="android.intent.action.VIEW" /><data android:scheme="geo" /></intent>
        <intent><action android:name="android.intent.action.SENDTO" /><data android:scheme="mailto" /></intent>
"""
MAPS_META = '        <meta-data android:name="com.google.android.geo.API_KEY" android:value="${MAPS_API_KEY}" />\n'


def patch_manifest(s: str) -> str:
    for p in PERMS:
        if p not in s:
            s = re.sub(r"(<manifest[^>]*>\n?)", rf'\1    <uses-permission android:name="{p}" />\n', s, count=1)
    # v3: the map is OpenStreetMap, no Google Maps key in the manifest any more
    s = re.sub(r'android:label="[^"]*"', 'android:label="DigiArht"', s, count=1)
    if "android.intent.action.DIAL" not in s:
        if "<queries>" in s:
            s = re.sub(r"<queries>\n?", lambda m: "<queries>\n" + INTENTS, s, count=1)
        else:
            s = s.replace("</manifest>", "    <queries>\n" + INTENTS + "    </queries>\n</manifest>")
    return s


def after_plugins_block(s: str, code: str) -> str:
    """Gradle allows nothing before plugins { }, so the extra code goes right after that block."""
    m = re.search(r"^plugins\s*\{", s, re.M)
    if not m:
        return code + s
    depth, i = 0, m.end() - 1
    while i < len(s):
        depth += {"{": 1, "}": -1}.get(s[i], 0)
        if depth == 0:
            return s[: i + 1] + "\n\n" + code.rstrip() + "\n" + s[i + 1:]
        i += 1
    sys.exit("unbalanced plugins block")


def patch_kts(s: str) -> str:
    # In a .kts build script "java" means the project's java extension, so java.util.Properties does not resolve:
    # import the class at the top of the file instead (also repairs files patched by an older version of this script).
    if "java.util.Properties()" in s:
        s = s.replace("java.util.Properties()", "Properties()")
    if "MAPS_API_KEY" in s:
        return _kts_import(s)
    s = after_plugins_block(s, "val digiarhtLocal = Properties().apply {\n"
                            "    val f = rootProject.file(\"local.properties\")\n"
                            "    if (f.exists()) f.inputStream().use { load(it) }\n}\n")
    s, n = re.subn(r"minSdk\s*=\s*[^\n]+", 'minSdk = 26\n        manifestPlaceholders["MAPS_API_KEY"] = '
                   'digiarhtLocal.getProperty("MAPS_API_KEY", "")', s, count=1)
    if n == 0:
        sys.exit("could not find minSdk in build.gradle.kts")
    return _kts_import(s)


def _kts_import(s: str) -> str:
    if "import java.util.Properties" not in s:
        s = "import java.util.Properties\n\n" + s
    return s


def patch_groovy(s: str) -> str:
    if "MAPS_API_KEY" in s:
        return s
    s = after_plugins_block(s, "def digiarhtLocal = new Properties()\n"
                            "def digiarhtLocalFile = rootProject.file('local.properties')\n"
                            "if (digiarhtLocalFile.exists()) { digiarhtLocalFile.withInputStream { digiarhtLocal.load(it) } }\n")
    s, n = re.subn(r"minSdk(?:Version)?\s*=?\s*[^\n]+", "minSdkVersion 26\n        manifestPlaceholders += "
                   "[MAPS_API_KEY: digiarhtLocal.getProperty('MAPS_API_KEY', '')]", s, count=1)
    if n == 0:
        sys.exit("could not find minSdkVersion in build.gradle")
    return s


def main():
    if not MANIFEST.exists():
        sys.exit("android/ not found. Run first:  flutter create --org pk.edu.uet --project-name digiarht --platforms android .")
    MANIFEST.write_text(patch_manifest(MANIFEST.read_text()))
    kts, groovy = ROOT / "app/build.gradle.kts", ROOT / "app/build.gradle"
    if kts.exists():
        kts.write_text(patch_kts(kts.read_text()))
    elif groovy.exists():
        groovy.write_text(patch_groovy(groovy.read_text()))
    else:
        sys.exit("app/build.gradle(.kts) not found")
    lp = ROOT / "local.properties"
    text = lp.read_text() if lp.exists() else ""
    if "MAPS_API_KEY" not in text:
        lp.write_text(text + ("" if text.endswith("\n") or not text else "\n") + "MAPS_API_KEY=PASTE_YOUR_ANDROID_MAPS_KEY\n")
    print("Android project patched. Put your Maps key in android/local.properties (MAPS_API_KEY=...).")


if __name__ == "__main__":
    main()
