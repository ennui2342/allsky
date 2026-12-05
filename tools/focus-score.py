# Sharpness of latest.jpg for focusing: variance of Laplacian (the focus
# page's blur score) on the bare trees at bottom right and the roofline at
# top left, high-contrast targets at effectively infinite distance.
# Scores N new frames (default 5) and prints each plus the median.
import os, sys, time, statistics, cv2
p = "/var/www/html/allsky/images/latest.jpg"
n = int(sys.argv[1]) if len(sys.argv) > 1 else 5
regions = {"trees": (820, 560, 1060, 800), "roof": (300, 20, 560, 300)}
seen, rows = None, []
while len(rows) < n:
    m = os.path.getmtime(p)
    if m != seen:
        seen = m
        time.sleep(0.3)
        g = cv2.cvtColor(cv2.imread(p), cv2.COLOR_BGR2GRAY)
        x1, y1, x2, y2 = regions["trees"]
        t = g[y1:y2, x1:x2]
        # rel = edge energy relative to the patch's own contrast, so fading
        # dusk light changes it much less than the raw score
        r = {"trees": cv2.Laplacian(t, cv2.CV_32F).var(), "rel": 100 * cv2.Laplacian(t, cv2.CV_32F).var() / max(t.var(), 1e-6)}
        rows.append(r)
        print(time.strftime("%H:%M:%S"), " ".join(f"{k}={v:.1f}" for k, v in r.items()), flush=True)
    time.sleep(0.5)
print("median", " ".join(f"{k}={statistics.median(x[k] for x in rows):.1f}" for k in rows[0]))
