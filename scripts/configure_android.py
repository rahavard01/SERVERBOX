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

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity: FlutterActivity() {
    private var pendingSave: MethodChannel.Result? = null
    private var pendingFile: File? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ServerboxApkUpdate(this).attach(MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.serverbox.serverbox/update"))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.serverbox.serverbox/files").setMethodCallHandler { call, result ->
            if (call.method != "save") { result.notImplemented(); return@setMethodCallHandler }
            if (pendingSave != null) { result.error("busy", "A save is already in progress", null); return@setMethodCallHandler }
            try {
                val file = File(call.argument<String>("path") ?: "").canonicalFile
                if (!file.isFile || !file.path.startsWith(cacheDir.canonicalPath + File.separator)) throw SecurityException("Invalid cache file")
                val name = call.argument<String>("name") ?: "download"
                pendingFile = file
                pendingSave = result
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, name)
                }
                startActivityForResult(intent, 7311)
            } catch (e: Exception) {
                pendingSave = null
                pendingFile = null
                result.error("save", "Could not open document picker", null)
            }
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7311) return
        val result = pendingSave ?: return
        val file = pendingFile
        pendingSave = null
        pendingFile = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || file == null) { result.success(false); return }
        Thread {
            try {
                contentResolver.openOutputStream(uri, "wt").use { out ->
                    requireNotNull(out)
                    file.inputStream().use { input -> input.copyTo(out) }
                }
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("save", "Could not save document", null) }
            }
        }.start()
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
if not any(p.get(a("authorities")) in ("com.serverbox.serverbox.apkupdate", "${applicationId}.apkupdate") for p in application.findall("provider")):
    provider = ET.SubElement(application, "provider", {
        a("name"): "androidx.core.content.FileProvider",
        a("authorities"): "${applicationId}.apkupdate",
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
if 'applicationIdSuffix = ".test"' not in s:
    s += '\nandroid { buildTypes { getByName("debug") { applicationIdSuffix = ".test" } } }\n'
gradle.write_text(s, encoding="utf-8")
debug_manifest = app / "src/debug/AndroidManifest.xml"
debug_tree = ET.parse(debug_manifest)
debug_root = debug_tree.getroot()
debug_app = debug_root.find("application")
if debug_app is None:
    debug_app = ET.SubElement(debug_root, "application")
debug_app.set(a("label"), "SERVERBOX Test")
tools_ns = "http://schemas.android.com/tools"
ET.register_namespace("tools", tools_ns)
debug_app.set("{" + tools_ns + "}replace", "android:label")
debug_tree.write(debug_manifest, encoding="utf-8", xml_declaration=True)

# Use the existing SERVERBOX artwork at each Android density.
from make_icon import png
for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
    icon = main / "res" / ("mipmap-" + density) / "ic_launcher.png"
    icon.parent.mkdir(parents=True, exist_ok=True)
    icon.write_bytes(png(size))
