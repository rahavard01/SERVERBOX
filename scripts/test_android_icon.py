"""Verify Android launcher resources generated for the actual APK."""
from pathlib import Path
import struct
import xml.etree.ElementTree as ET
from make_android_icon import NS

root=Path(__file__).resolve().parents[1]/"android/app/src/main"
res=root/"res"
def attr(name):
    return "{"+NS+"}"+name

app=ET.parse(root/"AndroidManifest.xml").getroot().find("application")
assert app.get(attr("icon"))=="@mipmap/ic_launcher"
assert app.get(attr("roundIcon"))=="@mipmap/ic_launcher_round"
assert app.get(attr("label"))=="SERVERBOX"
for name in ("ic_launcher","ic_launcher_round"):
    adaptive=ET.parse(res/"mipmap-anydpi-v26"/(name+".xml")).getroot()
    assert adaptive.tag=="adaptive-icon"
    assert adaptive.find("background").get(attr("drawable"))=="@drawable/serverbox_icon_background"
    assert adaptive.find("foreground").get(attr("drawable"))=="@drawable/serverbox_icon_foreground"
    for density,size in (("mdpi",48),("hdpi",72),("xhdpi",96),("xxhdpi",144),("xxxhdpi",192)):
        data=(res/("mipmap-"+density)/(name+".png")).read_bytes()
        assert data[:8]==b"\x89PNG\r\n\x1a\n"
        assert struct.unpack(">II",data[16:24])==(size,size)
bg=ET.parse(res/"drawable/serverbox_icon_background.xml").getroot()
assert bg.tag=="shape" and bg.find("stroke") is None and bg.find("corners") is None
for name in ("startColor","centerColor","endColor"):
    assert len(bg.find("gradient").get(attr(name)))==7
fg=ET.parse(res/"drawable/serverbox_icon_foreground.xml").getroot()
assert len(fg.findall("path"))==9
assert fg.get(attr("viewportWidth"))==fg.get(attr("viewportHeight"))=="108"
print("Android adaptive and legacy launcher resources verified.")
