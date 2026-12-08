"""Android launcher artwork: full-bleed adaptive background, safe-zone glyph.
No Windows icon changes, edge stroke, glow, or pre-masked adaptive layer.
"""
from pathlib import Path
import struct
import zlib
import math
from make_icon import chunk, rounded, gradient

NS = 'http://schemas.android.com/apk/res/android'

def pixel(x, y, circular=False):
    if circular and math.hypot(x-32,y-32)>31.5:
        return (0,0,0,0)
    if not circular and not rounded(x,y,0,0,64,64,13):
        return (0,0,0,0)
    color=gradient((x+y)/128,[(0,(32,63,101)),(0.48,(17,35,58)),(1,(14,26,45))])
    for top in (15,28,41):
        if rounded(x,y,9,top,55,top+10,3):
            color=(235,245,252)
        if rounded(x,y,10.6,top+1.6,53.4,top+8.4,1.5):
            color=(17,36,55)
        if math.hypot(x-16, y-top-5)<=1.65:
            color=(60,228,173)
        if rounded(x,y,23,top+3.9,48,top+6.1,1.1):
            color=(86,187,255)
    return (*color,255)

def png(size,circular=False):
    raw=bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            samples=[pixel((x+dx)*64/size,(y+dy)*64/size,circular) for dx in (.125,.375,.625,.875) for dy in (.125,.375,.625,.875)]
            alpha=sum(p[3] for p in samples)
            rgb=[round(sum(p[i]*p[3] for p in samples)/alpha) if alpha else 0 for i in range(3)]
            raw.extend((*rgb,round(alpha/16)))
    return b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",size,size,8,6,0,0,0))+chunk(b"IDAT",zlib.compress(raw,9))+chunk(b"IEND",b"")

def write_icons(res:Path):
    def xml(relative,content):
        path=res/relative
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_text(content,encoding="utf-8")
    xml("drawable/serverbox_icon_background.xml",f'<shape xmlns:android="{NS}" android:shape="rectangle"><gradient android:angle="315" android:startColor="#203F65" android:centerColor="#11233A" android:endColor="#0E1A2D"/></shape>')
    paths=[]
    for top in (34,48,62):
        bottom=top+10
        cy=top+5
        paths.append(f'<path android:fillColor="#112437" android:strokeColor="#EBF5FC" android:strokeWidth="1.8" android:strokeLineJoin="round" android:pathData="M31,{top} H77 Q80,{top} 80,{top+3} V{bottom-3} Q80,{bottom} 77,{bottom} H31 Q28,{bottom} 28,{bottom-3} V{top+3} Q28,{top} 31,{top} Z"/>')
        paths.append(f'<path android:fillColor="#3CE4AD" android:pathData="M37,{cy} m-1.8,0 a1.8,1.8 0,1 0,3.6 0 a1.8,1.8 0,1 0,-3.6 0"/>')
        paths.append(f'<path android:strokeColor="#56BBFF" android:strokeWidth="2.4" android:strokeLineCap="round" android:pathData="M45,{cy} H72"/>')
    xml("drawable/serverbox_icon_foreground.xml",f'<vector xmlns:android="{NS}" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">{"".join(paths)}</vector>')
    adaptive=f'<adaptive-icon xmlns:android="{NS}"><background android:drawable="@drawable/serverbox_icon_background"/><foreground android:drawable="@drawable/serverbox_icon_foreground"/></adaptive-icon>'
    for name in ("ic_launcher","ic_launcher_round"):
        xml(f"mipmap-anydpi-v26/{name}.xml",adaptive)
    for density,size in (("mdpi",48),("hdpi",72),("xhdpi",96),("xxhdpi",144),("xxxhdpi",192)):
        folder=res/("mipmap-"+density)
        folder.mkdir(parents=True,exist_ok=True)
        (folder/"ic_launcher.png").write_bytes(png(size))
        (folder/"ic_launcher_round.png").write_bytes(png(size,True))
