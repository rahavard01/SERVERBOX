"""Create SERVERBOX's rounded Windows icon, in the MONEYBOX desktop style.
Transparent corners, a dark teal/navy gradient frame and an original server glyph.
Standard library only; output contains seven DPI sizes.
"""
import math
import pathlib
import struct
import zlib

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

def rounded(x, y, x0, y0, x1, y1, r):
    if not (x0 <= x <= x1 and y0 <= y <= y1):
        return False
    cx = min(max(x, x0+r), x1-r)
    cy = min(max(y, y0+r), y1-r)
    return (x-cx)**2+(y-cy)**2 <= r*r

def gradient(t, stops):
    t = min(1, max(0, t))
    for (a, c), (b, d) in zip(stops, stops[1:]):
        if t <= b:
            w = (t-a)/(b-a)
            return tuple(round(u+(v-u)*w) for u,v in zip(c,d))
    return stops[-1][1]

def mix(a, b, amount):
    return tuple(round(u+(v-u)*amount) for u,v in zip(a,b))

def pixel(x, y):
    if not rounded(x,y,1.4,1.4,62.6,62.6,14):
        return (0,0,0,0)
    t = (x+y)/128
    c = gradient(t, [(0,(124,233,231)),(.38,(53,149,205)),(.68,(37,59,104)),(1,(33,218,189))])
    if rounded(x,y,2.4,2.4,61.6,61.6,13):
        c = gradient(t, [(0,(35,67,87)),(.43,(16,28,51)),(1,(16,58,58))])
        glow = max(0,1-math.hypot(x-15,y-4)/54)*.35
        c = mix(c,(57,155,164),glow)
    if rounded(x,y,3.3,3.3,60.7,60.7,12.1) and not rounded(x,y,3.7,3.7,60.3,60.3,11.7):
        c = mix(c,(164,235,243),.16)
    # Three server units: clean white frame, dark interior, teal status lights.
    for top in (14,28,42):
        if rounded(x,y,11.5,top,52.5,top+10,3.2):
            c = gradient((y-top)/10,[(0,(255,255,255)),(1,(213,231,236))])
        if rounded(x,y,13.4,top+1.9,50.6,top+8.1,1.6):
            c = (17,36,55)
        if math.hypot(x-17.5,y-(top+5)) <= 1.65:
            c = (19,234,203)
        if rounded(x,y,25,top+3.9,46.6,top+6.1,1.1):
            c = gradient((x-25)/21.6,[(0,(34,222,210)),(1,(74,158,222))])
    return (*c,255)

def png(size):
    raw=bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            samples=[pixel((x+dx)*64/size,(y+dy)*64/size) for dx in (.25,.75) for dy in (.25,.75)]
            alpha=sum(p[3] for p in samples)
            rgb=[round(sum(p[i]*p[3] for p in samples)/alpha) if alpha else 0 for i in range(3)]
            raw.extend((*rgb,round(alpha/4)))
    return b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",size,size,8,6,0,0,0))+chunk(b"IDAT",zlib.compress(raw,9))+chunk(b"IEND",b"")

def main():
    sizes=(16,24,32,48,64,128,256)
    images=[png(s) for s in sizes]
    offset=6+16*len(images)
    out=bytearray(struct.pack("<HHH",0,1,len(images)))
    for s,data in zip(sizes,images):
        out.extend(struct.pack("<BBBBHHII",s%256,s%256,0,0,1,32,len(data),offset))
        offset+=len(data)
    for data in images:
        out.extend(data)
    path=pathlib.Path("windows/runner/resources/app_icon.ico")
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_bytes(out)

if __name__=="__main__":
    main()
