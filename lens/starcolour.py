"""Star colours from a night's saved JPEGs, by catalogue star.

  starcolour.py DIR [--az 356.5 --dia 963 --ox 33 --oy 62] [--wbr 1.15 --wbb 0.90]

DIR holds ccd1_YYYYMMDD_HHMMSS.jpg frames (searched recursively; 100 or so
spread over 2-3 clear hours is enough). Prints each star's R/G and B/G with
the night white balance divided out, and the trend against B-V.

Why not a few raw FITS: a star is about one pixel wide, so in one frame its
colour depends on which Bayer pixel it lands on (the same star gives R/G 0.3
or 1.4), and blind detections are mostly not stars (hot pixels, reflections).
This looks only at catalogue stars and sums each one's flux over many frames
as it drifts across the pixels. It needs the JPEG processing to be linear:
gamma 1, no stretch, no contrast or saturation change.
Polaris hardly drifts, so ignore it; doubles and clusters (Izar, Almach,
the Pleiades) show the blend. Needs numpy, scipy, opencv and ephem.
"""
import argparse, glob, math, re
from multiprocessing import Pool
import cv2, ephem, ephem.stars, numpy as np
from scipy.ndimage import maximum_filter, median_filter
from scipy.optimize import least_squares
from scipy.spatial import cKDTree

LAT, LON = '52.2', '0.11'
W, H = 1304, 976
YY, XX = np.mgrid[:H, :W]
# B-V by spectral class and subclass (main sequence, approximate)
BV = dict(
    O=[-.32]*10, B=[-.30, -.26, -.24, -.20, -.18, -.17, -.15, -.13, -.11, -.07],
    A=[-.02, .01, .05, .08, .12, .15, .17, .20, .25, .28],
    F=[.30, .33, .35, .38, .41, .44, .48, .50, .53, .56],
    G=[.58, .62, .65, .70, .75, .85, .90, .92, .95, .97],
    K=[1.0, 1.07, 1.16, 1.3, 1.4, 1.5, 1.52, 1.53, 1.55, 1.57],
    M=[1.57, 1.59] + [1.6]*8)
COLOUR = {}
for line in ephem.stars.db.strip().split('\n'):
    name, spec = line.split(',')[:2]
    m = re.search(r'([OBAFGKM])(\d)', spec)
    if m:
        COLOUR[name] = BV[m[1]][int(m[2])]


def when(path):
    d, t = re.search(r'_(\d{8})_(\d{6})', path).groups()
    # file names carry local time; this assumes GMT (add an hour's shift in BST)
    return ephem.Date(f'{d[:4]}/{d[4:6]}/{d[6:]} {t[:2]}:{t[2:4]}:{t[4:]}') - 15/86400


def catalogue(date, minalt=20):
    o = ephem.Observer(); o.lat, o.lon, o.date, o.pressure = LAT, LON, date, 0
    rows, seen = [], set()
    for name in ephem.stars.stars:
        s = ephem.star(name); s.compute(o)
        key = (round(float(s.ra), 5), round(float(s.dec), 5))     # aliases
        if name in COLOUR and key not in seen and s.mag < 4.2 and s.alt > math.radians(minalt):
            seen.add(key); rows.append((name, float(s.alt), float(s.az), s.mag, COLOUR[name]))
    return rows


def project(v, alt, az):                     # VirtualSky's equisolid fisheye
    r = v[1]/2*np.sin((np.pi/2 - alt)/2)/.70710678; psi = az - np.radians(v[0])
    return W/2 + v[2] - r*np.sin(psi), H/2 - v[3] - r*np.cos(psi)


def load(path):
    return cv2.imread(path).astype(np.float32)[:, :, ::-1]        # RGB


def detect(im):
    lum = im.sum(2); d = lum - median_filter(lum, 9)
    noise = 1.4826*np.median(np.abs(d[200:800, 300:1000]))
    y, x = np.nonzero((d == maximum_filter(d, 7)) & (d > 6*noise))
    return np.c_[x, y]


def fit_lens(paths, v):
    dets = [detect(load(p)) for p in paths]; trees = [cKDTree(d) for d in dets]
    cats = [np.array([c[1:3] for c in catalogue(when(p))]) for p in paths]
    for tol in (10, 7, 5, 4, 3):
        near = [t.query(np.c_[project(v, c[:, 0], c[:, 1])]) for t, c in zip(trees, cats)]
        def res(u):
            out = []
            for (dist, j), c, d in zip(near, cats, dets):
                ok = dist < tol; x, y = project(u, c[ok, 0], c[ok, 1])
                out += [x - d[j[ok], 0], y - d[j[ok], 1]]
            return np.concatenate(out)
        v = least_squares(res, v, loss='soft_l1').x
    r = res(v)
    return v, len(r)//2, sum(map(len, cats)), math.sqrt(2*np.mean(r**2))


def measure(job):
    path, v = job; im = load(path); out = []
    for name, alt, az, mag, bv in catalogue(when(path), 30):
        if mag < 1.3:                                             # clips
            continue
        x, y = project(v, alt, az)
        for _ in range(3):                                        # recentre
            x0, y0 = round(float(x)), round(float(y))
            if min(x0, y0) < 16 or x0 > W - 17 or y0 > H - 17:
                break
            s = np.s_[y0-5:y0+6, x0-5:x0+6]; lum = im[s].sum(2)
            w = np.clip(lum - np.median(lum), 0, None)*(np.hypot(YY[s]-y, XX[s]-x) < 4.5)
            if w.sum() <= 0:
                break
            x, y = (w*XX[s]).sum()/w.sum(), (w*YY[s]).sum()/w.sum()
        else:
            s = np.s_[y0-15:y0+16, x0-15:x0+16]; r = np.hypot(YY[s]-y, XX[s]-x)
            sky, star = im[s][(r > 8) & (r < 14)], im[s][r < 5.5]
            if star.max() >= 250:
                continue
            sd = 1.4826*np.median(np.abs(sky - np.median(sky, 0)), 0) + .3
            flux = (star - sky.mean(0)).sum(0)
            if flux.sum() > 6*math.sqrt((sd**2).sum()*len(star)):  # on R+G+B: no colour bias
                out.append((name, bv, *flux))
    return out


def main():
    a = argparse.ArgumentParser(); a.add_argument('dir')
    for k, d in (('az', 356.5), ('dia', 963), ('ox', 33), ('oy', 62), ('wbr', 1.15), ('wbb', .9)):
        a.add_argument('--' + k, type=float, default=d)
    a = a.parse_args(); rng = np.random.default_rng(0)
    paths = sorted(glob.glob(a.dir + '/**/ccd1_*.jpg', recursive=True))
    paths = [p for p in paths if cv2.imread(p) is not None]
    step = max(1, len(paths)//8)
    v, n, tot, rms = fit_lens(paths[step//2::step][:8], np.array([a.az, a.dia, a.ox, a.oy]))
    print(f'{len(paths)} frames; lens az {v[0]:.1f} dia {v[1]:.0f} offset {v[2]:.0f},{v[3]:.0f}: {n}/{tot} stars, rms {rms:.1f} px')
    stars = {}
    with Pool(6) as pool:
        for rows in pool.map(measure, [(p, v) for p in paths]):
            for name, bv, *flux in rows:
                stars.setdefault((bv, name), []).append(flux)
    fit = []
    for (bv, name), f in sorted(stars.items()):
        f = np.array(f); t = f.sum(1); dev = np.abs(t - np.median(t))
        f = f[dev <= 3*1.4826*np.median(dev) + 1e-6]              # planes, hot pixels
        if len(f) < 12:
            continue
        ratio = lambda q: q.sum(0)[[0, 2]]/q.sum(0)[1]/[a.wbr, a.wbb]
        c = ratio(f); e = np.std([ratio(f[rng.integers(0, len(f), len(f))]) for _ in range(200)], 0)
        fit.append((bv, *c, *e))
        print(f'  {name:14s} B-V {bv:5.2f}  R/G {c[0]:.2f}+-{e[0]:.2f}  B/G {c[1]:.2f}+-{e[1]:.2f}  n {len(f)}')
    f = np.array(fit)
    for label, k, wb in (('R/G', 1, a.wbr), ('B/G', 2, a.wbb)):
        z = np.polyfit(f[:, 0], np.log(np.clip(f[:, k], .05, None)), 1, w=1/np.hypot(f[:, k+2]/f[:, k], .08))
        raw = np.exp(np.polyval(z, [0, .3, .65, 1.0]))
        print(f'{label} at B-V 0, 0.3, 0.65, 1.0: raw {np.round(raw, 2)}  with white balance {np.round(raw*wb, 2)}')


if __name__ == '__main__':
    main()
