#!/usr/bin/env python3
"""Build indi-allsky's detection mask (DETECT_MASK) from two frames. Runs on the Pi.

  python3 make-detect-mask.py RAW_REF OUT_MASK [--preview PREVIEW]
          [--threshold 25] [--local-ratio 0.55] [--min-alt 10] [--margin 12]
          [--day DAY_JPG]

The mask is white where there is open sky, black over the house, trees, lens
rim and the sky below --min-alt degrees. indi-allsky uses it for auto-exposure
(ADU), SQM, star and meteor detection, star trails and stretch, all of which run
before the image is flipped, so it must be in the camera's raw orientation:

- RAW_REF: images/mask_base.png, the raw-orientation frame indi-allsky writes
  at startup. Best taken under even bright cloud (moonlit or daytime overcast),
  where the sky is bright and every obstruction dark: sky above --threshold
  (8-bit grey) counts as open sky. 2026-11-22 22:49 moonlit cloud: sky 30-100
  (darker away from the Moon), house and trees 6-46.
- --day DAY_JPG (optional): a saved daytime frame (flipped for display, rotated
  back here). Pixels below the threshold in RAW_REF still count as sky if
  they are sky here: bright cloud (grey > 50), or blue sky (blue >= red + 7).
  Under blue sky the zenith is as dark as the trees in grey, but trees and the
  house are neutral in colour.

Geometry is this camera's (RUNBOOK §6 orientation): IMAGE_FLIP_V + IMAGE_FLIP_H
(= 180 degree rotation), lens centre (652, 448) in the displayed frame
(LENS_OFFSET 0/+40), circle diameter 937 px, ~equidistant projection
(r = zenith angle / 90 x 468.5).
"""

import argparse

import cv2
import numpy

DISPLAY_CENTRE = (652, 448)
CIRCLE_RADIUS = 468.5



def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('raw_ref')
    ap.add_argument('out_mask')
    ap.add_argument('--day')
    ap.add_argument('--threshold', type=int, default=25)
    ap.add_argument('--preview')
    ap.add_argument('--min-alt', type=float, default=10.0)
    ap.add_argument('--margin', type=int, default=12, help='px kept clear of obstructions')
    ap.add_argument('--local-ratio', type=float, default=0.55,
                    help='darker than this fraction of the surrounding sky = obstruction')
    args = ap.parse_args()

    raw = cv2.imread(args.raw_ref)
    h, w = raw.shape[:2]

    # lens centre in raw orientation (display is rotated 180 degrees)
    cx, cy = w - 1 - DISPLAY_CENTRE[0], h - 1 - DISPLAY_CENTRE[1]
    r = int(round((90.0 - args.min_alt) / 90.0 * CIRCLE_RADIUS))
    circle = numpy.zeros((h, w), numpy.uint8)
    cv2.circle(circle, (cx, cy), r, 255, cv2.FILLED)

    # Obstructions in RAW_REF are pixels darker than the threshold (house, dense
    # trees) or clearly darker than the sky around them (branches against
    # bright cloud near the Moon read 30-45, above any single threshold, but
    # under ~0.5 of the sky beside them; cloud texture stays above ~0.6). The
    # local sky level is a grey closing, which erases thin dark structures.
    # Each set is closed so branches' sky-coloured gaps, which move in the
    # wind, are filled in.
    close = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (41, 41))

    def closed(px):
        return cv2.morphologyEx((px | (circle == 0)).astype(numpy.uint8) * 255, cv2.MORPH_CLOSE, close)

    gray = cv2.cvtColor(raw, cv2.COLOR_BGR2GRAY)
    local_sky = cv2.morphologyEx(gray, cv2.MORPH_CLOSE, close).astype(numpy.float32) + 1
    obst_local = closed(gray.astype(numpy.float32) / local_sky < args.local_ratio)
    obst_dark = closed(gray <= args.threshold)
    if args.day:
        # dark-but-open sky (cloud far from the Moon) is rescued if the day
        # frame shows it as sky; it can't separate branches, so it doesn't
        # override obst_local
        day = cv2.rotate(cv2.imread(args.day), cv2.ROTATE_180)
        assert day.shape[:2] == (h, w), 'frames differ in size'
        di = day.astype(numpy.int16)
        b, r_ = di[:, :, 0], di[:, :, 2]
        sky_day = (cv2.cvtColor(day, cv2.COLOR_BGR2GRAY) > 50) | ((b - r_ >= 7) & (b >= 12))
        obst_dark = cv2.bitwise_and(obst_dark, closed(~sky_day))
    obst = cv2.bitwise_or(obst_local, obst_dark)

    # keep a margin from every obstruction
    obst = cv2.dilate(obst, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * args.margin + 1,) * 2))
    sky = cv2.bitwise_and(cv2.bitwise_not(obst), circle)

    # one region: the largest connected patch of sky (drops specks, lit windows)
    n, labels, stats, _ = cv2.connectedComponentsWithStats(sky, 8)
    if n > 1:
        biggest = 1 + int(numpy.argmax(stats[1:, cv2.CC_STAT_AREA]))
        sky = numpy.where(labels == biggest, 255, 0).astype(numpy.uint8)
    # fill holes (e.g. the Moon in RAW_REF, a bright cloud gap in DAY_JPG)
    contours, _ = cv2.findContours(sky, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    filled = numpy.zeros_like(sky)
    cv2.drawContours(filled, contours, -1, 255, cv2.FILLED)
    sky = cv2.bitwise_and(filled, circle)

    cv2.imwrite(args.out_mask, sky)
    frac = (sky > 0).sum() / (numpy.pi * CIRCLE_RADIUS ** 2)
    print(f'centre ({cx}, {cy}) r {r} px (alt >= {args.min_alt} deg); threshold {args.threshold}, day frame {'yes' if args.day else 'no'}; '
          f'mask covers {100 * frac:.0f}% of the image circle')

    if args.preview:
        # displayed orientation, masked-out area tinted red
        prev = raw.copy()
        red = numpy.zeros_like(prev)
        red[:, :, 2] = 255
        out = sky == 0
        prev[out] = (0.45 * prev[out] + 0.55 * red[out]).astype(numpy.uint8)
        cv2.imwrite(args.preview, cv2.rotate(prev, cv2.ROTATE_180))


if __name__ == '__main__':
    main()
