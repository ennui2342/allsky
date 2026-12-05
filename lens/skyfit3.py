import sys, math, numpy as np
from scipy.spatial import cKDTree
from scipy.optimize import least_squares
sys.path.insert(0, '/tmp'); import skyfit as sf
sys.path.insert(0, '/home/ubuntu/indi-allsky')
from indi_allsky.lens_solver.projection import projectToPixels
W, H = 1304, 976
frames = list(zip(sys.argv[1::2], sys.argv[2::2]))
dets = [sf.detect(p)[0] for p, _ in frames]
clean = [d[cKDTree(dets[1-i][:, :2]).query(d[:, :2])[0] > 2.0] for i, d in enumerate(dets)]
allres = []
for (path, when), det in zip(frames, clean):
    cat = sorted(sf.catalogue(when), key=lambda c: c[3])[:60]
    alt = np.radians([c[1] for c in cat]); az = np.radians([c[2] for c in cat])
    tree = cKDTree(det[:400, :2])
    q = np.array([5.4, 1000.0, 42.0, 69.0])     # azimuth, diameter, offset_x, offset_y
    proj = lambda v, a, z: projectToPixels(a, z, [v[0], 0, 0, v[1], v[2], v[3]], W, H)
    for tol in (12, 8, 5, 4, 4):
        x, y = proj(q, alt, az); dd, jj = tree.query(np.c_[x, y]); ok = dd < tol
        I, J = np.nonzero(ok)[0], jj[ok]
        f = lambda v: np.r_[proj(v, alt[I], az[I])[0] - det[J, 0], proj(v, alt[I], az[I])[1] - det[J, 1]]
        q = least_squares(f, q).x
    r = f(q); n = len(I); e = np.hypot(r[:n], r[n:])
    print(f'{path.split("/")[-1]}: AZIMUTH {q[0]:.2f}  DIAMETER {q[1]:.1f}  OFFSET_X {q[2]:.1f}  OFFSET_Y {q[3]:.1f}  n {n}  rms {math.sqrt(np.mean(e**2)):.2f}px  max {e.max():.1f}px')
    for i, ei in sorted(zip(I, e), key=lambda t: -t[1])[:3]: print(f'    worst: {cat[i][0]} alt {cat[i][1]:.0f} err {ei:.1f}px')
    # same frame, current config
    x, y = proj([0, 937, 0, 40], alt[I], az[I]); print(f'    current config error on these stars: median {np.median(np.hypot(x-det[J,0], y-det[J,1])):.0f}px')
