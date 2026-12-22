#!/usr/bin/env python3
"""Move the detection mask to a new lens geometry after the camera was turned.

  move-detect-mask.py OLD_MASK NEW_MASK --old 5.3,965,42,69 --new 356.5,963,33,62

Each geometry is LENS_AZIMUTH,IMAGE_CIRCLE_DIAMETER,OFFSET_X,OFFSET_Y, from a
fit to stars (fit_lens in lens/starcolour.py), and OLD_MASK must be the mask
built under the old one. Every pixel is taken through the sky (VirtualSky's
equisolid fisheye), so a tilt or shift of the lens is handled as well as a
turn; rotating the mask about the lens centre isn't enough. The house and
trees are close, but only the camera's direction changes, so they move with
the sky (checked 2026-12-22: within 3 px). Masks are in raw orientation, 180
degrees from the saved frames. Needs numpy and opencv.
"""
import argparse
import cv2
import numpy as np

SIN45 = np.sqrt(0.5)


def move(mask, old, new):
    disp = cv2.flip(mask, -1)
    h, w = disp.shape
    yy, xx = np.mgrid[:h, :w].astype(float)
    az, dia, ox, oy = new
    dx, dy = xx - (w/2 + ox), yy - (h/2 - oy)
    s = np.hypot(dx, dy)/(dia/2)*SIN45                  # sin(zenith angle / 2)
    psi = np.arctan2(-dx, -dy) + np.radians(az)         # azimuth on the sky
    az, dia, ox, oy = old
    r, psi = np.clip(s, 0, 1)*(dia/2)/SIN45, psi - np.radians(az)
    x, y = w/2 + ox - r*np.sin(psi), h/2 - oy - r*np.cos(psi)
    out = cv2.remap(disp, x.astype(np.float32), y.astype(np.float32), cv2.INTER_NEAREST)
    out[s > 1] = 0
    return cv2.flip(out, -1)


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('old_mask'); ap.add_argument('new_mask')
    ap.add_argument('--old', required=True); ap.add_argument('--new', required=True)
    a = ap.parse_args()
    mask = cv2.imread(a.old_mask, cv2.IMREAD_GRAYSCALE)
    if mask is None:
        raise SystemExit(f'cannot read {a.old_mask}')
    out = move(mask, *([float(v) for v in g.split(',')] for g in (a.old, a.new)))
    cv2.imwrite(a.new_mask, out)
    print(f'{a.new_mask}: {(out > 0).mean():.1%} of the frame open sky (was {(mask > 0).mean():.1%})')
