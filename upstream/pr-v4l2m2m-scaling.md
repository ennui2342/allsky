<!--
SUBMITTED 2026-11-03 as https://github.com/aaronwmorris/indi-allsky/pull/3340 (fork ennui2342/indi-allsky).
CONVERTED TO DRAFT 2026-11-05 with a comment: v4l2m2m mid-encode hang under investigation.
Branch: docs/v4l2m2m-width-alignment (from main f13e6a10), in the scratchpad clone.
Files: docs/wiki/Timelapses.md (+17/-1), indi_allsky/flask/forms.py (+5).
-->

# Title

Add v4l2m2m-safe timelapse scaling options and document width corruption

# Body

The Raspberry Pi `h264_v4l2m2m` encoder silently produces corrupt timelapses at most camera resolutions. ffmpeg exits 0, `ffprobe` reports a valid file with the right frame count, and nothing is logged, but every frame is scrambled (diagonal streaks, a green band across the bottom). None of the existing FFMPEG Scaling options avoid it for my camera, and a custom value can't be kept, because the field is a `SelectField`.

### What I found

Pi 4, Ubuntu 24.04, kernel 6.8, ffmpeg 6.1.1, ZWO ASI224MC (1304x976). I encoded a night's frames at 22 output sizes with `h264_v4l2m2m`, scored each against the source frames with ffmpeg's `psnr` filter (clean ≈ 47 dB, corrupt ≈ 18 dB), and checked stills by eye.

- **Width decides it; height doesn't.** If the width, rounded up to a multiple of 16, is not a multiple of 64, the output is corrupt.
  - OK: 640, 1024, 1280, 1344, 1408, 1470, 1536, 1600
  - Corrupt: 992, 1000, 1296, 1304, 1312, 1376, 1440, 1504, 1700
  - The same widths gave the same result at heights 960, 970 and 976.
- **The native 1304 width is corrupt**, and so is every built-in option for this camera (e.g. `-2:720` → 962 wide, `-2:1080` → 1442, `iw*.5:ih*.5` → 652).
- **Frames larger than about 1920x1088 fail loudly** (`VIDIOC_STREAMON failed`): 1920x1088 and 1600x1200 work, 1920x1436 fails. The wiki's "1920x1920" limit doesn't hold for 4:3 frames.

This looks like a stride mismatch in the Raspberry Pi V4L2 stack (cf. raspberrypi/linux#4419), not an indi-allsky bug, but indi-allsky is where users hit it.

### Change

- **`forms.py`:** a "Raspberry Pi h264 (v4l2m2m)" group in `FFMPEG_VFSCALE_choices` with width-based options `1280:-2`, `1024:-2` and `640:-2`. Fixing the width keeps it on a safe value whatever the camera's aspect ratio, and all three stay under the frame-size limit even for square sensors. The values pass the existing `FFMPEG_VFSCALE_validator`.
- **`docs/wiki/Timelapses.md`:** a warning with the rule, the tested widths, the frame-size limit, and which scaling options to choose. Also replaces the "1920x1920 maximum resolution" note.

No behaviour changes for existing configs.

### Testing

- Encoded with each new option on the Pi 4: `1280:-2` → 1280x958, 47.2 dB; `1024:-2` → 1024x766, 46.7 dB; `640:-2` → 640x480, 45.6 dB. All clean.
- Encoding one full night (3,068 frames) with indi-allsky's own ffmpeg arguments: `libx264` took 297 s at a peak SoC temperature of 82.7 °C; `h264_v4l2m2m` at 1280 wide took 58 s at 59.4 °C.
- `tests/flask/test_form_choices.py`: 4 passed.

### AI Assistance

I investigated this and wrote the change and this description with Claude (Anthropic's AI assistant), working on my own unit. The hardware testing and the results above are from my setup, and I've reviewed the change.
