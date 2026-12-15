# RAW10 (16-bit LE container) BGGR -> half-res RGB PNG + stats. usage: raw W H frame out.png [pattern]
import sys, numpy as np
from PIL import Image
raw, W, H, fi, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
pat = sys.argv[6] if len(sys.argv) > 6 else "BGGR"
a = np.fromfile(raw, dtype="<u2", count=W*H, offset=fi*W*H*2).reshape(H, W)
print(f"frame {fi}: min={a.min()} max={a.max()} mean={a.mean():.1f} std={a.std():.1f} zeros={np.mean(a==0)*100:.1f}% >1023={np.sum(a>1023)}")
if pat == "Y":
    img = np.clip(a / max(np.percentile(a, 99.5), 1) * 255, 0, 255).astype(np.uint8); Image.fromarray(img).save(out); sys.exit()
q = {"BGGR": (a[1::2,1::2], (a[0::2,1::2]+a[1::2,0::2])/2, a[0::2,0::2])}[pat]
rgb = np.dstack(q).astype(np.float64)
rgb -= 64  # OV black level
rgb = np.clip(rgb, 0, None)
g = rgb.reshape(-1, 3).mean(0); rgb *= g[1] / np.maximum(g, 1e-6)  # gray-world WB
rgb /= max(np.percentile(rgb, 99), 1)
img = (np.clip(rgb, 0, 1) ** (1/2.2) * 255).astype(np.uint8)
Image.fromarray(img).resize((img.shape[1]//2, img.shape[0]//2)).save(out)
