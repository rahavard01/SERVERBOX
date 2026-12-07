"""Configure generated Flutter Android host with stable identity and updater."""
from pathlib import Path
import shutil
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
app = root / "android/app"
main = app / "src/main"
package = main / "kotlin/com/serverbox/serverbox"
package.mkdir(parents=True, exist_ok=True)
(package / "MainActivity.kt").write_text("""package com.serverbox.serverbox

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ServerboxApkUpdate(this).attach(MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.serverbox.serverbox/update"))
    }
}
""", encoding="utf-8")
java = main / "java/com/serverbox/serverbox"
java.mkdir(parents=True, exist_ok=True)
shutil.copyfile(root / "native/android/ServerboxApkUpdate.java", java / "ServerboxApkUpdate.java")

ns = "http://schemas.android.com/apk/res/android"
ET.register_namespace("android", ns)
def a(name): return "{" + ns + "}" + name
path = main / "AndroidManifest.xml"
tree = ET.parse(path)
manifest = tree.getroot()
for perm in ("android.permission.INTERNET", "android.permission.REQUEST_INSTALL_PACKAGES"):
    if not any(p.get(a("name")) == perm for p in manifest.findall("uses-permission")):
        ET.SubElement(manifest, "uses-permission", {a("name"): perm})
application = manifest.find("application")
application.set(a("label"), "SERVERBOX")
application.set(a("allowBackup"), "false")
application.set(a("usesCleartextTraffic"), "false")
if not any(p.get(a("authorities")) == "com.serverbox.serverbox.apkupdate" for p in application.findall("provider")):
    provider = ET.SubElement(application, "provider", {
        a("name"): "androidx.core.content.FileProvider",
        a("authorities"): "com.serverbox.serverbox.apkupdate",
        a("exported"): "false",
        a("grantUriPermissions"): "true",
    })
    ET.SubElement(provider, "meta-data", {a("name"): "android.support.FILE_PROVIDER_PATHS", a("resource"): "@xml/serverbox_update_paths"})
tree.write(path, encoding="utf-8", xml_declaration=True)
xml = main / "res/xml"
xml.mkdir(parents=True, exist_ok=True)
(xml / "serverbox_update_paths.xml").write_text('<paths xmlns:android="http://schemas.android.com/apk/res/android"><cache-path name="apkupdate" path="serverbox-apk/" /></paths>', encoding="utf-8")
# Use a distinct signing key for SERVERBOX releases. The build workflow signs
# and verifies the APK after Flutter produces it; debug builds remain debug.
gradle = app / "build.gradle.kts"
s = gradle.read_text(encoding="utf-8")
if "implementation(\"androidx.core:core:1.15.0\")" not in s:
    s += '\n dependencies { implementation("androidx.core:core:1.15.0") }\n'
gradle.write_text(s, encoding="utf-8")
