"""Generate an original SERVERBOX icon using only the Python standard library."""
import math
import pathlib
import struct
import zlib

def png_chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

def rounded(x, y, x0, y0, x1, y1, r):
    cx = min(max(x, x0+r), x1-r)
    cy = min(max(y, y0+r), y1-r)
    return (x-cx)**2+(y-cy)**2 <= r*r

def pixel(x, y):
    if not rounded(x,y,1,1,63,63,13): return (0,0,0,0)
    c = (int(17+y*.12),int(29+y*.15),int(48+y*.3),255)
    for top in (11,35):
        if rounded(x,y,9,top,55,top+18,5):
            c=(48,74,105,255)
        if rounded(x,y,10.5,top+1.5,53.5,top+16.5,4):
            c=(25,44,65,255)
        if math.hypot(x-17,y-(top+9)) <= 2.6:
            c=(60,228,173,255)
        if 27<=x<=47 and abs(y-(top+9))<=1.2:
            c=(86,187,255,255)
    return c

def png(size):
    raw=bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            samples=[pixel((x+dx)*64/size,(y+dy)*64/size) for dx in (.25,.75) for dy in (.25,.75)]
            raw.extend(round(sum(p[i] for p in samples)/4) for i in range(4))
    return b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",struct.pack(">IIBBBBB",size,size,8,6,0,0,0))+png_chunk(b"IDAT",zlib.compress(raw,9))+png_chunk(b"IEND",b"")

sizes=(16,24,32,48,64,128,256)
images=[png(s) for s in sizes]
offset=6+16*len(images)
out=bytearray(struct.pack("<HHH",0,1,len(images)))
for s,data in zip(sizes,images):
    out.extend(struct.pack("<BBBBHHII",s%256,s%256,0,0,1,32,len(data),offset))
    offset+=len(data)
for data in images: out.extend(data)
path=pathlib.Path("windows/runner/resources/app_icon.ico")
path.parent.mkdir(parents=True,exist_ok=True)
path.write_bytes(out)
