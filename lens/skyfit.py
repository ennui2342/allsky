"""Fit an all-sky fisheye model to stars in raw FITS frames.
Image coords are those of the published JPEG (FITS flipped V and H).
Model: equidistant, x = cx - r*sin(az - rot), y = cy - r*cos(az - rot) (N up, E left),
r = R * z/90 * (1 + k*((z/90)**2 - 1))   (k=0: pure equidistant; r(90)=R either way)."""
import sys, math, numpy as np, ephem, ephem.stars
from astropy.io import fits
from scipy.ndimage import median_filter
from scipy.optimize import least_squares
from datetime import datetime

LAT, LON = '52.2', '0.11'

def detect(path):
    h = fits.open(path); raw = h[0].data.astype(np.float32); H, W = raw.shape
    R = raw[0::2, 0::2]; G = (raw[0::2, 1::2] + raw[1::2, 0::2]) / 2; B = raw[1::2, 1::2]
    lum = R + G + B; d = lum - median_filter(lum, 11)
    hh, ww = d.shape; yy, xx = np.mgrid[:hh, :ww]
    inner = np.hypot(yy - hh/2, xx - ww/2) < 0.40 * min(hh, ww) * 1.15
    noise = 1.4826 * np.median(np.abs(d[inner] - np.median(d[inner])))
    from scipy.ndimage import maximum_filter
    pk = (d == maximum_filter(d, 5)) & (d > 6 * noise) & inner
    out = []
    for y, x in zip(*np.nonzero(pk)):
        if y < 2 or x < 2 or y > hh-3 or x > ww-3: continue
        w = np.clip(d[y-2:y+3, x-2:x+3], 0, None); s = w.sum()
        if s <= 0: continue
        oy, ox = np.mgrid[-2:3, -2:3]
        fy = y + (w*oy).sum()/s; fx = x + (w*ox).sum()/s
        X, Y = 2*fx + 0.5, 2*fy + 0.5                    # full-res raw coords
        out.append((W - 1 - X, H - 1 - Y, s))           # flip V and H -> JPEG coords
    a = np.array(out); return a[np.argsort(-a[:, 2])], W, H, h[0].header

def catalogue(when):
    o = ephem.Observer(); o.lat, o.lon = LAT, LON; o.elevation = 20; o.date = when; o.pressure = 0
    rows = []
    for name in ephem.stars.stars:
        s = ephem.star(name); s.compute(o)
        if s.mag < 3.5 and math.degrees(s.alt) > 12:
            rows.append((name, math.degrees(s.alt), math.degrees(s.az), s.mag))
    for p in (ephem.Jupiter(), ephem.Saturn(), ephem.Mars(), ephem.Venus()):
        p.compute(o)
        if math.degrees(p.alt) > 12: rows.append((p.name, math.degrees(p.alt), math.degrees(p.az), p.mag))
    return rows

def project(p, alt, az):
    cx, cy, R, rot, k = p
    z = (90 - alt) / 90; r = R * z * (1 + k * (z**2 - 1))
    t = np.radians(az - rot)
    return cx - r*np.sin(t), cy - r*np.cos(t)

def match(p, cat, det, tol):
    alt = np.array([c[1] for c in cat]); az = np.array([c[2] for c in cat])
    px, py = project(p, alt, az); pairs = []
    for i in range(len(cat)):
        dd = np.hypot(det[:, 0] - px[i], det[:, 1] - py[i]); j = int(np.argmin(dd))
        if dd[j] < tol: pairs.append((i, j))
    return pairs, alt, az

def fit(cat, det, p0, use_k):
    p = np.array(p0, float); best = None
    for rot0 in np.arange(-30, 31, 2.0):       # coarse search on rotation and centre
        for dy in (-60, -30, 0, 30, 60):
            for dx in (-40, 0, 40):
                q = p.copy(); q[3] = rot0; q[0] += dx; q[1] += dy
                pr, _, _ = match(q, cat, det[:150], 15)
                if best is None or len(pr) > best[0]: best = (len(pr), q)
    p = best[1]
    for tol in (20, 12, 8, 6, 5):
        pairs, alt, az = match(p, cat, det[:300], tol)
        I = np.array([i for i, _ in pairs]); J = np.array([j for _, j in pairs])
        def res(q):
            qq = q if use_k else np.r_[q, 0.0]
            x, y = project(qq, alt[I], az[I]); return np.r_[x - det[J, 0], y - det[J, 1]]
        sol = least_squares(res, p if use_k else p[:4])
        p = sol.x if use_k else np.r_[sol.x, 0.0]
    r = res(p if use_k else p[:4]); n = len(I)
    rms = math.sqrt(np.mean(r[:n]**2 + r[n:]**2))
    return p, n, rms, [cat[i][0] for i in I]

if __name__ == '__main__':
    for path, when in zip(sys.argv[1::2], sys.argv[2::2]):
        det, W, H, hdr = detect(path)
        cat = catalogue(when)
        p0 = [W/2, H/2 + 40, 937/2, 0.0, 0.0]
        print(f'{path.split("/")[-1]}  {when} UTC  detections {len(det)}  catalogue {len(cat)}')
        for use_k in (False, True):
            p, n, rms, names = fit(cat, det, p0, use_k)
            print(f'  {"equidistant+k" if use_k else "equidistant  "}: centre ({p[0]:.1f}, {p[1]:.1f}) = offset ({p[0]-W/2:+.1f}, {p[1]-H/2:+.1f})'
                  f'  diameter {2*p[2]:.1f}  rotation {p[3]:+.2f} deg  k {p[4]:+.3f}  matched {n}  rms {rms:.2f} px')
        print('  matched:', ', '.join(names))
