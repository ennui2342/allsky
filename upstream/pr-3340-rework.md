<!--
POSTED 2026-11-07: commit bc7eae85 pushed, title/body edited, comment
https://github.com/aaronwmorris/indi-allsky/pull/3340#issuecomment-6712194103,
marked ready for review. Launchpad bug not filed (user's call: LP #2158366
already asks for the backport).
Rework of https://github.com/aaronwmorris/indi-allsky/pull/3340
(currently a draft). Plan:
  1. New commit on branch docs/v4l2m2m-width-alignment replacing the
     docs/wiki/Timelapses.md warning with the text below. forms.py is unchanged
     (the width-based "Raspberry Pi h264 (v4l2m2m)" choices are still needed).
  2. Edit the PR title and description to the text below.
  3. Post the comment at the bottom, then mark the PR ready for review.
Possible follow-up PR (not drafted yet): a timeout on the ffmpeg call in
timelapse.generate(), so a stalled encoder fails one build instead of
blocking the video worker.
-->

# Title

Document h264_v4l2m2m firmware stalls, dropped frames and width corruption; add width-safe scaling options

# Body

The Raspberry Pi `h264_v4l2m2m` encoder has three problems that can each break unattended timelapses. ffmpeg reports none of them as an error:

1. **Stalls with old VideoCore firmware.** An encode stops partway through and ffmpeg waits forever. indi-allsky's video worker has no ffmpeg timeout, so every later timelapse, keogram and expiry task waits behind it (40 hours in my case).
2. **Dropped frames.** With current firmware and the default 4 capture buffers, some encodes silently lose frames.
3. **Width corruption.** At most widths, every frame is scrambled (diagonal streaks, a green band at the bottom), whatever the firmware.

### What I found

Pi 4 (2 GB), Ubuntu 24.04, kernel 6.8.0-1065-raspi, ffmpeg 6.1.1, ZWO ASI224MC (1304x976). I re-ran indi-allsky's own ffmpeg command on saved timelapse frames.

**Stalls (firmware):**

| VideoCore firmware (`vcgencmd version`) | Day timelapse, 2529 frames at `1280:-2` | Panorama, 1253 frames at 1470x234 |
|---|---|---|
| Ubuntu 24.04 `linux-firmware-raspi`: Feb 29 2024 | 11 of 20 stalled | 13 of 30 stalled |
| Ubuntu 26.04 `linux-firmware-raspi`: Feb 11 2026 | 0 of 20 | 0 of 30 |
| Raspberry Pi OS `raspi-firmware`: Sep 14 2026 | 0 of 20 | 0 of 30 |

Only the firmware files changed between those rows (the 26.04 panorama run used a different set of frames of the same size). A gdb dump at the stall shows the driver holding the queued frames and empty output buffers and returning nothing, and a second encode started during a stall works. So this is in the firmware or driver, not ffmpeg or indi-allsky. Raspberry Pi OS updates this firmware through apt, so up-to-date Pi OS systems should be fine, and so should Ubuntu 26.04. Ubuntu 24.04's firmware is from February 2024.

**Dropped frames:** with the new firmware, 2 of 10 runs at default settings were short (by 9 and 98 frames; ffmpeg sometimes warns "All capture buffers returned to userspace … dropped packets/frames"). With `-num_capture_buffers 16` added to FFMPEG Extra Options, 10 of 10 runs were complete.

**Width corruption:** if the width, rounded up to a multiple of 16, isn't a multiple of 64, the output is corrupt. Height doesn't matter. This is unchanged by the firmware update.
- OK: 640, 1024, 1280, 1344, 1408, 1470, 1536, 1600
- Corrupt: 992, 1000, 1296, 1304, 1312, 1376, 1440, 1504, 1700
- The native 1304 width, and every built-in scaling option for this camera, is corrupt.
- Frames larger than about 1920x1088 fail with `VIDIOC_STREAMON failed` (1920x1088 and 1600x1200 work, 1920x1436 fails).

### Change

- **`forms.py`:** a "Raspberry Pi h264 (v4l2m2m)" group in `FFMPEG_VFSCALE_choices` with width-based options `1280:-2`, `1024:-2` and `640:-2`. They keep the width on a safe value for any aspect ratio, and stay under the frame-size limit. The values pass the existing `FFMPEG_VFSCALE_validator`. Without them, a working custom value can't be saved, because the field is a `SelectField`.
- **`docs/wiki/Timelapses.md`:** a warning covering all three problems: check the firmware, add `-num_capture_buffers 16`, and pick a width-based scaling option. It also replaces the "1920x1920 maximum resolution" note in the codec table.

No behaviour change for existing configs.

### Testing

- Each new scaling option encodes cleanly on the Pi 4: `1280:-2` → 1280x958, 47.2 dB PSNR against the source; `1024:-2` → 46.7 dB; `640:-2` → 45.6 dB.
- With new firmware, `-num_capture_buffers 16 -level 3.1` and `1280:-2`, the day timelapse completed in about 55 s against about 300 s for `libx264` at full size, and the SoC peaked about 23 °C cooler.
- `tests/flask/test_form_choices.py`: 4 passed.

### AI Assistance

I investigated this, and wrote the change and this description, with Claude (Anthropic's AI assistant), working on my own unit. The hardware tests and results above are from my setup, and I've reviewed the change.

# Wiki text (replaces the earlier v4l2m2m warning in docs/wiki/Timelapses.md)

Codec table row:

| `h264 v4l2m2m` | Raspberry Pi hardware-accelerated V4L2 M2M encoder. Needs current Raspberry Pi firmware, extra capture buffers and a supported width; see the warning below. |

Warning block (after the existing NVENC/QSV/VAAPI warning):

> [!WARNING]
> **`h264 v4l2m2m` (Raspberry Pi) needs three things to produce reliable timelapses:**
>
> 1. **Current VideoCore firmware.** With older firmware, encodes can stall partway through: ffmpeg waits forever with no error, and no further timelapses, keograms or star trails are built until it is killed. Raspberry Pi OS keeps the firmware up to date through apt. Ubuntu 24.04 ships firmware from February 2024, which stalled in about half of test runs. Ubuntu 26.04's firmware and Raspberry Pi OS's current firmware stalled in none. Check the build date with `vcgencmd version`.
> 2. **Extra capture buffers.** Add `-num_capture_buffers 16` to **FFMPEG Extra Options** (Night and Day), e.g. `-num_capture_buffers 16 -level 3.1`. With the default, some encodes silently drop frames.
> 3. **A supported width.** If the output width, rounded up to a multiple of 16, is not a multiple of 64, every frame is scrambled (diagonal streaks, a green band across the bottom), although ffmpeg reports success. Height does not matter. Select one of the **Raspberry Pi h264 (v4l2m2m)** FFMPEG Scaling options (`Width 1280px`, `1024px` or `640px`) for night, day and star trail timelapses. The height-based options (`-2:720`, `-2:1080`, ...) usually produce an unsupported width.
>
> | Width | Result |
> |---|---|
> | 640, 1024, 1280, 1344, 1408, 1470, 1536, 1600 | OK |
> | 992, 1000, 1296, 1304, 1312, 1376, 1440, 1504, 1700 | Corrupt |
>
> Frames larger than about 1920x1088 fail with `VIDIOC_STREAMON failed` (1920x1088 and 1600x1200 work; 1920x1436 fails). Panorama timelapses are not scaled, so check that their width also meets the rule.
>
> Tested on a Raspberry Pi 4 (kernel 6.8, ffmpeg 6.1.1). If in doubt, use `libx264`.

# Comment to post when marking ready

Following up on the hang I mentioned: it's the Raspberry Pi's VideoCore firmware. With Ubuntu 24.04's firmware (Feb 2024), about half of test encodes stalled. With Raspberry Pi OS's current firmware, or Ubuntu 26.04's, 0 of 50 did, with the same kernel and ffmpeg. The current firmware occasionally dropped frames, which `-num_capture_buffers 16` fixed. I've reworked the docs to cover the firmware, the capture buffers and the width rule, and updated the description with the numbers. The scaling options are unchanged.

Separately, would you be open to a timeout on the ffmpeg call in `timelapse.generate()`? A stalled encoder currently blocks the video worker indefinitely, and SIGTERM doesn't stop it.
