<!--
NOT FILING (2026-11-07): LP #2158366 already requests the newer firmware
for noble. Kept for reference.
DRAFT — not posted. File against: linux-firmware-raspi (Ubuntu), series Noble.
https://bugs.launchpad.net/ubuntu/+source/linux-firmware-raspi/+filebug
Cross-reference: LP #2158366 (SRU of newer firmware to noble, Triaged).
Attach: the reproduction script below as a file, and optionally one hangdiag
*.diag file from ~/hangtest/ on the Pi.
-->

# Title

Hardware H.264 encoder (bcm2835-codec, h264_v4l2m2m) stalls mid-encode with noble's VideoCore firmware; fixed by resolute's firmware

# Description

[ Impact ]

On Ubuntu 24.04 on a Raspberry Pi 4, hardware H.264 encodes through the V4L2 M2M encoder (`/dev/video11`, `bcm2835-codec`) frequently stall partway through. ffmpeg (`-c:v h264_v4l2m2m`) then waits forever in `poll()` at 0 % CPU with no error, and ignores SIGTERM. Anything that encodes video unattended hangs indefinitely. I hit it with indi-allsky (an all-sky camera application), whose video worker was blocked for 40 hours.

The firmware in noble-updates (`linux-firmware-raspi` 12-0ubuntu1.1) is a VideoCore build from 29 Feb 2024. Replacing only the `start4*.elf`/`fixup4*.dat` files stopped the stalls completely, with the same kernel, driver, ffmpeg and input. That held for both resolute's `14-0ubuntu1.1` firmware and Raspberry Pi OS's current firmware.

[ Results ]

Raspberry Pi 4 Model B Rev 1.5 (2 GB), Ubuntu 24.04.4, `linux-image-raspi` 6.8.0-1065.69, ffmpeg 7:6.1.1-3ubuntu5. The input was a set of real camera JPEGs, encoded with:

```
ffmpeg -r 25 -f image2 -i %05d.jpg -c:v h264_v4l2m2m -b:v 5000k -pix_fmt yuv420p \
       -vf scale=1280:-2 -level 3.1 out.mp4
```

| VideoCore firmware | 2529 frames → 1280x958 | 1253 frames, 1470x234 |
|---|---|---|
| noble `12-0ubuntu1.1`: Feb 29 2024, `f4e2138c` | **11 of 20 runs stalled** | **13 of 30 runs stalled** |
| resolute `14-0ubuntu1.1`: Feb 11 2026, `ce768004` | 0 of 20 | 0 of 30 * |
| Raspberry Pi OS `raspi-firmware` 1.20260915-1: Sep 14 2026, `a8698392` | 0 of 20 | 0 of 30 |

A run counts as stalled when no new frame is produced for 30 seconds. A normal run takes 15–60 s.

\* The original panorama frames had been deleted by the time I tested resolute's firmware, so that cell used a different 1266-frame set of the same kind (same camera, same 1470x234 size, the next day). The 2529-frame column used identical input for all three rows.

So the firmware already in resolute fixes this. Its `start4*.elf`/`fixup4*.dat` files on noble's kernel 6.8.0-1065 also ran indi-allsky's own timelapse builds normally. Backporting that firmware to noble (LP #2158366) should fix this bug.

[ What the stall looks like ]

- It happens at a random frame (frame 0, 69, 139, 427, 886, 1119 …), not at end of stream.
- A gdb dump of one stalled run (with `-num_capture_buffers 16`) showed the driver holding all 16 CAPTURE buffers, empty, and 3 queued OUTPUT frames, and returning neither. ffmpeg had 13 free OUTPUT buffers and was blocked waiting for either kind of completion.
- More capture buffers don't help (4 of 12 runs stalled with 16).
- I also patched ffmpeg to keep queuing input and to block only when all 16 OUTPUT buffers are queued. It still stalled (3 of 5 runs), so the stall is below ffmpeg.
- Only that session is stuck. A second encode started on `/dev/video11` during a stall completes normally. `/sys/kernel/debug/vchiq/state` shows no stalls, errors or full queues.
- Nothing is logged in dmesg.

[ Test plan ]

1. On noble with `linux-firmware-raspi` 12-0ubuntu1.1, take about 1500 real-world JPEG frames (camera or video stills; synthetic `testsrc` frames are less reliable at triggering it).
2. Run the command above 20 times and count runs that make no progress for 30 s (the script below does this).
3. Install the candidate firmware (e.g. the `start4*`/`fixup4*` files from resolute's `linux-firmware-raspi`), reboot, and check that `vcgencmd version` shows the new build.
4. Repeat step 2. Expect no stalls.

```
#!/bin/bash
# usage: stalltest.sh <dir of %05d.jpg> <runs>
for i in $(seq 1 $2); do
  rm -f /tmp/p.txt
  ffmpeg -nostdin -y -loglevel error -progress /tmp/p.txt -r 25 -f image2 -i $1/%05d.jpg \
    -c:v h264_v4l2m2m -b:v 5000k -pix_fmt yuv420p -vf scale=1280:-2 -level 3.1 /tmp/o.mp4 &
  pid=$!; last=-1; still=0; r=ok
  while kill -0 $pid 2>/dev/null; do
    sleep 5; f=$(grep -o '^frame=[0-9]*' /tmp/p.txt 2>/dev/null | tail -1)
    if [ "$f" = "$last" ]; then still=$((still+5)); else still=0; last=$f; fi
    [ $still -ge 30 ] && { r="STALL at $f"; kill -9 $pid; break; }
  done
  wait $pid 2>/dev/null; echo "run $i: $r"
done
```

[ Where problems could occur ]

New VideoCore firmware affects boot, display, camera and codecs on every Pi it is installed on, so it needs the usual boot and peripheral regression testing. LP #2158366 already covers that for noble.

[ Other info ]

- After the firmware swap, the same encodes sometimes silently dropped frames at the default 4 capture buffers (2 of 10 runs, up to 98 frames). `-num_capture_buffers 16` fixed it (10 of 10 complete). That is an application-side setting and is mentioned only for completeness.
- `bcm2835-codec` in linux-raspi 6.8.0-1065 is also older than Raspberry Pi's rpi-6.8.y branch: it lacks the 2024 encoder commits, e.g. "Disable HEADER_ON_OPEN for video encode" and "Allocate the max number of buffers on the VPU". I haven't isolated whether any of them matter here; the firmware alone was enough.
- Workaround for affected users: install a current `start4*.elf`/`fixup4*.dat` set and protect it from `flash-kernel` with a local `dpkg-divert` of those files in `/usr/lib/linux-firmware-raspi/`.

This report was investigated and written with the help of Claude (Anthropic's AI assistant). The tests and results are from my own hardware, and I've reviewed the report.
