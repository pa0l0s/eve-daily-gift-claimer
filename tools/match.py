"""Fast template-match: locate a template in a screenshot, print a machine result.
    python match.py <haystack.png> <template.png> [x0 y0 x1 y1]
           [--tol N] [--thresh F] [--scale S] [--all] [--tplscales "a,b,c"]
Prints a human line plus one or more:  RESULT found=<0|1> score=<0..1> cx=<X> cy=<Y>
(cx,cy) = CENTER of a match in FULL-res (haystack) coords. 'found' = score >= thresh.

Default: reports the single BEST match (one RESULT line).
--all:   reports EVERY match >= thresh (non-max suppressed), sorted top-to-bottom,
         plus a final line:  MATCHES n=<count>
--tplscales "a,b,c":
         Resize the TEMPLATE by each factor before matching and keep the best across
         factors (default "1.0"). Lets one template match a UI rendered at a different
         size (DPI scaling / resolution) - pass factors centred on measured_size/ref_size.

Downsamples the haystack by --scale (default 2) for speed, scoring the share of template
pixels whose per-channel abs diff <= tol at the reduced scale. Row-vectorised.
"""
import sys
import numpy as np
from numpy.lib.stride_tricks import sliding_window_view
from PIL import Image

args = list(sys.argv[1:])
tol, thresh, scale = 12, 0.80, 2
find_all = False
tplscales = [1.0]
if "--all" in args:
    find_all = True
    args.remove("--all")
if "--tplscales" in args:
    i = args.index("--tplscales")
    tplscales = [float(x) for x in args[i + 1].split(",") if x.strip()]
    del args[i:i + 2]
for k in ("--tol", "--thresh", "--scale"):
    if k in args:
        i = args.index(k); v = args[i + 1]
        if k == "--tol": tol = int(v)
        elif k == "--thresh": thresh = float(v)
        else: scale = int(v)
        del args[i:i + 2]

hp = Image.open(args[0]).convert("RGB")
tp0 = Image.open(args[1]).convert("RGB")
FW, FH = hp.size
if len(args) >= 6:
    rx0, ry0, rx1, ry1 = map(int, args[2:6])
else:
    rx0, ry0, rx1, ry1 = 0, 0, FW, FH

S = max(1, scale)
hay = np.asarray(hp.resize((FW // S, FH // S), Image.BILINEAR), dtype=np.int16)
H, W = hay.shape[:2]
# base (unscaled) template size in FULL-res, for non-max-suppression spacing
base_fw, base_fh = tp0.size


def center_full(bx, by, tw, th):
    return int((bx + tw / 2.0) * S), int((by + th / 2.0) * S)


def search(tpl):
    """Return (best_share, bx, by, tw, th) and, when find_all, a list of
    (share, cx_full, cy_full) for every anchor >= thresh. Coords in reduced space."""
    th, tw = tpl.shape[:2]
    x0, y0 = max(0, rx0 // S), max(0, ry0 // S)
    x1, y1 = min(W, rx1 // S), min(H, ry1 // S)
    best = (-1.0, x0, y0, tw, th)
    cands = []
    xmax = min(x1, W)
    if xmax - x0 < tw:
        return best, cands
    for y in range(y0, min(y1, H - th) + 1):
        band = hay[y:y + th, x0:xmax]
        if band.shape[1] < tw:
            break
        sw = sliding_window_view(band, (th, tw, 3))[0, :, 0]
        d = np.abs(sw - tpl).max(axis=3)
        shares = (d <= tol).mean(axis=(1, 2))
        i = int(shares.argmax())
        if shares[i] > best[0]:
            best = (float(shares[i]), x0 + i, y, tw, th)
        if find_all:
            for j in np.where(shares >= thresh)[0]:
                cx, cy = center_full(x0 + int(j), y, tw, th)
                cands.append((float(shares[j]), cx, cy))
    return best, cands


glob_best = (-1.0, 0, 0, base_fw // S or 1, base_fh // S or 1)
all_cands = []
for f in tplscales:
    tw0 = max(1, int(round(tp0.width * f)))
    th0 = max(1, int(round(tp0.height * f)))
    tpf = tp0.resize((tw0, th0), Image.BILINEAR)
    tpl = np.asarray(tpf.resize((max(1, tw0 // S), max(1, th0 // S)), Image.BILINEAR), dtype=np.int16)
    best, cands = search(tpl)
    if best[0] > glob_best[0]:
        glob_best = best
    all_cands.extend(cands)

if not find_all:
    bshare, bx, by, tw, th = glob_best
    cx, cy = center_full(bx, by, tw, th)
    found = 1 if bshare >= thresh else 0
    print("best share(tol=%d,scale=%d)=%.1f%% center(%d,%d)" % (tol, S, bshare * 100, cx, cy))
    print("RESULT found=%d score=%.3f cx=%d cy=%d" % (found, bshare, cx, cy))
    sys.exit(0)

# --all: non-max suppress across every scale, in FULL-res coords.
all_cands.sort(key=lambda t: -t[0])
rx_sup = max(2, int(base_fw * 0.6))
ry_sup = max(2, int(base_fh * 0.6))
kept = []
for s, cx, cy in all_cands:
    if all(abs(cy - ky) > ry_sup or abs(cx - kx) > rx_sup for _, kx, ky in kept):
        kept.append((s, cx, cy))
kept.sort(key=lambda t: t[2])
print("all matches(tol=%d,scale=%d,thresh=%.2f,scales=%s): %d"
      % (tol, S, thresh, ",".join("%g" % f for f in tplscales), len(kept)))
for s, cx, cy in kept:
    print("RESULT found=1 score=%.3f cx=%d cy=%d" % (s, cx, cy))
print("MATCHES n=%d" % len(kept))
