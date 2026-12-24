# All-Sky Camera Rebuild Runbook

Rebuild procedure for the Raspberry Pi all-sky camera running
[indi-allsky](https://github.com/aaronwmorris/indi-allsky).

**Strategy:** flash a fresh SD card, stand it up on a spare Pi as
`indi-allsky.local`, install + configure + verify everything, then swap the card
into the real camera rig.

This runbook is maintained as the rebuild proceeds. Steps are marked
`[done]` / `[pending]` / `[skipped]`, with real command output folded in where it
matters. Redo it top-to-bottom next time.

---

## Before the unit goes back in the garden  (as of 2026-10-25)

Bench soak test running; `tools/healthcheck.sh` (run from the Mac) reports
power, camera, services, image freshness, disk, DHT, heater and reboots.

**Must do**
- [x] Soak test, 2026-10-25 → 27 (~31 h): no undervoltage, no reboots, no camera
      drops, heater switching correctly at dusk/dawn. Only finding: SoC
      temperature limit (below).
- [x] **Shoot dark frames** (2026-11-18, §5): 16 masters at about 34 °C, and
      frames are now calibrated. A cold-temperature set is still to do (§5).
- [x] **MQTT**: enabled, port 31883, no username (checked 2026-11-18;
      publishing every image with no errors).
- [x] **Web UI password**: changed 2026-11-20 15:06 with `./misc/usertool.py resetpass -u ennui2342`.
      The web form can't do it on this indi-allsky version: the user form's
      read-only IDP select isn't sent by `user.html`, so validation always
      fails ("Not a valid choice"), and the page has no error slot for it
      and the page skips form_global, so nothing shows. Reported upstream:
      [#3350](https://github.com/aaronwmorris/indi-allsky/issues/3350), fixed by
      PR #3364 (2026-12-19, in release `indi_v2026.12.03`). The form works
      once the Pi is upgraded.
- [x] **Remove NOPASSWD sudo** (2026-11-18): `/etc/sudoers.d/90-ubuntu-nopasswd`
      removed after checking that the `ubuntu` password is known. New
      `/etc/sudoers.d/allsky-ops` allows only `tee` to
      `/sys/bus/usb/drivers/usb/{unbind,bind}` (watchdog) and argument-less
      `dmesg` (health check). Interactive sudo now asks for the password.
      indi-allsky's own `/etc/sudoers.d/indi-allsky` (apt-get) is unchanged.
- [x] **Image storage** `[live 2026-11-18]`: SyncAPI to an indi-allsky
      web instance on the k8s cluster, public read-only at zephyr.ecafe.org.
      - Image: `ghcr.io/ennui2342/indi-allsky-web` (repo
        `~/projects/indi-allsky-web`): upstream's `Dockerfile.gunicorn` at the
        Pi's commit `56910616` plus `expire.sh` for remote expiry. Built by CI
        on arm64 with versioned tags; current tag `1.20261118.2`, smoke-tested
        locally against MariaDB.
      - Cluster side is the k8s agent's: tm `2ebdb42c` (`#~deploy`: MariaDB,
        web + nginx, nightly expiry, LAN-only `allsky.k8s.ecafe.org`) and
        tm `4ad5606d` (`#~deploy`: second publictls port 8445, cert,
        read-only public route for zephyr.ecafe.org, zephyr moved off the
        website nginx). Router done by Mark 2026-11-18: TCP 443 → master
        `88:a2:9e:bd:35:b5`:**8445**. 8444 wasn't possible because the router
        won't take a second rule to it, and HA's 8123 → 8444 has it.
        Then tm `20ebcd97` (Mark, Gate Z): delete the 2023 zephyr files.
      - **Public since 2026-11-18 22:37:** https://zephyr.ecafe.org/ (Let's
        Encrypt, auto-renewed; first cert expires 2027-02-16). The public route
        is an **allowlist** of no-login views, GET/HEAD only. Login, sync,
        config, users and system give 404 from outside, as do all POST/PUT
        requests. No other cluster host answers on 8444/8445. Checked from
        outside (check-host.net) and inside on 2026-11-18. Admin is only at
        `allsky.k8s.ecafe.org`.
      - Open: the gallery and image/video viewer pages fetch their lists with
        read-only AJAX POSTs, so they're empty publicly (k8s tm `b830a6a8`).
      - **Landing page** (approved 2026-11-18, going live via k8s tm `c2ac591f`):
        `zephyr-site/index.html` in this repo is the master copy; the k8s repo
        serves a copy from a ConfigMap. Since 2026-12-04 zephyr.ecafe.org is a
        tabbed site (k8s tm `cf7463a1`): this page is the **All-sky tab at
        `/allsky/`** (`/` redirects there), the Weather tab at `/weather/` is
        the weewx project's (proxied to the weather Pi), and the shared site
        bar and styles are `/_site/zephyr.css` + `/_site/nav.js` (master copy
        in the k8s repo, `allsky/zephyr-shared/`; header changes go there).
        The page loads those first and keeps only its own layout inline
        (2026-12-05, tm `89eaac5d`). It shows the live sky, sun, moon
        and planets (indi-allsky's `js/loop`, `ajax/astropanel`), last night's
        timelapse, keogram and star trails (the `latest*` redirects), and a
        weather summary from `/weather/weather.json` (the Weather tab's data,
        from the Zephyr WeeWX skin, `~/projects/weewx/zephyr/`, every 5 min)
        linking to `/weather/`. No link to
        the full UI (Mark's call). No Kp index: the cluster instance has no
        space-weather data, so it would always say 0. **To change the page:**
        edit it here, preview it, then file a `#~deploy` task to copy it across.
      - Retention there: images 30 days, videos 365 days (`expire.sh` defaults).
      - **Pi syncing since 2026-11-18 21:19** (backup
        `~/cfg_backup_20261118_presyncapi.json`): SYNCAPI enabled, base URL
        `https://allsky.k8s.ecafe.org/indi-allsky`, user `syncuser`, cert
        bypass on, every image and panorama. The API key was piped from the
        cluster straight into the Pi config, so it isn't recorded anywhere
        else; `usertool.py genapikey -u syncuser` in the cluster's gunicorn
        container makes a new one.
      - **`UPLOAD_WORKERS` = 1** (was 2; backup
        `~/cfg_backup_20261118_preworkers1.json`). With 2, uploads race
        creating new folders on the server (upstream `syncapi_views.py`
        mkdir without `exist_ok` → 500), and the lost file is never retried.
        Upstream fix: PR [#3349](https://github.com/aaronwmorris/indi-allsky/pull/3349),
        **merged 2026-12-20** (`5eaa4fa0`, on `main`, not in `indi_v2026.12.03`).
        Go back to 2 workers only once both sides run a commit with it.
      - **From the garden:** Traefik drops uploads that take longer than
        60 s (k8s tm `c6a6df11`), so ~50 MB videos need ≥ ~0.85 MB/s Wi-Fi.
        Measure it on site.
      - **Upgrades:** keep the image and the Pi on the same indi-allsky commit
        (bump `UPSTREAM_REF` in indi-allsky-web, then the Pi).
      - Old FTP route retired. Rotate the NAS FTP password committed in
        `old/indi-allsky/config.json` anyway.
- [x] Strain-relief / hot-glue the remaining GPIO DuPonts; one has already
      caused a brownout reboot. (Done with the 2026-11-20 rewire.)
- [x] Encoder soak, night 2026-11-07 → 08 (RPi OS firmware, `h264_v4l2m2m`,
      16 capture buffers): 49/49 health checks OK, no throttling, no
      hung or killed encodes. Dawn builds complete with exact frame counts
      (night 3111 = 3115 − 4 skipped frames, panorama 1553, star trail 2664)
      in 56 s / 61 s / 16 s. **SoC peak 58.4 °C** (was 80–82 °C on libx264):
      closes the SoC cooling item below. Bench test passed. Only the other
      Must-do items remain.

**Should do**
- [x] Decide dew heater thresholds. The heater is only ~1.4 W, so 33 %
      (~0.5 W) is near useless; suggested 100 % within 10 °C of the dew point,
      66 % within 15 °C. `[applied 2026-11-20]` THOLD_DIFF_HIGH 10 → 100 %,
      THOLD_DIFF_MED 15 → 66 %, LOW tier set the same as MED (15 / 66 %, so
      unused); above 15 °C off. Backup `~/cfg_backup_20261120_150703_dewlevels.json`.
- [x] Elevation: `LOCATION_ELEVATION` 300 → 10 m (2026-11-20).
- [x] Check image flip V/H on the real mount (both currently on). `[done 2026-11-20]`
      Both flips correct: north ~7 deg clockwise of the top (+/-5), east on
      the left (sky seen from below). Checked from the Moon (az 118, alt 26,
      lower left) plus the sunset glow (Sun az 247, right side), which rules
      out the mirrored fit. indi-allsky's cardinal labels had E/W swapped:
      `CARDINAL_DIRS.SWAP_EW` = true (backup
      `~/cfg_backup_20261120_165113_swapew.json`).
- [x] At its permanent site: weather-station dew point via MQTT
      (`mqtt_broker_sensor`) as the heater's source, DHT22 kept for travel.
      `[done 2026-11-20]` Switch with `~/sensor-source.sh weather|dht|status`
      (source: `tools/sensor-source.sh`; see the dewpoint-sensor notes in §6).
- [ ] Dump the final config (`config.py dump`), scrub secrets, commit it here in
      place of `old/indi-allsky/config.json`.

- [x] **SoC cooling** (solved by hardware encoding; see the encoder soak above). On the bench (room ~20 °C) the end-of-night keogram/
      star-trail/timelapse build at 06:09 on 2026-10-26 took the SoC to its soft
      temperature limit (60 °C, `throttled=0x80000`, brief clock cap). Sealed
      outdoors in summer it will be worse. Fit a heatsink on the SoC, or limit
      ffmpeg threads. Not a power problem (no undervoltage bits).
      **Heatsinks fitted 2026-10-27.** The flag was set again afterwards and
      timelapse build times are unchanged (~255 s), so inconclusive. A temporary
      logger (`~/thermal-log.sh` → `~/thermal-log.csv`, user service
      `thermal-log`, 10 s, stops itself after 3 days) is recording temperature,
      ARM clock and throttle flags through the 2026-10-29 ~06:10 build. If the
      peak is well under ~80 °C (the Pi 4's hard throttle point) it's a non-issue.
      Remove afterwards: `rm ~/thermal-log.* ~/.config/systemd/user/thermal-log.service`.
      **Result (2026-10-28 → 31, heatsinks fitted, bench ~20 °C ambient):** idle
      ~42 °C, but **every** timelapse build (dusk and dawn, 6 of 6) peaked at
      **80.3–82.3 °C**, spending ~5–7 min above 60 °C. That is the Pi 4's
      firmware throttle point: the soft-limit bit was live at 82.3 °C with the
      ARM clock eased from 1800 to 1775 MHz. This board (Rev 1.5) runs at
      **1.8 GHz**. Safe (the firmware protects itself), but no thermal margin,
      and a warm enclosure in summer will push it into heavier throttling.
      Mitigations: cap `arm_freq` in config.txt, and/or limit x264 threads via
      `FFMPEG_EXTRA_OPTIONS` (currently `-level 3.1`). (The service shows
      `failed (Result: timeout)`; that is just `RuntimeMaxSec=3d` stopping it.)
      **Preferred fix (from the indi-allsky wiki, Timelapses page): hardware
      H.264 encoding.** Set the timelapse codec to `h264_v4l2m2m` ("h264
      (v4l2m2m) - Raspberry Pi"). It uses the Pi 4's video encoder block
      instead of the CPU; limit 1920×1920, and our frames are 1304×976. Checked
      2026-11-03: `/dev/video11` = `bcm2835-codec-encode` present, ffmpeg 6.1.1
      has `h264_v4l2m2m`, `ubuntu` is in the `video` group. Test it on a real
      night's frames before switching (watch `-level 3.1` in
      `FFMPEG_EXTRA_OPTIONS` and output quality). `arm_freq=1500` and
      `-threads 2` are the fallbacks. Wiki also recommends an active heatsink
      with a fan (General-Recommended-Settings), and indi-allsky can drive a fan
      off GPIO (Fan-Control).
      **Encoder test, 2026-11-03** (night of 11-02, 3,068 frames, indi-allsky's
      exact ffmpeg args; test outputs deleted 2026-11-03):
      | | x264 (current) | v4l2m2m @1304×976 | v4l2m2m + `scale=1280:960` |
      |---|---|---|---|
      | Wall time | 297 s | 51 s | **58 s** |
      | CPU time | 1067 s | 89 s | **117 s** |
      | Peak SoC | 82.7 °C | 58.9 °C | **59.4 °C** |
      | Output | clean, 4.8 Mb/s | **corrupt** | clean, 2.4 Mb/s |
      At 1304 wide the hardware encoder **silently corrupts** the video
      (diagonal shear, green band at the bottom) while ffmpeg exits 0 and
      ffprobe reports a valid file. **Rule, from a 22-size PSNR sweep: round the
      width up to a multiple of 16; if that isn't a multiple of 64, the output is
      corrupt.** Height doesn't matter. Clean: 1024, 1280, 1344, 1408, 1472
      (incl. the 1470 panorama), 1536, 1600, 1920. Corrupt: 992, 1000, 1296,
      1304, 1312, 1376, 1440, 1504, 1700. An earlier "width multiple of 32" note
      here was wrong: 1312 corrupts, and the unaligned 1470 panorama is clean. It
      is a Raspberry Pi V4L2 stride mismatch (cf. raspberrypi/linux#4419), not an
      indi-allsky bug. In practice: **use a width that is a multiple of 64.**
      Other quirks: the bitrate comes out well under the 5000k request; there's a
      headers-only first packet (one black frame at the start; thumbnails
      unaffected, they come from the JPEGs).
      **Applied 2026-11-03** (backups `~/cfg_backup_20261103_prehwenc.json`,
      `~/cfg_backup_20261103_prescale.json`): `FFMPEG_CODEC=h264_v4l2m2m`;
      `FFMPEG_VFSCALE`, `_DAY`, `_STARTRAIL` = **`1280:-2`** (→ 1280×958).
      ⚠️ The scaling fields are drop-downs: a value that isn't one of the choices
      (as `1280:960` first was) is **silently reset to "No Scaling" on the next
      save of the config page**, bringing back corrupt video. `1280:-2` only
      exists as a choice because of a local `forms.py` patch (commit `489227cd`
      on the Pi's `kernel-dht-sensor` branch, same as upstream PR
      [#3340](https://github.com/aaronwmorris/indi-allsky/pull/3340), **merged
      2026-12-20** as `5655e4e3`, on `main`, not in `indi_v2026.12.03`).
      If the Pi is upgraded to anything older than that commit, re-apply the
      patch before saving the config page. Panorama videos aren't scaled by
      indi-allsky, and 1470 wide happens to pass. **If the image circle or
      `FISH2PANO` scale changes, re-check the panorama width against the rule.**
      Thermal logger re-started for the first real builds.
      Upstream: a panorama libx264-fallback PR was drafted and then **dropped**
      (premise disproved by testing). Submitted instead:
      [#3340](https://github.com/aaronwmorris/indi-allsky/pull/3340): width-based
      scaling choices + wiki warning (merged 2026-12-20). The maintainer is open
      to a follow-up PR adding a timeout to the ffmpeg call in
      `timelapse.generate()` (not drafted yet).
      ⚠️ **Encoder hangs `[investigating 2026-11-05..06]`:** the first real day
      panorama (1470×234) hung mid-encode at 17:06 on 11-03: ffmpeg sat in
      `poll()` on `/dev/video11` forever at 0 % CPU with no error. indi-allsky
      has **no ffmpeg timeout**, so the video worker (timelapses, keograms,
      expiry) was blocked for 40 h until it was killed with `kill -9` (SIGTERM is
      ignored). Re-running the same command on the saved frames hung **3 of 15**
      times, at random frames (321/707/1035 of 1253), not at the end. A
      1280×958 night build also hung on 11-05, but a test encode was sharing
      the encoder at the time, so it doesn't count. **Check:** `pgrep -a ffmpeg`
      with a long elapsed time (`ps -o etime -p PID`).
      **2026-11-06:** the Nov 4 day timelapse (1280×958) hung solo for 18 h.
      **Reverted to `FFMPEG_CODEC=libx264`** (scaling kept at `1280:-2`;
      backup `~/cfg_backup_20261106_prex264.json`). The restart expired the
      queued builds; they were re-queued as MANUAL video tasks (what the web
      UI's Timelapse Generator does). PR #3340 was converted to a draft with a
      comment.
      **Investigation** (`~/hangdiag.sh`: detects a stall from `-progress`,
      then dumps kernel stacks, strace, gdb (ddebs installed) + VCHIQ state;
      saved frames `~/hang-frames` (pano), `~/hang-frames-main` (2529 day
      frames); results `~/hangtest/results.txt`, `*.diag`):
      - Old firmware (Ubuntu `linux-firmware-raspi`, VC build Feb 29 2024):
        pano **13/30** hung, main 1280:-2 **11/20** hung.
      - The stall is per-session: a second encode started during a hang
        works, and VCHIQ shows no stalls or errors.
      - The gdb buffer dump at a hang: the driver holds input frames and all
        empty capture buffers and returns nothing. `-num_capture_buffers 16`
        still hangs (4/12). A patched ffmpeg that keeps feeding input
        (scratch build) also hangs, with all 16 input buffers
        in the driver, so it is **below ffmpeg**: driver/firmware.
      - Ubuntu's `bcm2835-codec` is older than rpi-6.8.y (misses the 2024
        HEADER_ON_OPEN / buffer-pool / framerate fixes), and its VC firmware
        dates from Feb 2024.
      **Firmware swap 2026-11-06:** installed the `start4*.elf`/`fixup4*.dat`
      set from Raspberry Pi OS's `raspi-firmware_1.20260915-1` (VC build
      Sep 14 2026, `a8698392`). Backup of the original set and SHA256SUMS:
      `/boot/firmware/fw-backup-20261106/`. **Rollback:** copy those 8 files
      back to `/boot/firmware/` (or onto the `system-boot` partition from the
      Mac) and reboot. `flash-kernel` (run on every kernel update) copies
      `*.elf`/`*.dat` from `/usr/lib/linux-firmware-raspi/` to the boot
      partition, which would revert this. **Protected 2026-11-06** with local
      dpkg diversions: Ubuntu's 8 files moved to `*.ubuntu-orig`, and the new
      ones installed at the original paths (`dpkg-divert --list
      '/usr/lib/linux-firmware-raspi/*'`). Verified by running `sudo
      flash-kernel`: the boot firmware was unchanged. Package upgrades now land
      in `*.ubuntu-orig`. **To undo:** for each file `sudo rm
      /usr/lib/linux-firmware-raspi/F && sudo dpkg-divert --rename --remove
      /usr/lib/linux-firmware-raspi/F`, then `sudo flash-kernel` and reboot.
      New firmware source files: `~/fw-20260915/` (with SHA256SUMS).
      **Result with the new firmware (same frames, ffmpeg, kernel):** main
      1280:-2 **0/20** hung, pano **0/30** hung. But at default settings
      some encodes **silently drop frames** (2433/2513/2521 of 2530 packets;
      2 of 10 runs in a controlled test). ffmpeg sometimes warns "All capture
      buffers returned to userspace … dropped packets/frames". With
      **`-num_capture_buffers 16`: 10/10 complete.** It can be set through
      `FFMPEG_EXTRA_OPTIONS` (currently `-level 3.1`). The width corruption
      is **not** fixed by the firmware (1304/1440/1000 wide ≈ 13 dB, 1280 ≈ 47 dB),
      so `1280:-2` is still required.
      **Ubuntu 26.04's firmware tested 2026-11-07:** resolute's
      `linux-firmware-raspi 14-0ubuntu1.1` (VC build Feb 11 2026, `ce768004`)
      on this 24.04 kernel: main **0/20**, pano **0/30** hung, and the real
      dusk builds were fine. So 26.04 does not need the firmware override.
      The files are in `~/fw-2604/`. Swap firmware sets with `~/fwswap.sh
      <dir>`, then reboot. The panorama test now uses `~/hang-frames-pano2`
      (copies of the Nov 4 day panoramas): the old `~/hang-frames` were
      symlinks whose targets expired. `~/hang-frames-main` is now copies too.
      Restored the RPi OS set afterwards.
      **Applied 2026-11-06 12:54** (backup `~/cfg_backup_20261106_prehwenc2.json`):
      `FFMPEG_CODEC=h264_v4l2m2m`; `FFMPEG_EXTRA_OPTIONS` and `_DAY` =
      `-num_capture_buffers 16 -level 3.1`. **Safety net:**
      `~/usb-camera-watchdog.sh` (every 5 min) now `kill -9`s any indi-allsky
      ffmpeg older than 15 min and logs "killing hung encode" to the
      **system** journal (`journalctl -t usb-camera-watchdog`). indi-allsky then
      marks that build failed and moves on. `tools/healthcheck.sh` reports
      it, and any ffmpeg older than 15 min, as a PROBLEM. (Its journal queries
      used `--user` before, which never saw the watchdog's `logger` lines, so
      earlier "rebound the camera" notes could not have fired.)
      *SyncAPI does not offload processing:* the capture host builds all
      timelapses/keograms and uploads the results. Docker's per-process
      containers don't split it either; the video worker lives in the
      `capture.indi.allsky` container.

**Optional**
- [ ] 1000 µF cap at the GPIO header if `throttled` ever goes non-zero.
- [ ] `rm -rf ~/Projects` (1.2 GB INDI build tree) on the 29 GB card.
- [ ] Satellite TLE downloads time out every cycle (`celestrak.org`, ~12 log
      errors/h) although `SATELLITE_TRACK` is disabled. Cosmetic.
- [x] Upstream replies: PRs #3340 (v4l2m2m scaling), #3349 (SyncAPI mkdir
      race) and #3414 (upload_sync dayDate) merged 2026-12-20; #3350 (user page
      save) fixed by #3364 on 2026-12-19. Their patches and drafts were removed
      from `upstream/` (still in git history).
- [ ] Upgrade indi-allsky to `main` at or after `5655e4e3` (or the first
      release after `indi_v2026.12.03`), web image first, then the Pi; carry
      only the DHT commit. Then `UPLOAD_WORKERS` back to 2. Plan: §10.
- [ ] Decide on upstream follow-ups: a PR for the kernel DHT sensor (#3311,
      welcomed), and an ffmpeg timeout in `timelapse.generate()` (welcomed on
      #3340).
- [ ] Post the `/latestthumbnail` fix upstream, or drop it (Mark, tm d6965140):
      the redirect always returns 500. Tested patch and PR text are in
      `upstream/`; nothing of ours uses the route, so we don't carry the patch.

---

## 0. Target reference

Settings from the **previous** install (`old/indi-allsky/config.json`, schema
v3.4). **Reference only** — the new install starts from current defaults (§4),
not these. Useful as a sanity-check baseline when tuning:

| Thing | Value |
|---|---|
| Location | 52.2° N, 0.11° E (Cambridge, UK) |
| Camera | ZWO ASI (INDI `ccd2`), FITS saved, meteor detection on |
| Night / moon / day gain | 135 / 75 / 0, binning 1 |
| Exposure | max 60 s, period 60 s, day period 60 s |
| Night sun altitude | −6°; moon-mode alt 0°, phase 33% |
| Image transfer | FTP → `nas.local:/k8s/web-data/zephyr/indi-allsky` |
| MQTT | `192.168.0.8:31883`, base topic `indi-allsky` |
| Web / image extra text | weather-station file `weatherstation/allsky.txt` |
| Image orient | flip V + flip H |
| WB factors | R 0.53 / G 0.5 / B 0.9, target ADU 150 |
| Retention | images 7 d, timelapse 30 d |
| Peripherals | lens dew heater on GPIO; onboard LEDs disabled |

Old config used indi-allsky schema `VERSION 3.4`; the new install will have a
newer schema — reconcile field-by-field in the web UI, don't paste the old JSON
in blindly.

### Hardware / environment facts

| | |
|---|---|
| Spare (staging) Pi | Raspberry Pi 4 Model B Rev 1.4, 8 GB RAM |
| Staging SD card | 29 GB (small — fine for staging, **production card should be ≥ 64 GB**) |
| Home network | `192.168.0.0/24`; NAS `nas.local`, MQTT broker `192.168.0.8` |
| Staging IP (DHCP) | last seen `192.168.0.103` on `wlan0` (WiFi only on the spare) |
| SSH | key auth as `ubuntu@`; key already on the card image |

---

## 1. Flash the SD card  `[done 2026-08-29]`

Result: Ubuntu 24.04.4 LTS (noble), arm64, kernel `6.8.0-1047-raspi`, hostname
`indi-allsky`, WiFi DHCP `192.168.0.104`. cloud-init OK. No camera attached.
NOPASSWD sudo added manually (staging only).

Raspberry Pi Imager on the Mac:

- **OS:** Ubuntu Server **24.04.x LTS (64-bit)** for Raspberry Pi.
  *(Not 26.04 — indi-allsky's `setup.sh` only supports Ubuntu 24.04/22.04/20.04;
  see the note in §3. Not 25.x either.)*
- **Edit settings (gear / ⌘⇧X):**
  - Hostname: `indi-allsky`
  - Username: `ubuntu`   ·   password: (set one, needed for console)
  - Public key auth: paste the same SSH public key already trusted by the Pi
    (so remote access continues without re-copying keys)
  - WiFi: home SSID + PSK, country `GB`
  - Locale: timezone `Europe/London`, keyboard `gb`
- Write, boot in the spare Pi, wait ~2 min for first-boot cloud-init.
- Confirm: `ssh ubuntu@192.168.0.103` (IP may differ — check the router).
  `.local` won't work until avahi is installed in §2.

---

## 2. OS prep  `[done 2026-08-29]`

`[done]` NOPASSWD sudo · `[done]` locale `en_GB.UTF-8` · `[done]` apt sources —
on 24.04 they use `ports.ubuntu.com/ubuntu-ports/` with only `noble` +
`noble-security`; added `noble-updates noble-backports`, original saved
`ubuntu.sources.orig-20260829` · `[done]` `full-upgrade` + reboot (kernel
`-1063-raspi`) · `[done]` helpers installed; avahi already present · `[done]`
`indi-allsky.local` resolves from the Mac.

> Reflashing changes the Pi's SSH host key — clear the stale entries on the Mac:
> `ssh-keygen -R indi-allsky.local; ssh-keygen -R 192.168.0.104`


```bash
PI=ubuntu@192.168.0.103        # switch to ubuntu@indi-allsky.local after avahi

# passwordless sudo (STAGING ONLY — remove before cutover, see §7)
ssh $PI 'echo "ubuntu ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/90-ubuntu-nopasswd && sudo chmod 440 /etc/sudoers.d/90-ubuntu-nopasswd'

ssh $PI '
  set -e
  # locale
  sudo locale-gen en_GB.UTF-8
  sudo update-locale LANG=en_GB.UTF-8

  # the RPi Ubuntu image ships sources with only <release> + <release>-security;
  # add -updates / -backports (edit /etc/apt/sources.list.d/ubuntu.sources so the
  # main stanza Suites: line reads "noble noble-updates noble-backports")
  sudo cp /etc/apt/sources.list.d/ubuntu.sources{,.orig}

  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get -y full-upgrade
'
ssh $PI 'sudo reboot' ; sleep 60

# helpers setup.sh wants (avahi-daemon + libnss-mdns are already on the
# 24.04.4 Pi image — mDNS works out of the box, no install needed)
ssh $PI 'sudo DEBIAN_FRONTEND=noninteractive apt-get -y install \
    git lsb-release libc-bin whiptail software-properties-common'

# verify
ssh $PI 'systemctl is-active avahi-daemon; getent hosts indi-allsky.local'
ping -c1 indi-allsky.local     # from the Mac
```

> Notes (2026-08-29):
> - `en_GB.UTF-8` had to be generated (`C.UTF-8` by default).
> - `full-upgrade` pulls a new kernel (`-1047` → `-1063-raspi`) — reboot before
>   continuing.
> - The 24.04.4 Pi image already includes `avahi-daemon` + `libnss-mdns`;
>   `indi-allsky.local` resolves without any extra install.

---

## 3. Install indi-allsky  `[done 2026-08-29]`

> **Why not Ubuntu 26.04:** `setup.sh` (commit `56910616`) hard-exits on any
> distro it doesn't recognise — Ubuntu is gated to `24.04` / `22.04` / `20.04`
> (`setup.sh:626`). Each supported OS is pinned to a specific Python and apt
> package set (`ubuntu_24.04` → `python3.12`; `debian_13` → `python3.13`), and
> INDI comes from `ppa:mutlaqja/ppa` which lags new Ubuntu releases. 26.04 ships
> python3.14 and no python3.12 → not spoofable. Hence the reflash to 24.04.
> **Update:** upstream added `ubuntu_26.04` on `main` in `ae2cdff1`
> (2026-09-17), and 26.04's own VC firmware passes the v4l2m2m stall test
> (§ encoder notes). Consider 26.04 at the next rebuild.

Clone (done 2026-08-29, commit `56910616`):

```bash
ssh ubuntu@indi-allsky.local
git clone https://github.com/aaronwmorris/indi-allsky.git
cd indi-allsky
```

### Running `setup.sh`

`setup.sh` is a **whiptail wizard**. Most prompts have `INDIALLSKY_*` (or
internal-variable) env overrides — read from `setup.sh` lines 15–31 and the
`while [ -z "${...:-}" ]` guards. Setting the block below collapses the wizard to
**three unavoidable prompts** (whiptail is installed, so these always render):

1. *Welcome* msgbox → **Enter**
2. *Optional Python Modules?* → **Yes** (adds S3/GCS/Dropbox/YouTube/extra-DB
   transfer backends; the old rig only used FTP, but saying yes now avoids a
   full re-run later — 29 GB card has headroom)
3. *GPIO Python Modules?* → **Yes** (needed for the dew heater, §6)

Run it in a **plain interactive SSH shell — not tmux/screen/byobu** (needs the
DBUS session). Expect **20–45 min** (venv build; INDI comes from the PPA as a
binary so no source compile on 24.04).

```bash
cd ~/indi-allsky

# ---- camera / INDI ----
export INDIALLSKY_CAMERA_INTERFACE=indi
export INDIALLSKY_INSTALL_INDI=true
export INDIALLSKY_INSTALL_INDISERVER=true
export INDIALLSKY_CCD_DRIVER=indi_asi_ccd          # "ZWO ASI" (setup.sh:2190)
export INDIALLSKY_GPS_DRIVER=None
# INDIALLSKY_INDI_VERSION left unset — auto-detected from libindi pkg-config

# ---- web / ports / tz ----
export INDIALLSKY_WEBSERVER=apache
export INDIALLSKY_HTTP_PORT=80
export INDIALLSKY_HTTPS_PORT=443
export INDIALLSKY_INDI_PORT=7624
export INDIALLSKY_TIMEZONE="Europe/London"
export INDIALLSKY_FLASK_AUTH_ALL_VIEWS=false       # privileged actions still need auth
export INDIALLSKY_WEB_USER=ennui2342
export INDIALLSKY_WEB_PASS=<temporary password, since changed>               # TEMPORARY — 'secret' fails the 8-char check; change in UI after first login
export INDIALLSKY_WEB_NAME="Mark Cheverton"
export INDIALLSKY_WEB_EMAIL=mark.cheverton@ecafe.org

# ---- location (no INDIALLSKY_ var — override the loop's internal var) ----
export LOCATION_LATITUDE_INPUT=52.2
export LOCATION_LONGITUDE_INPUT=0.11

# ---- skip the rest ----
export OS_PACKAGE_UPGRADE=false                    # already done in §2
export INDIALLSKY_INSTALL_MOSQUITTO=false          # existing broker at 192.168.0.8
export RESTART_INDISERVER=false
export INDIALLSKY_AUTOSTART=true                   # start at boot
export INDIALLSKY_START=false                      # no camera on the spare — start manually later
export INDIALLSKY_DISABLE_LEDS=true                # replaces old disable_leds.sh
export INDIALLSKY_ENABLE_WATCHDOG=true             # systemd watchdog — auto-reboot if hung
export INDIALLSKY_SYSTEM_OPTIMIZE=true
export INDIALLSKY_MULTIUSER_RUNLEVEL=false         # server image, no GUI anyway

./setup.sh
```

Database: left at default **SQLite** (`USE_MYSQL_DATABASE` unset →
`/var/lib/indi-allsky/indi-allsky.sqlite`).

Web UI login after install: `ennui2342` / the temporary password above — **change immediately**
in the web UI (Users).

**2026-08-29: first `setup.sh` run FAILED** in the INDI package step:
```
E: Unable to locate package indi-qhy / libqhy / libplayerone / indi-svbony /
   libsvbony / libsvbonycam / libaltaircam / libmeadecam / libmallincam /
   libmicam / libnncam / indi-toupbase / libtoupcam
```
Root cause: `setup.sh` adds `ppa:mutlaqja/ppa` for INDI + camera drivers, but
**that PPA has no `noble` (24.04) build** — `dists/noble/main/binary-arm64/`
contains one stray package (`indi-nut`); amd64 is the same. The ubuntu_24.04
branch's `apt-get install indi-bin … indi-qhy …` (setup.sh:1415) then fails on
every PPA-only driver package. Ubuntu's own repos have base INDI **1.9.9**
(2022) + `indi-asi` 2.2 / `libasi` 1.27, but not the QHY/ToupTek/SVBony/Altair
libs.

Note: Debian/RPi OS wouldn't help — `setup.sh`'s `debian_13` branch has **no
repo at all** and *requires* `misc/build_indi.sh` first; trixie also only has
INDI 1.9.9. **Compiling INDI from source is the path on any distro here.**

### 3a. Build INDI from source  `[done 2026-08-29]`

Completed in 2592 s (~43 min) on the Pi 4, no errors. Result:
`/usr/local/bin/indiserver` = **INDI 2.2.4**; `indi_asi_ccd` + siblings in
`/usr/local/bin`; ZWO SDK `libASICamera2.so.1.41` in `/usr/local/lib`;
`pkg-config --modversion libindi` → `2.2.4` (matches `SUPPORTED_INDI_VERSIONS[0]`
so `setup.sh` auto-detects it — no INDI-version prompt).

`build_indi.sh` is another whiptail wizard. This env block makes it fully
non-interactive (`manual` mode + every `while [ -z ]` var pre-set — `auto` mode
would force `BUILD_INDI_CAMERA_VENDOR=supported` and build *all* vendor drivers):

```bash
cd ~/indi-allsky
export BUILD_INDI_SETTINGS=manual
export BUILD_INDI_CORE=true
export BUILD_INDI_3RDPARTY=true
export INDI_CORE_TAG=v2.2.4.2
export INDI_3RDPARTY_TAG=v2.2.4.1
export BUILD_INDI_CAMERA_VENDOR=zwo        # → libasi + indi-asi indi-gpsd indi-gpsnmea only
export BUILD_INDI_OS_PACKAGE_UPGRADE=false
export OS_PACKAGE_UPGRADE=false
export RESTART_INDISERVER=false
./misc/build_indi.sh                       # → INDI 2.2.4 in /usr/local, ~30 min on the Pi 4
```

Run detached so an SSH drop doesn't kill it:
```bash
ssh ubuntu@indi-allsky.local 'cd ~/indi-allsky && setsid bash -c "
  export BUILD_INDI_SETTINGS=manual BUILD_INDI_CORE=true BUILD_INDI_3RDPARTY=true \
    INDI_CORE_TAG=v2.2.4.2 INDI_3RDPARTY_TAG=v2.2.4.1 BUILD_INDI_CAMERA_VENDOR=zwo \
    BUILD_INDI_OS_PACKAGE_UPGRADE=false OS_PACKAGE_UPGRADE=false RESTART_INDISERVER=false
  exec ./misc/build_indi.sh" > ~/build_indi.log 2>&1 < /dev/null &'
# watch: tail -F ~/build_indi.log  — done when it prints "Completed in <n>s"
```

Prereq check (build_indi.sh:616 aborts if any are installed):
`indi-full libindi-data libindi-dev libindi-plugins` must NOT be present — they
aren't after the failed §3 run.

### 3b. Re-run `setup.sh`  `[done 2026-08-29]`

Ran interactively (~20 min). Answered: Enter / Yes / Yes / **No** (OIDC).
Verified afterwards:
- `indiserver.service` + `gunicorn-indi-allsky.service` **active**; started via
  `.timer` units (both enabled → autostart at boot). `indi-allsky.service`
  inactive (expected — `INDIALLSKY_START=false`, no camera on the spare).
- `indiserver -v -p 7624 indi_simulator_telescope indi_asi_ccd` running.
- Web UI: `https://indi-allsky.local/` → 302 → `/indi-allsky/` 200 (self-signed).
- venv Python 3.12; DB `sqlite:////var/lib/indi-allsky/indi-allsky.sqlite`.
- GPIO modules in venv: `lgpio`, `rpi-lgpio` (RPi.GPIO swapped out), Blinka,
  gpiozero. Optional modules: `boto3`, `paramiko`, `pycurl`, `paho-mqtt`.
- Config dir `/etc/indi-allsky/` (`flask.json`, `indi-allsky.env`); LEDs disabled
  + systemd watchdog enabled by setup.sh.
- indi-allsky version `indi_v2026.08.01-217-g56910616`.

Paste the **full env block from §3 above**, then add:
```bash
export INDIALLSKY_INSTALL_INDI=false     # INDI is built from source — skip setup.sh's (broken) apt step
./setup.sh
```

Prompts remaining (env vars cover everything else; INDI version auto-detects as
2.2.4):
| Prompt | Answer |
|---|---|
| Welcome msgbox | Enter |
| Optional Python Modules? | **Yes** |
| GPIO Python Modules? | **Yes** — pulls `requirements_gpio.txt`, then on
  aarch64/24.04 swaps `RPi.GPIO` → `rpi.lgpio` (needed on modern Pi kernels) |
| Configure OIDC SSO? (`setup.sh:2574`, no env override) | **No** — local auth only |

> If `setup.sh` is ever run non-interactively (no TTY), whiptail fails silently
> and both module prompts default to **No**. To add them afterward:
> ```bash
> source ~/indi-allsky/virtualenv/indi-allsky/bin/activate
> pip3 install -r ~/indi-allsky/requirements/requirements_optional.txt
> pip3 install -r ~/indi-allsky/requirements/requirements_gpio.txt
> pip3 uninstall -y RPi.GPIO rpi.lgpio && pip3 install rpi.lgpio   # aarch64
> ```

Then enable + start:
```bash
loginctl enable-linger ubuntu
systemctl --user start indi-allsky
systemctl --user status indi-allsky indiserver gunicorn-indi-allsky
```

Services: `indi-allsky` (capture), `indiserver` (hardware),
`gunicorn-indi-allsky` (web, behind apache). Web UI: `https://indi-allsky.local/`
(self-signed cert warning expected).

---

## 4. Configuration  `[in progress 2026-08-29]`

**Decision (2026-08-29): start from the current defaults, don't port the old
v3.4 config.** The codebase has moved on too far — gain model, exposure handling,
transfer paths, ROIs all reworked. Set only what's needed to run + integrate,
then tune from real captures.

Config lives in the **SQLite DB**. CLI: `cd ~/indi-allsky && source
virtualenv/indi-allsky/bin/activate` then `python config.py dump > cfg.json` /
`python config.py load -c cfg.json`.

`old/indi-allsky/config.json` and §0 are kept **for reference only** — a
starting point when tuning (old rig ran night/moon/day gain 135/75/0, target
ADU 150, AUTO_WB 0.53/0.5/0.9, 60 s period, ADU_ROI `[475,275,575,375]`,
SQM_ROI `[350,200,700,450]`, meteor detection on).

### What to set now (web UI — `https://indi-allsky.local/`, `ennui2342` / the temporary password)

- [ ] **Change the web password** (User menu).
- [ ] **MQTT** (Config → MQTT) — user is doing this. Old target: host
      `192.168.0.8`, port `31883`, TLS off, base topic `indi-allsky`, QOS 0,
      no auth.
- [ ] **File transfer** (Config → File Transfer) — `pycurl_ftp` to `nas.local:21`
      user `allsky`, **new password (rotate — old one was committed to the
      repo)**. Old rig published flat to `/k8s/web-data/zephyr/indi-allsky`
      with `REMOTE_IMAGE_NAME=image-resize.{ext}` for the k8s "zephyr" website;
      confirm what that site expects before setting the new templated paths.
- [ ] **Camera / image orientation** — flip V/H depends on physical mount;
      set once the camera is on and you can see a frame (§5).
- [ ] Confirm location 52.2 / 0.11 and timezone Europe/London (seeded by setup.sh).

### Tune later (from performance, once running on the real rig)

Exposure period/max, gains, TARGET_ADU, ADU/SQM ROIs, WB, star-trail/keogram
params, retention, ffmpeg bitrate. Revisit against §0 as a sanity check.

### Save the result

```bash
tools/export-config.sh     # from the Mac: dump on the Pi, blank secrets, write pi-config/
git add pi-config && git commit -m "Pi config: <what changed>"
```
`pi-config/indi-allsky.json` is the tracked copy of the live config. Re-export
after every change (done since 2026-12-05).

> `/tmp/merge_cfg.py` + `/tmp/cfg_*.json` on the Pi from the abandoned
> port-the-old-config approach — can be deleted.

---

## 5. Camera, calibration & darks  `[warm set done 2026-11-18]`

- Needs the ASI camera physically connected (it's on the real rig). On the spare,
  indiserver loads `indi_asi_ccd` but no device enumerates.
- Once connected: check it in the web UI, set image flip V/H to match the mount.
- Dark-frame library — `darks/` in this repo (78 masters, 2022-07-06,
  gains 0/75/135, 1–60 s). Modern indi-allsky manages darks in its own DB via
  `darks.py` — **re-shoot** with the camera capped rather than import the old
  FITS.
- **Shot 2026-11-18** on the bench, lens covered, indi-allsky stopped
  (`systemctl --user stop indi-allsky`; indiserver left running; no sudo
  needed): `cd ~/indi-allsky && virtualenv/indi-allsky/bin/python darks.py
  sigmaclip` (log `~/darks-20261118.log`, ~20 min). It shot 1/5/10/15 s
  (to `CCD_EXPOSURE_MAX` = 15 s, 5 s steps) × gains 0/10/75/135, sensor
  33–35 °C → 16 masters in `/var/www/html/allsky/images/darks/` (DB table
  `darkframe`). **Leak check:** the 15 s masters match the 2022 ones
  (medians 56/91/160 vs 55/100/161 at gain 0/75/135). The top-right corner
  is brighter in both years by the same amount: that's amp glow, not a leak.
  indi-allsky matched darks straight away ("Matched dark", `calibrated=1`).
- **To do: a cold set.** The camera has no cooler. indi-allsky picks the
  dark with `temp >=` the sensor temperature, so on cold nights it will use
  these 34 °C darks, whose dark current is several times too high (it
  roughly halves every 6 °C), and hot pixels will be over-subtracted. Fix:
  with the lens capped somewhere cold (unheated shed overnight, or a capped
  cloudy night once installed), stop indi-allsky and run `darks.py
  tempsigmaclip`. It shoots a set at the start, then another every 5 °C the
  sensor cools, and runs until it's stopped (Ctrl-C/kill), then restart
  indi-allsky.

---

## 6. Peripherals  `[partly done]`

- `[done]` Onboard activity LEDs — disabled by `setup.sh`
  (`INDIALLSKY_DISABLE_LEDS=true`); the standalone `disable_leds.sh` is no longer
  needed.
- `[done 2026-10-25, bench-tested]` Dew heater — indi-allsky has native GPIO dew-heater device support
  (config → Dew Heater). Old wiring: **BCM 10** (`dewheater/*.py`, RPi.GPIO) or
  wiringpi pin 12. GPIO python modules (`rpi-lgpio`, Blinka) are installed.
  Configure in the UI rather than re-adding the standalone scripts.

  **Hardware: relay → PWM via Ciseco K018 FET Strip v1.1** (IRLI3705N,
  logic-level N-FET, low-side). The board is bare: no gate resistor, no
  pull-down. Pinout confirmed by continuity 2026-09-29. The FET is mounted
  face-up, legs pointing right, so top→bottom = **Source / Drain / Gate**.

  | Left 3-way terminal | Connects to | Wire to |
  |---|---|---|
  | top | right `+` (pass-through) | 12 V PSU + via **2–3 A fuse** |
  | middle | gate | GPIO10 (pin 19) via **220 Ω** inline |
  | bottom | source | 12 V PSU − (own wire, direct from the PSU terminal) |

  Right 2-way terminal `+`/`−` → heater (`−` = drain). The large `+`/`−` holes
  at the board edge are mounting holes, not terminals.

  - **10 kΩ between the middle and bottom screws** (gate pull-down). Mandatory:
    without it GPIO10 floats at boot and the heater runs full-on until
    indi-allsky loads.
  - The 220 Ω limits the gate-charge current spike (~130 nC gate) back into
    the GPIO pin.
  - Verify the source with a meter in diode mode: red on the bottom-left
    screw, black on right `−` → ~0.4–0.6 V (body diode); reversed → OL.
  - **No separate Pi GND wire.** The Pi runs off the same 12 V brick through a
    *non-isolated* buck, so its ground is already common with this board at the
    PSU − terminal. An extra Pi GND → board wire would give the pulsing heater
    current a second return path through the Pi's ground and the buck's ground
    lead. Only add one if the Pi is ever powered from a separate supply.
  - Star-ground: PSU − → buck −, and PSU − → this board's bottom terminal, as
    two separate wires joined only at the PSU. Fit **after** the power fix (§9)
    has been verified on its own.
  - indi-allsky config: dew heater = **Software PWM**, GPIO10, 100 Hz.

  **Dewpoint sensor: DHT22 (cased AM2302-style eBay unit)**, outside the
  dome via a 3-pin panel connector. Data on **physical pin 18 = BCM 24 =
  `D24`** in indi-allsky. VCC/GND come from the DS3231 RTC module's left-hand
  pass-through header, so they share the RTC's supply, which **must be
  3.3 V** (the DHT's data pull-up and the ZS-042's I²C pull-ups both go to that
  VCC, and the Pi's GPIO is not 5 V tolerant). Cased units normally include a
  ~5.1 kΩ data pull-up; check with the sensor unplugged by measuring VCC↔DATA
  (~4.7–10 kΩ = present; OL = add 4.7–10 kΩ DATA→3.3 V). Wiring done
  2026-10-25. Pull-up confirmed present (GPIO24 idles high against the Pi's
  internal pull-down).

  **Software — done 2026-10-25**

  - **indi-allsky's built-in DHT22 support does not work here.** It uses the
    userspace `adafruit_dht` library. On Ubuntu 24.04 / kernel 6.8, bitbang
    mode reports "sensor not found", and pulseio mode starts capturing ~24 bits
    late: the only valid bytes it gets are the reading's last two (temp low
    byte + checksum), so every frame fails its checksum. The sensor and wiring
    are fine.
  - **Fix: kernel `dht11` IIO driver** (handles DHT11/21/22 too) + a small
    custom indi-allsky sensor class, `kernel_temp_sensor_dht`
    (`indi_allsky/devices/sensors/tempSensorDhtKernel.py`). It reuses
    `TempSensorDht2x.update()` via an adapter over `/sys/bus/iio`, and finds the
    IIO device from `A_PIN_1` (`D24` → node `dht11@18`, 0x18 = 24), so the pin
    setting matters and must match the overlay. ~15 % of reads return EIO (the
    driver rejects a frame when IRQ latency drops an edge); the sensor loop
    keeps the previous value and logs one `SensorReadException` ERROR. That is
    expected, not a fault.
    - Lives on branch **`kernel-dht-sensor`** (commit **`45ff271f`**) in
      `~/indi-allsky` on the Pi, together with the v4l2m2m scaling choices
      (`489227cd`, §9). **An indi-allsky upgrade will drop both.** The
      v4l2m2m choices were merged upstream on 2026-12-20 (`5655e4e3`), so
      after upgrading to `main` at or after that commit only the DHT sensor
      needs carrying: `git cherry-pick 45ff271f` (or `git am` the patch in
      `upstream/`), then restart capture and gunicorn. On an older base, also
      cherry-pick `489227cd`. Release tag `indi_v2026.12.03` is older: it does
      not have #3340, #3349 or #3414.
    - Upstream: posted as
      [indi-allsky#3311](https://github.com/aaronwmorris/indi-allsky/issues/3311)
      (2026-10-25, text in `upstream/issue-kernel-dht.md`). A maintainer
      replied "could be a good addition" (2026-11-03), so a PR is welcome.
      Not opened yet: the user decides.
  - `/boot/firmware/config.txt` (backup `config.txt.bak-20261025`):
    ```
    dtparam=spi=off             # was on - GPIO10 is SPI0 MOSI = heater pin
    dtoverlay=dht11,gpiopin=24  # DHT22
    dtoverlay=i2c-rtc,ds3231    # RTC
    ```
    Comments in config.txt must be on their own line, not inline.
  - indi-allsky config (backup `~/cfg_backup_20261025_predew.json`):
    | Key | Value |
    |---|---|
    | `TEMP_SENSOR.A_CLASSNAME` | `kernel_temp_sensor_dht` |
    | `TEMP_SENSOR.A_LABEL` / `A_PIN_1` | `Outside (DHT22)` / `D24` (pin is informational — the overlay sets it) |
    | `TEMP_SENSOR.A_USER_VAR_SLOT` | `sensor_user_10` → slots **10 = temp, 11 = RH, 12 = dew point** |
    | `DEW_HEATER.CLASSNAME` | `gpiozero_dew_heater_software_pwm` (100 Hz) |
    | `DEW_HEATER.PIN_1` | `10` (BCM number, not `D10`, for this class) |
    | `DEW_HEATER.TEMP_USER_VAR_SLOT` / `DEWPOINT_USER_VAR_SLOT` | `sensor_user_10` / **`sensor_user_12`** (default `sensor_user_2` is wrong) |
    | `DEW_HEATER.THOLD_ENABLE` | `true` |
    | `DEW_HEATER.LEVEL_DEF` | **`0`** — default 100 runs the heater flat out whenever temp−dewpoint > 15 °C |
    | `DEW_HEATER.ENABLE_DAY` | `false` |
  - Threshold logic (temp − dew point): ≤5 °C → 100 %, ≤10 → 66 %, ≤15 → 33 %,
    else `LEVEL_DEF` (0). Off during the day.
  - **Heater element:** dew heater ring, **~100 Ω → ~1.4 W at 12 V, 0.12 A**.
    That's in the range the indi-allsky wiki recommends for a dome flange
    heater ("typically 1–2 Watts", General-Recommended-Settings). An earlier
    note here calling 5–10 W typical was wrong. A 15–30 Ω element would give 5–10 W, well within
    the FET and fuse limits. Total 12 V load is ~1 A, so the F3AL fuse is fine.
  - **Bench test passed 2026-10-25:** the meter across the heater stepped
    0 → ~4 → ~8 → ~12 V for 0/33/66/100 % duty, and the ring was warm to the
    touch after a few minutes at 100 %.
  - **Bench-testing the heater:** stop capture first (`systemctl --user stop
    indi-allsky`) so GPIO10 is free, then drive it with gpiozero
    `PWMOutputDevice(10, frequency=100)`. Within 2 min of boot,
    `indi-allsky.timer` will restart capture under you; it then logs
    `GPIO exception: 'GPIO busy'` and runs without the dew heater until
    restarted. After testing, `systemctl --user restart indi-allsky` and check
    the log for `Set dew heater state: 0%`.
  - Verified in indi-allsky: `[Outside (DHT22)] DHT - temp: 19.2c, humidity:
    54.2%`; dew heater initialised on GPIO10, 0 % in daytime.
  - **Home vs travelling:** at its permanent site the plan is to take
    temp/RH/dew point from the weather station over MQTT (indi-allsky's
    `mqtt_broker_sensor`), keeping the DHT22 for when the unit travels.
    **Switch with `~/sensor-source.sh weather` / `dht` / `status`** (copy of
    `tools/sensor-source.sh`; no sudo). Run `dht` before packing for travel and
    `weather` once back on the home network (it refuses if the broker is
    unreachable). Each switch dumps the old config to
    `~/cfg_backup_<time>_sensorsource.json` and restarts indi-allsky.
    - `weather`: sensor B = `mqtt_broker_sensor`, topics
      `weather/outTemp_C,weather/outHumidity,weather/dewpoint_C` (WeeWX on
      weatherstation.local, retained, every 5 min; see weewx RUNBOOK Step 3d) →
      slots `sensor_user_20/21/22`; heater temp/dew point = 20/22, fan = 20.
      `TEMP_SENSOR.MQTT_TLS` must be false (broker is plain 31883).
      The DHT (sensor A) is switched off: it's not fitted in the garden
      (removed 2026-11-20).
    - `dht`: sensor A = the DHT22 again (`kernel_temp_sensor_dht`, D24,
      `sensor_user_10`); sensor B removed; heater/fan back on 10/12. **Refit
      the DHT before running it.** It fails ~1 read in 7 (EIO); normal for it.
    - `healthcheck.sh` only checks the DHT when it's the heater's source.
    - **A save from the web UI config page writes back every field the page
      loaded,** so a config page opened before a script change (this script,
      `config.py load`) silently reverts it. Happened 2026-11-20 12:36: a
      stale page put the heater back on the DHT for 2 h. Reload the config
      page before editing; `healthcheck.sh` and the allsky-health line both
      report the heater source.
    - Failure modes: sensor values start at 0 after a restart until the first
      reading, and a dead source leaves the last value frozen, not 0. With
      retained topics the MQTT source fills in within seconds.

  **RTC (DS3231 / ZS-042)** — overlay above; detected as `rtc-ds1307 1-0068`
  (EEPROM at `0x57`). Arrived reading 2000-01-01; set from NTP 2026-10-25 with
  `sudo hwclock --systohc --utc` (needed `apt install util-linux-extra` for
  `hwclock`). Check: `sudo hwclock -r`. Coin cell: CR2032, metered 3.0 V
  (healthy) 2026-10-25. The ZS-042's LIR2032 charging circuit (diode + 200 Ω
  from VCC) is harmless here: at VCC = 3.3 V the diode leaves ~2.6–2.7 V, below
  the cell's 3.0 V, so no charge current flows. The usual "remove the diode"
  mod only matters if VCC is 5 V (which it must not be anyway).
  The DS3231's oscillator-stop flag (OSF, bit 7 of reg 0x0f) was set on arrival
  and was cleared manually after setting the time
  (`sudo i2cset -f -y 1 0x68 0x0f 0x08`). To verify the cell holds time: power
  off ≥5 min, boot, then within 11 min of NTP sync run `sudo hwclock -r` and
  `sudo i2cget -f -y 1 0x68 0x0f` — correct time + OSF clear = good.
  **Verified 2026-10-25:** after a full power-off, the kernel set the system
  clock from the RTC 3.8 s into boot, before NTP (`dmesg`: `rtc-ds1307
  1-0068: setting system clock to 2026-10-25T16:59:32 UTC`); correct to the
  second. OSF was set again, logged at boot as `rtc-ds1307 1-0068: SET TIME!`,
  most likely from a brief oscillator stop while the coin cell was out and the
  flaky DuPont was browning out the supply. No time was lost. Flag re-cleared;
  if `SET TIME!` reappears in `dmesg` with the cell fitted and power stable,
  suspect the cell or its holder.
- `[pending]` Weather-station text file — old install read
  `weatherstation/allsky.txt`; decide where that comes from now.

---

### AllSky hotspot (own Wi-Fi alongside the home Wi-Fi)  `[live 2026-11-20]`

Replaces the old allsky's RaspAP AP+client setup. `tools/allsky-ap-setup.sh`
(copy at `~/allsky-ap-setup.sh` on the Pi): `sudo ./allsky-ap-setup.sh install`
prompts for name (default AllSky) + password; `uninstall` reverses it;
`status` shows it. First install with a screen + keyboard or Ethernet attached.

- wlan0 (home Wi-Fi, netplan/networkd) is untouched apart from power save off.
  The hotspot is a virtual `ap0` on the same chip, run by hostapd from
  `allsky-ap.service`. One radio = one channel: `ap0` takes wlan0's channel at
  start; not on home Wi-Fi (travelling) = channel 6.
- `ap0` = 192.168.4.1/24; systemd-networkd's DHCP server gives phones
  .11-.50, no DNS/gateway, no forwarding, so it reaches the Pi only. Web UI:
  `http://192.168.4.1/indi-allsky/`. ufw allows 67/udp and 22,80,443/tcp on
  ap0 (comment `allsky-ap`). A udev rule keeps NetworkManager (installed,
  managing nothing) off ap0.
- `allsky-ap-watchdog.timer` (1 min) restarts it if hostapd died or the home
  Wi-Fi changed channel and stayed there for 2 checks. Logs:
  `journalctl -t allsky-ap`.
- **Roaming:** `epigone` is a mesh with several access points on different
  channels (seen: 11, 4, 10), and in the garden the Pi roams between them
  (signal -55 to -81 dBm). The hotspot has to follow each move. On
  2026-11-22 21:47 a roam started a restart loop: each hotspot restart
  dropped wlan0 for a few seconds, the start script took "no home link" to
  mean travelling and started on channel 6, which kept wlan0 off the home
  channel, so the watchdog restarted it again every minute. The Pi was mostly
  off the network and uploads failed. Fixed the same day: the start script waits up to 90 s for
  the home Wi-Fi before falling back, the watchdog ignores drops shorter than
  5 min and changes that last under 2 min, and it stops after 6 restarts an
  hour (logs "leaving the hotspot alone"). After editing the script:
  `sudo ~/allsky-ap-setup.sh update` (keeps the name + password).
- **Stuck-on-fallback probe (2026-12-16):** the chip can't run the hotspot and
  the client on different channels, so once the hotspot fell back to channel 6
  it could keep wlan0 off a home access point on 3 or 4 for good. Now, after
  5 min off the home Wi-Fi with the hotspot on the fallback channel, if a scan
  sees `epigone` (or sees nothing, then hourly) the watchdog stops the hotspot
  for up to 3 min, at most every 15 min. Travelling, `epigone` never shows.
- **Back to the same, or a better, access point (2026-12-17):** stopping `ap0`
  makes the brcmfmac driver drop wlan0 as well, and wpa_supplicant then ignores
  the access point it was on for 10 s+. So each time the hotspot followed the
  Pi to the lounge unit's channel, it threw the Pi off it and onto the weaker
  one, where it stayed (wpa_supplicant doesn't look for a better one while
  connected). The watchdog now clears that list and puts wlan0 back before
  restarting the hotspot. Every 15 min it also scans, and moves to a 2.4 GHz
  access point at least 8 dB stronger on two checks (at most hourly; not while
  a phone is on the hotspot; not for 6 h to one that refused).
- **Access points:** lounge `d4:d6:df:7f:fa:9e` = 192.168.0.51 (TL-WPA4220, the
  best one for the Pi, about -60 dBm, 1.4 MB/s uploads); `98:25:4a:0f:d0:86` =
  192.168.0.52 (about -70 dBm, 0.4 MB/s); `c0:06:c3:f9:47:8a` = 192.168.0.50,
  also the DHCP server.
- **Uplink check (2026-12-16):** `epigone` is three access points (workshop,
  lounge, upstairs) linked by powerline; one can lose its backhaul and keep
  the Pi associated with no traffic (06:01-09:40 that day). Each minute the
  watchdog pings the router over wlan0: 5 min of failures -> `wpa_cli
  reassociate`; still failing 10 min later -> `bssid_ignore` that access point
  for an hour and reassociate; at most 4 kicks an hour. Logs `journalctl -t
  allsky-uplink`. Runs even with the hotspot disabled.
 avahi renamed itself `indi-allsky-2.local`, then `-3`, after
  "Host name conflict" during the 2026-11-22 network flapping (it was also
  announcing the hotspot's 192.168.4.1 on ap0). Fixed by restricting it to
  wlan0: `allow-interfaces=wlan0` in `/etc/avahi/avahi-daemon.conf`, then
  `sudo systemctl restart avahi-daemon`. If `indi-allsky.local` stops
  answering, use 192.168.0.121 and check `journalctl -u avahi-daemon | grep
  'Host name is'`; the health check reports a renamed host.
- Home Wi-Fi on a 5 GHz radar (DFS) channel 52-144: the hotspot can't share it
  and stays off until the router moves.
- Known risk: AP+client on this chip (BCM43455) can crash the Wi-Fi firmware,
  dropping the home connection too. `tools/healthcheck.sh` reports brcmfmac
  errors (baseline 0 before the hotspot) and hotspot restarts. If it proves
  flaky: `uninstall`, or switch to hotspot-only-when-away.
- Idle (no phone connected) it costs only beacons (~1-2 % airtime).
- Secrets: `/etc/allsky-ap/ap.env` (root 600) holds the password.
- Installed 2026-11-20 14:45: SSID `allsky`, home Wi-Fi `epigone` on 2.4 GHz
  channel 10, so the hotspot is on 10 too. 0 brcmfmac errors after install.

### Remote logs + alerts (cluster Loki)  `[live 2026-11-20]`

Pi rsyslog → `192.168.0.8:30514` (Alloy `monitoring/syslog-receiver`) → Loki,
31 days. File: `/etc/rsyslog.d/05-remote-loki.conf` (source
`tools/rsyslog-05-remote-loki.conf`; must sort before `10-indi-allsky.conf`).
Memory queue only, drops when the cluster is unreachable.

- Grafana Explore → Loki: `{host="indi-allsky"}`; labels `app` (indi-allsky,
  indiserver, indi-allsky-web, indi-allsky-upgrade, kernel, else the program
  name, e.g. hostapd, allsky-ap), `facility`, `severity`.
- Alerts (k8s `monitoring/loki-rules-allsky.yaml`, all `namespace=allsky`,
  warning → tm !2 + Discord). Since 2026-12-16 (k8s b03b137, tm d1b63243):
  - **AllskyHealthLogMissing is the one "Pi off the network" alert** (Pi down,
    bad link, or the health timer stopped): fires once 2 of the last hour's ~10
    health lines are missing, clears only after 9 are back (~50 min of steady
    reporting), so a flaky link is one alert, not a flap.
  - AllskyNoFrames = a capture fault on a Pi that is still reporting (camera
    off USB, capture hung): no frame for 15 min.
  - AllskyUploadsFailing (>3 upload failures / 5 min, held 15 min) and
    AllskyTraceback.
  - NoFrames, UploadsFailing and Traceback are held back while the health line
    is unsteady (<9 an hour), as they'd only be HealthLogMissing's knock-ons.
  - AllskyUndervoltage, plus the health-line and log rules (SoC hot, throttled,
    disk, DHT, encode, camera dropped, hotspot, Wi-Fi driver, rebooted...): the
    full list is in the k8s file.
- **Before travelling / a deliberate long shutdown, silence them** (all of
  `namespace=allsky`, or just AllskyHealthLogMissing, which is the one that
  fires when the Pi is off):
  `kubectl exec -n monitoring alertmanager-kube-prometheus-stack-alertmanager-0
  -c alertmanager -- amtool --alertmanager.url=http://localhost:9093 silence add
  namespace=allsky --duration=14d --comment=travelling` (or the Alertmanager UI,
  matcher `namespace="allsky"`). Silenced alerts reach neither Discord nor tm.
  A shutdown under ~10 min doesn't need it.
- Health line: `~/allsky-health-log.sh` (source `tools/allsky-health-log.sh`),
  user timer `allsky-health-log.timer`, every 5 min, no sudo. Logs one logfmt
  line under tag `allsky-health` (uptime, SoC temp, throttle bits, disk, DHT
  ok/err, heater source, oldest ffmpeg, hotspot state) for the measurement
  alerts. Run it by hand to see the line. More rules on it plus the watchdog,
  kernel and capture logs: k8s tm 034f40c5 (14 rules to match healthcheck.sh).

## 7. Cutover to production rig  `[in progress 2026-08-29]`

Card moved from spare → real rig with the ASI camera attached.

### First boot in the rig  `[done 2026-08-29]`
- `[done]` On the network at `192.168.0.121` (still WiFi/`wlan0`, DHCP),
  `indi-allsky.local` resolves. SSH host key unchanged.
- `[done]` All 3 user services active.
- `[done]` Camera enumerates: **`ZWO CCD ASI224MC`**, connected, `indi_asi_ccd`
  driver 2.7. (1304×976 sensor — matches the old astride window centre 652,488.)
- `[done]` Capturing: 15 s cadence, ~3.6 s exposures gain 75 (moon up →
  moonmode), sensor ~28 °C. SQM computed, ~14 stars detected, ADU ~83/255,
  images + thumbnails + panorama + keogram written, added to DB. `latest.jpg`
  updating. Exposure state OK.

Benign warnings in `/var/log/indi-allsky/indi-allsky.log`:
- `Dark not found …` every frame — expected until darks are shot (§7 config).
- `Satellite data not found: ISS/HST/CSS` — TLE data not loaded; cosmetic
  overlay feature. Load via web UI (Admin → satellite/TLE) or disable it.

### Issues found to fix in the web UI
- **MQTT not working**: `ENABLE=False` (never ticked), `PORT=38883` (broker is
  on **31883** — TCP-confirmed open), `USERNAME=indi-allsky` (old broker had no
  auth — clear it unless auth was added). Fix: enable, port 31883, blank
  username, save.

### Finish config (deferred from §4, now that the camera is live)
- [ ] Change the web password.
- [ ] Image flip V/H to match the mount.
- `[done 2026-08-30]` **Image circle** — lens reseated → near-centred; measured
  with the web UI's built-in tool: **diameter 937, offset x +4, y +55**. Applied
  (see §8): `LENS_IMAGE_CIRCLE=937`, `LENS_OFFSET_X=4`, `LENS_OFFSET_Y=55`, and
  the same 937 into `FISH2PANO.DIAMETER`, `IMAGE_CIRCLE_MASK.DIAMETER`,
  `STARTRAILS.IMAGE_CIRCLE_MASK_DIAMETER`, `TIMELAPSE.IMAGE_CIRCLE` (all had been
  the bogus default 3000/2000). `LENS_OFFSET_X/Y` is the single source of truth
  for centering — `FISH2PANO`/`IMAGE_CIRCLE_MASK` read it, their own `OFFSET_*`
  fields are unused. Panorama JPEG dropped 320 KB → 103 KB (was unwrapping a
  mostly-black 3000 px circle).
- [ ] File transfer to `nas.local` — **new/rotated password**; verify an upload
      lands where the "zephyr" website expects it.
- [ ] Re-shoot dark frames (`darks.py`), camera capped.
- [ ] Tune exposure/gain/ROIs from real captures (§0 as baseline).
- [ ] Storage limits — see §8.

### Before calling it done
- [ ] `sudo rm /etc/sudoers.d/90-ubuntu-nopasswd` — remove the staging NOPASSWD
      sudo drop-in. **Replace it with the narrow rule in §9 first**, or the
      camera watchdog silently stops being able to recover the camera.
- [ ] `python config.py dump` → scrub secrets → commit to this repo, replacing
      `old/indi-allsky/config.json`.
- [ ] Card is only **29 GB** — fine to run, but a bigger card gives more
      timelapse/video history. Re-image via this runbook onto a ≥64 GB card when
      convenient.
- [ ] Optional: `rm -rf ~/Projects` on the rig reclaims **1.2 GB** (the INDI
      source-build tree; INDI is already installed to `/usr/local`). Keep it if
      you'd rather have fast INDI rebuilds.

---

### Pi DNS: `/etc/hosts` pin for the cluster  `[done 2026-11-20]`

`/etc/hosts` on the Pi has `192.168.0.8 allsky.k8s.ecafe.org`. Without it,
SyncAPI depends on which DNS server systemd-resolved happens to be using:
8.8.8.8/1.1.1.1 resolve the public `*.k8s.ecafe.org` wildcard to 192.168.0.8,
but the router's DNS (advertised over IPv6 RA) drops answers that point at
private addresses (DNS-rebind protection) and returns nothing. resolved
switched to the router at 01:10 on 2026-11-20 and every upload failed until
the pin went in; indi-allsky does not retry failed uploads, so that day's
bench media never reached the cluster (accepted). The pin also keeps uploads
working if the internet link is down. If the cluster's ingress IP ever changes,
update it here too. Anything else on the Pi that uses a `*.k8s.ecafe.org`
name needs the same treatment (MQTT uses the IP, so it's unaffected).

**Put it in the cloud-init template, not just `/etc/hosts`.** The Pi Imager's
`/boot/firmware/user-data` sets `manage_etc_hosts: true`, so cloud-init
regenerates `/etc/hosts` from `/etc/cloud/templates/hosts.debian.tmpl` on every
boot. A pin added only to `/etc/hosts` was wiped at the 15:19 garden boot on
2026-11-20, and uploads failed again until ~midnight (AllskyUploadsFailing
fired; ~1100 failures, those uploads lost). The persistent fix:

```bash
echo '192.168.0.8 allsky.k8s.ecafe.org' | sudo tee -a /etc/cloud/templates/hosts.debian.tmpl /etc/hosts
```

`tools/healthcheck.sh` reports a problem if the pin is missing.

### Image tuning (garden, from 2026-11-22)  `[in progress]`

Change one thing per night and compare the moonless-dark hours (ADU vs the
75 target, star count) in the `image` table.

How the pieces work (checked in the code, v2026-11):
- `exposure_basic`: fixed gain per mode (night 135, moon 75, day 0);
  auto-exposure only lengthens exposure up to `CCD_EXPOSURE_MAX` to reach
  `TARGET_ADU`. `EXPOSURE_PERIOD` (15 s) is the minimum interval: a longer
  exposure just starts the next frame as soon as the camera is free, so
  cadence is 15 s when bright and stretches only when needed.
- Darks match on gain >= and exposure >= the frame's, so a frame longer than
  the longest dark gets no dark subtraction ("Dark not found" in the log).
  `darks.py` covers exposures up to `CCD_EXPOSURE_MAX`; rerun it after
  raising the max (lens covered; `-g 75 135` limits it to night/moon gains).
- Star trailing at 1.55 mm / 3.75 um pixels: ~8.3 arcmin/px, so ~0.9 px in
  30 s and ~1.8 px in 60 s near the celestial equator.

Log:
- Baseline (11-20..22, max 15 s, gain 135): moonless dark ADU 13-15 (pinned at
  15 s), 2-5 stars detected; moon-mode nights 4-14 stars. Underexposed.
- 2026-11-22 22:31: `CCD_EXPOSURE_MAX` 15 -> 60, `DETECT_METEORS` on
  (backup `~/cfg_backup_20261122_223124_exp60_meteors.json`). No darks
  beyond 15 s yet. Moon ~90 %, up most of the night.
- 2026-11-22 23:03: `DETECT_MASK` set (below; backup
  `~/cfg_backup_20261122_230243_detectmask.json`). ADU is now the mean over
  the whole open sky instead of the 200x200 `ADU_ROI` box, so it includes
  the Moon and its glow when they're up.
- 2026-11-23 12:15: gains moon mode 75 -> 110, night 135 -> 200 (backup
  `~/cfg_backup_20261123_pregain.json`). On 11-22/23, from 03:30 with the Moon
  low (17 -> 7 deg) the exposure sat at the 57.7-60 s cap with ADU 59 -> 48
  against target 75, so the fixed gain was too low; moonless sky will be
  darker still. Kept `exposure_basic` (fixed gains) rather than the
  exposure-priority auto-gain mode, for stable frames for the meteor scorer.
  Needs darks at gains 110 and 200 up to 60 s.
- 2026-11-23 12:24: dew heater thresholds HIGH/MED/LOW 10/14/15 -> 3/5/7 C
  above dew point, levels 100/66/33 (was 100/66/66) (backup
  `~/cfg_backup_20261123_predew2.json`). It ran at 100 % all night on
  11-22/23 (ambient 0-6 C, dew point -4..+1.5 C) and held the sensor at
  31-36 C, ~30 C above ambient: far more dark current and hot pixels in 60 s
  frames, and no darks match that warm at long exposures (every 57-60 s frame
  logged "Dark not found"). Check the dawn frames for dew/frost and raise
  the thresholds a couple of degrees if any appears. Then take darks at the
  new night temperature.
- 2026-11-30 review of night 11-29/30 (first clear spell at the new
  settings), no changes made:
  - Exposure: dark sky (Moon down, 17:30-21:40) reached ADU 65-81 at gain
    200 in 22.7-24.7 s, so frames are no longer capped at 60 s. Target 75
    left as is.
  - Moon mode: flagged at 21:43, but the gain stayed 200 until 00:46.
    `exposure_basic` applies the mode's gain only when the exposure is
    recalculated, which needs ADU outside 75 +/- 10.
  - Dew heater: stepped 0 -> 33 (18:30) -> 66 (21:30) -> 100 % (02:00) as the
    gap to the dew point closed from 7 to 2.8 C. Sensor 19 -> 37 C. Dawn
    frames sharp, no dew.
  - Darks: still "Dark not found" all night. Needed: gain 200 to ~30 s,
    gain 110 to 60 s, sensor up to ~40 C.
  - Star colour (raw FITS 19:16 and 20:16, about 100 stars in the inner
    sky): R/G 0.86, B/G 1.1. Neutral stars need night WBR ~1.15, WBB
    ~0.9. The sky background then comes out slightly warm (light
    pollution). The grey card in daylight (11-23, JPEG; gamma is 1.0, so
    linear) gave R/G 1.21, so day needs WBR_DAY ~0.83. Day and night need
    opposite red corrections. One cause may be that the card reflects more
    near-IR than visible light.
  - Moon-mode gain lag, cause: `exposureBase.recalculate_exposure()` returns
    early while ADU is inside the target band, so the new gain limits never
    clamp the current gain. Possible carried patch: when the current gain is
    outside [gain_min, gain_max], clamp it and rescale the exposure.
- 2026-11-30 20:20: white balance WBR 1.15 / WBB 0.90 (night), WBR_DAY 0.83
  (backup `~/cfg_backup_20261130_prewb.json`). Check star colours on the
  next clear night.
- 2026-11-30 lens geometry solved from raw FITS 11-29 19:16 and 20:16, using
  VirtualSky's equisolid projection (`lens_solver/projection.py`). 28
  catalogue stars per frame, rms 2 px, max 4 px:
  LENS_AZIMUTH 5.3, IMAGE_CIRCLE_DIAMETER 965, OFFSET_X 42, OFFSET_Y 69.
  The old config (0 / 937 / 0 / 40) was off by about 56 px. Applied
  2026-11-30 21:20 to the Pi (VIRTUALSKY and the LENS_* copies; backup
  `~/cfg_backup_20261130_prelens.json`) and to `meteors-deploy/meteors.json`
  (cluster ConfigMap: tm d8a9840b). The built-in solver refuses these frames: its detector finds only 20-25
  stars in the JPEG under the town's sky glow. Scripts in `lens/`: `skyfit.py` (detection),
  `skyfit3.py` (fit), with fixed sources removed by comparing two frames an
  hour apart.
- FITS: saved hourly, kept 1 day on the Pi only. SyncAPI has no FITS/raw
  upload (`miscUpload.py` syncs images, panoramas, videos, keograms,
  startrails, thumbnails), so none reach the cluster.
- 2026-12-04 14:35: overlay label `Dew heater {sensor_user_1:0.0f}%` added
  under the camera temperature, top left (user sensor slot 1 is
  `SENSOR_USER_DEW_HEATER_LEVEL`; the built-in `{dew_heater_status}` only
  gives On/Off). Backup `~/cfg_backup_20261204_1434_predew.json`.
- 2026-12-15 recheck after the white-balance change (tm 3ddcb235):
  - Meteor scorer colour rules kept (COLOUR_VAR_MIN 0.15, COLOUR_FLIPS_MIN
    5). Since the change, aircraft swap red/green more (47 % with 5+ flips,
    was 15 %); meteors and possibles 0-2 flips; satellites 0-4 bar one
    glinting LARES pass (6). Median streak colour (B,G,R) 0.31/0.33/0.36 ->
    0.24/0.33/0.43. Clear-ish nights since the change: only 12-07 and 12-11.
  - Lens: VIRTUALSKY and LENS_* on the Pi hold the solved values, and the
    scorer's satellite veto matches predicted tracks to 0.25-0.75 deg.
  - Star colour: not settled. Raw FITS 12-14 19:54, 20:54, 21:54 (hazy,
    45-117 moving stars per frame) gave R/G 0.94-1.07, B/G 0.68-0.71,
    i.e. B/G ~0.63 after WBB 0.90, not neutral, and unlike 11-29's B/G 1.1.
    Sunlit satellites also went warm (R/G 1.06 -> 1.12, B/G 0.94 -> 0.85).
    Recheck on raw FITS from a properly clear night before touching WBB;
    FITS are kept one day, so copy them the morning after.
- 2026-12-22 star colour settled, white balance kept at WBR 1.15 / WBB 0.90
  (tm b6817a05). The 12-14 B/G of ~0.63 doesn't hold up, so don't lower or
  raise WBB because of it:
  - A star is about one pixel wide, so in a single frame its colour depends on
    the Bayer pixel it lands on (Algieba: R/G 0.33 in one FITS, 0.74 in the
    next). Blind detections in a few FITS are also largely not stars: on
    12-22 they gave B/G 0.7-0.9 where catalogue stars in the same four FITS
    gave 1.17 +/- 0.07 (JPEGs of the same exposures: 1.10 +/- 0.08).
  - Method now: `lens/starcolour.py`, catalogue stars only, flux summed over
    ~100 JPEGs a night (the night processing is linear). Raw values, white
    balance divided out:

    | Night | R/G at B-V 0 / 0.3 / 0.65 / 1.0 | B/G at the same | Stars |
    |---|---|---|---|
    | 11-29 (before) | 0.93 / 0.98 / 1.05 / 1.12 | 1.34 / 1.26 / 1.16 / 1.07 | 31 |
    | 12-11 | 0.88 / 0.94 / 1.02 / 1.11 | 1.32 / 1.23 / 1.12 / 1.03 | 48 |
    | 12-22 (Moon) | 0.91 / 0.99 / 1.09 / 1.20 | 1.34 / 1.20 / 1.07 / 0.94 | 22 |

  - With the white balance on, B/G is about 1.2 for white stars, 1.1 at B-V
    0.3 and 1.0 for sun-like ones; R/G 1.0-1.05, 1.1 and 1.2. Red and blue
    balance at B-V ~0.3, so white stars look bluish and sun-like ones warm.
    The scorer's colour thresholds stay as they were.

### Detection mask (`DETECT_MASK`)  `[live 2026-11-22 23:03]`

`/home/ubuntu/allsky-mask/detect_mask.png` (1304x976, white = open sky, raw
sensor orientation: the Pi's frames are displayed rotated 180 degrees). Used by
auto-exposure ADU (replacing `ADU_ROI`), SQM, star and meteor detection, star
trails and stretch. Covers ~70 % of the sky above 10 deg altitude: excludes the
house (NE), the trees to the S/SW with a 12 px margin (bare branches move in
the wind and would trigger meteor detections), the lens rim and below 10 deg.

Built by `tools/make-detect-mask.py` (copy `~/make-detect-mask.py`) from two
pinned frames in `~/allsky-mask/`: `ref_moonlit_20261122_2301.png` (a
`mask_base.png` under bright moonlit cloud: indi-allsky rewrites
`images/mask_base.png` whenever its workers restart, e.g. on every web config
save, so pin the one used) and `day_20261122_1130.jpg`:

```bash
M=~/allsky-mask; python3 ~/make-detect-mask.py $M/ref_moonlit_20261122_2301.png \
  $M/detect_mask.png --day $M/day_20261122_1130.jpg --local-ratio 0.5 \
  --preview $M/detect_mask_preview.jpg
```

If the camera is moved or turned, fit the lens to stars on a clear night
(`fit_lens` in `lens/starcolour.py`), then move the mask through the sky:

```bash
tools/move-detect-mask.py detect_mask_20261122.png detect_mask.png \
  --old 5.3,965,42,69 --new 356.5,963,33,62     # azimuth, diameter, offset x, y
```

That made the live mask (`detect_mask_20261222.png`) from the 2026-11-22 one
after the 2026-12-16 turn. Against daytime frames before and after the turn,
the house and trees land within 3 px. Turning the mask about the lens
centre (`detect_mask_20261216_rot.png`, live 12-16 to 12-22) left the house
side 14-20 px out, because the turn also tilted the lens. Rebuild from new frames only if the
surroundings change: the branches have been bare since the 2026-11 leaf fall,
so expect to in summer. (The geometry constants at the top of
`make-detect-mask.py` are still the 2026-08 ones.)

### Meteor scorer  `[cluster CronJob requested 2026-11-23, tm a2316080]`

Production home is the cluster: a CronJob every 10 min in namespace `allsky`
runs `ghcr.io/ennui2342/allsky-meteors` against the SyncAPI receiver (frames
there are byte-identical to the Pi's, synced within one frame, kept 30 days,
so nights can be rescored for a month). Code: `meteors/` =
github.com/ennui2342/allsky-meteors (public, MIT; push to main builds a
versioned image). Site config and mask for its ConfigMap:
`meteors-deploy/meteors.json` + `detect_mask.png` (rebuild the latter with
the Detection mask procedure above, then update the ConfigMap via a k8s
task). Not installed as a Pi timer; for travel it can run on the Pi too
(below, or `install.sh install`).

On the Pi, `~/allsky-meteors-src/` (deploy with scp, below) runs with
indi-allsky's own Python; results go to `~/allsky-meteors/meteors.sqlite`,
with crops and marked frames under `~/allsky-meteors/YYYY-MM-DD/`.

```bash
cd ~/allsky-meteors-src; PY=~/indi-allsky/virtualenv/indi-allsky/bin/python
$PY -m allsky_meteors.scorer night 2026-11-20 --force   # one night (dayDate), ~25 min
$PY -m allsky_meteors.scorer report 2026-11-20
$PY -m allsky_meteors.scorer inject 2026-11-20 --n 240 --verbose   # recall test
./install.sh install        # 10-min user timer (NOT yet installed)
```

Deploy from the Mac: `scp -r meteors/allsky_meteors meteors/data
meteors/install.sh ubuntu@indi-allsky.local:allsky-meteors-src/`.

How it decides, in order: a streak of new light (frame minus the brighter of
its scaled neighbours) that continues into a neighbouring frame is `moving`
(satellite/aircraft); a parallel companion, strobe beads, red/green colour,
ripple or dashes is `aircraft`; sky changing around it (>= 10 % of a 25 px
box, the streak's own glow excluded) or glow beside the line is `cloud`; a
TLE match is `satellite`; the rest are scored 0-100 (taper, thinness, SNR,
shower radiant; minus ripple, dashes, side glow, breaks, width, Moon, within
20 px of the mask edge) into `meteor` (>= 65), `possible` (>= 45) or `junk`.
A meteor is demoted to possible in twilight (sun above -12 deg) or if it
neither fades nor varies along its trail (taper < 0.5 and cv < 0.25). After
each run, a meteor/possible that lines up with a streak in another frame
within 40 s (15 deg, 10 px, 300 px) becomes `moving`: one object crossing
frames with gaps, e.g. 6 s exposures every 15 s at dusk.

The goal is precision: surface good-looking meteors only; a doubtful or ugly
one lost is no loss (user, 2026-11-23). Verdicts are kept in
`meteors/data/labels.csv` (keyed by frame time and end points, since
detection ids change on every rerun).

Results so far (labels from the user's review of night 2026-11-20):

- 2026-11-20 (clear, Moon): 1 meteor (the real one, 04:31:52, conf 80), 6
  possible, 198 moving, 32 aircraft, 12 cloud, 7 junk.
- 2026-11-21 (moonlit cloud): 0 meteor, 2 possible, 2147 cloud, 342
  aircraft, 866 moving; before the local-activity cloud rule it called 227
  cloud wisps meteors.
- 2026-11-22 (after the gates above): 2 meteor -> 1 after the even-brightness
  rule (18:27:46, labelled good), 4 possible; 16 candidates before the gates.
  Nights 20/21 rerun: 1 meteor + 1 possible / nothing.
- Injection with all gates (2026-11-23, real profiles, 180 meteors, 2026-11-20
  frames): 155 found, 68 meteor, 62 possible, 13 vetoed.
- Injection before the gates, real meteor profiles, same frames: 155
  found, 99 classed meteor, 42 possible, 12 wrongly vetoed (6 continuation, 4
  cloud, 2 beads). Synthetic shapes on the same frames: 158 / 110 / 37 / 11.
  On the cloudy 2026-11-21: 77 of 180 meteor or possible; most losses are
  busy-sky skips and meteors injected into moving cloud. Injected satellites
  are never classed meteor.

NightSkyUCP check (`meteors/tools/nsucp_eval.py`, 10k meteors + 10k hard
non-meteors from AllSky7 video cameras, sum images; single-frame rules only):

- 46 % of the real meteors are found at all: a third are shorter than the
  20 px (~2.8 deg) minimum, about our sky scale, so short meteors are missed
  here too.
- The cloud rules rejected none of the 4566 meteors found; they caught 889
  non-meteors. The bead/ripple rules rejected 32 % of meteors, but their sum
  images are dotted (one dot per video frame), which our long exposures
  aren't, so that doesn't carry over.
- Real meteors taper much less than the old synthetic shape: their ends sit at
  ~20-40 % of peak (synthetic 4-7 %), peak about 2/3 along. Their profiles are
  now the injection default (`meteors/data/nsucp_profiles.npy`, CC BY-NC-SA).
- GMN's RMS CNN (`hyper_model.tflite`) as a second opinion: among streaks the
  rules call meteor, requiring GMN > 0.8 keeps 82 % of real meteors and drops
  the false ones from 546 to ~115 (balanced-set precision 78 -> 93 %). On our
  night 20 it gave the real meteor 0.99 and only one other streak > 0.9.
  Needs a TFLite runtime on the Pi (`ai-edge-litert`, own venv) — not
  installed.

Next: install the timer; publish meteor/possible to MQTT/HA/Discord and the
zephyr page; collect labels for a classifier; GMN score as a feature.

## 8. Storage on the 29 GB card  `[applied 2026-08-30]`

Long-term archive will move to the homelab cluster via **SyncAPI** (`SYNCAPI`
config block, currently disabled — `BASEURL` still `example.com`). Until then,
local retention must be bounded so the card can't fill (indi-allsky only *warns*
at `HEALTHCHECK.DISK_USAGE` — **no hard capture stop** — and `_expireData` runs
only at the dusk & dawn transitions, so usage grows between them).

### Measured (2026-08-30, ASI224MC, 15 s cadence, night)
- Stills (exposure JPEG ~255 KB + thumb, panorama every 2nd frame ~320 KB +
  thumb): **~100 MB/hr ≈ 2.3 GB/day**.
- Timelapse videos (night + day + startrail, `TIMELAPSE_SKIP_FRAMES=4`): est.
  ~250 MB/day. Keograms/startrails ~15 MB/day. DB ~5 MB/day.
- **Total ≈ 2.6 GB/day**, ~90 % of it stills.
- `IMAGE_SAVE_FITS=true` but **no FITS actually written** to disk — leave watching;
  set false anyway.

### Budget
Free now ≈ 18 GB; +1.2 GB from `rm -rf ~/Projects`; keep ~3 GB buffer →
**~16 GB usable**. Current `IMAGE_EXPIRE_DAYS=10` alone wants 23 GB → card fills
in ~7 days.

### Settings applied 2026-08-30 (peak ≈ 13 GB)

Via `config.py load --config … --force` (full-dump + edits; backup at
`/tmp/cfg_backup_20260830_0009.json`), then `systemctl --user restart
indi-allsky` — verified capture resumed, images flowing.

| Key | Was | Now | Why |
|---|---|---|---|
| `IMAGE_EXPIRE_DAYS` | 10 | **3** | 3 × 2.3 ≈ 7 GB of stills |
| `IMAGE_FITS_EXPIRE_DAYS` | 10 | **1** | nothing written, safety |
| `IMAGE_RAW_EXPIRE_DAYS` | 10 | **1** | raw export off anyway |
| `IMAGE_SAVE_FITS` | true | **false** | belt-and-braces |
| `TIMELAPSE_EXPIRE_DAYS` | 365 | **14** | ~3.5 GB of video; keeper artefact → push to cluster |
| `HEALTHCHECK.DISK_USAGE` | 90 | **80** | earlier warning (log + MQTT) |

Backlog from the old 10-day retention clears at the next dusk/dawn transition
(`_expireData`). Current usage 9.6 GB — not near full.

### Bigger levers if more headroom / history is wanted (exposure tuning — deferred)
- `EXPOSURE_PERIOD` 15 → 30 s: halves stills to ~1.2 GB/day (→ `IMAGE_EXPIRE_DAYS`
  could go to 5–6 for the same footprint).
- `EXPOSURE_PERIOD_DAY` 15 → 60 s: cuts the daytime half of stills by ~75 %.
- `FISH2PANO.ENABLE` → false: drops ~35 % of still bytes if the 360° panorama
  isn't used.

### When SyncAPI is live
Point `SYNCAPI.BASEURL`/creds at the cluster; then local retention can drop
further (`IMAGE_EXPIRE_DAYS` 1–2) since the archive lives remotely.

---

## 9. Camera drops off USB  `[mitigated 2026-09-27]`

### Symptom
Images stop. Camera vanishes from `lsusb` entirely. indi-allsky then crash-loops
forever: `Error connecting to the CCD (ASI_ERROR_INVALID_ID)` →
`TimeOutException: Timeout finding control CCD_EXPOSURE` → restart → repeat
(2615 restarts / 17 MB of log in one day). The INDI *driver* still advertises
"ZWO CCD ASI224MC" because it's configured — that is not evidence the camera is
present. **Check `lsusb` for `03c3:224a`, not the INDI device list.**

### Recovery — no reboot needed
A USB hub rebind re-enumerates the camera:
```bash
systemctl --user stop indi-allsky.service
echo 1-1 | sudo tee /sys/bus/usb/drivers/usb/unbind
sleep 3
echo 1-1 | sudo tee /sys/bus/usb/drivers/usb/bind
sleep 8
lsusb | grep 03c3:224a          # should reappear
systemctl --user restart indiserver.service   # it holds a stale handle
systemctl --user start indi-allsky.service
```
(`1-1` = the Pi 4's internal VL805 hub; the camera sits at `1-1.1` on **bus 001,
a USB2 port**.)

**Automated:** `~/usb-camera-watchdog.sh` + `usb-camera-watchdog.timer` (user
units, every 5 min) do exactly this whenever `03c3:224a` is missing, and log to
syslog under tag `usb-camera-watchdog`. Silent when the camera is present — no
log output is the healthy state.

Verified 2026-09-27: enabled + active, firing on schedule, and all three
privileged steps work from inside the systemd user context (`sudo` with no TTY,
write access to the `unbind`/`bind` sysfs nodes, and `systemctl --user`).

> Checking it: `systemctl --user list-timers` shows a blank `NEXT`/`LEFT` for
> this timer — that column is for *calendar* elapses and this timer is
> monotonic-only. Use `systemctl --user status usb-camera-watchdog.timer` and
> read the `Trigger:` line instead.

> **Dependency:** it needs the `/etc/sudoers.d/90-ubuntu-nopasswd` drop-in that
> §7 says to remove at cutover. Removing it breaks the watchdog *silently*.
> Replace rather than delete:
> ```
> ubuntu ALL=(root) NOPASSWD: /usr/bin/tee /sys/bus/usb/drivers/usb/unbind, /usr/bin/tee /sys/bus/usb/drivers/usb/bind
> ```

### Diagnosis notes
- **`reset high-speed USB device` every exposure is NORMAL** — do not chase it.
  Confirmed on a healthy running system here (one reset per 15 s exposure while
  capture was perfect), and widely reported for `indi_asi_ccd`
  ([indi#950](https://github.com/indilib/indi/issues/950),
  [indi#2361](https://github.com/indilib/indi/issues/2361)). Reported as a
  deliberate SDK recovery mechanism, though that is not confirmed at source.
- **The disconnect is a known upstream bug**:
  [indi#2361](https://github.com/indilib/indi/issues/2361) (Apr 2026) reports
  both of our exact symptoms — resets every exposure, and the camera ceasing to
  download "after hours to days", needing a power cycle — across multiple ASI
  models on every RPi board.
- **Undervoltage is a likely trigger.** `Undervoltage detected!` logged at
  19:25:54, ~2.5 min before the fatal cascade; `vcgencmd get_throttled` =
  `0x50000` (bit 16 under-voltage occurred, bit 18 throttling occurred).
- **It is NOT the camera failing.** A software rebind fully recovered it, which
  also proves the rail was not dead at that moment. Camera temp was normal
  (26–34 °C) throughout.
- Escalation history (`camera has been removed` per day): Sep 7 → 1, Sep 25 → 3,
  Sep 26 → 7.

### Power: 12 V brick → LM2596 → GPIO 5 V pins  `[fix on order 2026-09-27]`
Feed is a 12 V 5 A brick (fine) through a **cheap LM2596 buck** (the weak link)
into the **GPIO 5 V pins**.

**The converter is the problem, not the connector.** LM2596 is a 1990s NatSemi
design — ~150 kHz, non-synchronous, ~80 % efficient, sloppy load regulation and
slow transient response, and the clone modules frequently can't deliver their
rated current. Pi 4 + WiFi + ASI camera is a *bursty* load, which is what it
handles worst. It is also almost certainly trimmed to 5.00 V, while the Pi 4
wants **5.1 V** and flags undervoltage below ~4.63 V at the SoC — converter
droop plus wiring drop under a burst gets there easily.

> **GPIO feeding is OK.** Correcting an earlier note here: it does *not* lose
> voltage monitoring — the `Undervoltage detected!` message and `0x50000` flag
> both fired while powered via GPIO. It only forgoes the USB-C input's polyfuse
> and reverse-polarity protection, and the buck module has its own current
> limit. Not worth chasing a USB-C route for; right-angle USB-C converters are
> all ~3 A anyway.

**Actual load** (so ratings can be judged): Pi 4 idle ~0.6 A, 4 cores maxed
(end-of-night ffmpeg — the true peak) ~1.3–1.5 A, ASI224MC ~0.3–0.4 A →
**~1.8–2 A peak**. The Foundation's 3 A figure assumes 1.2 A of downstream USB
peripherals we don't have.

Replacement on order: **GYVRM-K240505** — 8–40 V in, 5 V ±0.25 V out, 5 A/25 W,
96 % synchronous, bare wires both ends.

Fitting checklist:
- [ ] **Meter the output before connecting the Pi.** `±0.25 V` spec means it
      could ship anywhere in 4.75–5.25 V. Want 5.05–5.20 V; reject ≤4.90 V.
      Look for a trimpot (often present, often unlisted) → set **5.10–5.15 V**.
- [ ] Short, thick 5 V/GND leads to the header — every 0.1 V of wire drop is
      0.1 V off the margin.
- [ ] **1000 µF low-ESR electrolytic across 5 V/GND at the Pi end** (polarity!).
      The failure mode is *transient* droop; bulk capacitance at the load covers
      the microseconds before any converter's feedback loop reacts.
- [ ] Re-meter **at the GPIO pins with the Pi running**, not at the converter.
- [ ] The camera's USB cable is the other suspect for an outdoor unit
      (moisture/corrosion) — reseat or replace while in there.
- [ ] Verify: `vcgencmd get_throttled` → `0x0` after a week = solved.

---

## 10. indi-allsky upgrade to upstream `main`  `[in progress 2026-12-23]`

Goal: get #3340, #3349 and #3414 (merged 2026-12-20) onto both sides, drop
the local v4l2m2m patch, then go back to 2 upload workers. The web image and
the Pi move to the **same upstream commit**, web first.

### What changes between `56910616` and `main` (checked 2026-12-20, 456 commits)

- **DB schema: none.** No `db.Column` changes in `models.py`, so no
  migration on either side. The meteor scorer reads the DB directly and is
  unaffected.
- **Config level** `20260826.0` → `20260928.0`: capture logs "version does not
  match config" until `setup.sh` is re-run. `flask.json` only loses the two
  `*_TIMER_NAME` keys and gains `OIDC_SESSION_TIMEOUT`.
- **Systemd:** `indi-allsky.timer` and `indiserver.timer` are gone, replaced by
  unit dependencies; `setup.sh` removes the old timers and enables the
  services. `indiserver.service` now reads `/etc/indi-allsky/indiserver.env`
  (written by `setup.sh`). The note in §6 that the timer restarts capture
  within 2 min of boot stops applying.
- **Python packages:** big minimum bumps (numpy 2.5, OpenCV 5, astropy 8,
  Pillow 13), but the Pi's venv already has most of them (numpy 2.5.2, OpenCV
  5.0.0.93, astropy 8.0.1, gunicorn 26.2.0). Pillow 12.3 → 13 is the main
  real upgrade. The Pi's meteor scorer copy runs in this venv by hand only.
- **Worker processes start with `forkserver`** instead of `fork` (#3365).
  Logging still goes to syslog (`--log syslog` is passed on through an env
  var), so Loki and its alerts keep working. Watch memory: the Pi has 1.8 GB.
- **SyncAPI hardening** (#3424): the sync user must be active, staff or admin
  and have an API key; a **non-admin** user also needs the camera's UUID in
  `sync_camera_uuids` (no tool sets that). Our `syncuser` was made with
  `setadmin` (k8s RUNBOOK), so it should pass; check before the Pi upgrades.
  The HMAC clock window is now ±1 five-minute step (was ±4): fine for
  60 s uploads, but the Pi's clock must be right (it has the RTC + NTP).
  Uploads must have an image or video extension (we only send jpg/mp4).
- **Web image:** `Dockerfile.gunicorn` unchanged; `start_gunicorn.sh` only drops
  the timer names. Our `wsgi.py` layer's three anchor names are all still
  there.
- **DHT patch:** `upstream/0001-Add-DHT-sensor-*.patch` applies cleanly to
  `main` (tested with `git am -3`).
- `setup.sh` still supports Ubuntu 24.04. New prompts: "INDI is already
  installed, upgrade?" (answer **No**, INDI is built from source) and "update
  the web server configuration?" (**Yes**, we haven't customised apache).
- The web UI's "Upgrade indi-allsky" button won't work: it refuses to run off
  `main` or with local commits. Use the steps below.

**Preflight, 2026-12-20, `main` at `9cbc74e2`** (Mac, arm64, the
indi-allsky-web layer on top, MariaDB 11.4 compose stack): image builds and
imports; web starts, creates and migrates a fresh DB, serves 200. SyncAPI
image upload by an **admin** user with an API key: 200, file stored. Same by
a staff-only user: refused, "Camera not authorized for user", as expected
from #3424. `expire.sh` runs clean. The Pi side wasn't tested.

### Which commit

`main` took ~20 merges on 2026-12-20, including large changes (#3337
requirements, #3365 forkserver, #3424 auth). Pin the **first release tag that
contains `5655e4e3`** (the one after `indi_v2026.12.03`) if one appears by the
upgrade day; otherwise a `main` commit at least 3 days old with no follow-up
fixes to those three.

**Pinned 2026-12-23: `9cbc74e209c8069650447f5d9f3aa8723632b7fe`** (`main`,
2026-12-20 04:30 UTC), the commit the preflight ran on. There was no release
after `indi_v2026.12.03`, and none of the 7 commits on `main` since then fixes
those three. Three of them fix exposure and gain limits when the mode changes
or capture restarts (#3435, #3438, #3443); that code is the same in `56910616`,
so the pin is no worse than what runs now. They come with the next upgrade.

### Steps

Filed 2026-12-23: step 1 is indi-allsky-web PR 9 (review: tm f2b968f8), step 2
tm 4d587eaf, step 3 tm 80f242aa (Mark), steps 4 to 7 tm 8da84082 (allsky agent).
Each waits for the one before.

1. **Web image** (repo `~/projects/indi-allsky-web`): set `UPSTREAM_REF` to the
   pinned SHA in a PR. Its CI builds the image; after merging, `build.yml`
   pushes `1.YYYYMMDD.RUN`. Local smoke test if wanted: `./build-local.sh &&
   docker compose up -d`, then log in and run `expire`.
2. **Cluster** (k8s agent, tm task, daytime): bump the image tag for the web
   pod and the expiry CronJob, and check in the `user` table that `syncuser` is
   active and admin and has an API key (`usertool.py list` doesn't show those;
   all three were true on 2026-12-23, before the bump). Then check that the Pi's
   next uploads still land (the old Pi client works with the new server: the
   new checks are server-side, and `media_sha256` is optional).
3. **Pi: backups, new code and `setup.sh`.** **Mark runs this**, because sudo
   asks for a password. Do it in the daytime, after the dawn builds have
   uploaded and well before sunset, in a plain interactive SSH shell (not
   tmux), one numbered block at a time; stop if a block fails. The old branch
   stays for rollback. `489227cd` (v4l2m2m) is upstream now, so only the DHT
   commit is carried. Answers: Welcome Enter / Optional modules **Yes** / GPIO
   modules **Yes** / OIDC **No** / update web server config **Yes** / upgrade
   INDI, if asked, **No**. ~20–45 min. AllskyNoFrames may fire while capture is
   stopped.
   ```bash
   # 1. Backups, then stop capture (in a subshell, so umask 077 doesn't leak into setup.sh)
   D=$(date +%Y%m%d)
   ( umask 077; cd ~/indi-allsky && source virtualenv/indi-allsky/bin/activate &&
     python config.py dump > ~/cfg_backup_${D}_preupgrade.json &&
     pip freeze > ~/venv-freeze-$D.txt &&
     systemctl --user stop indi-allsky &&
     sqlite3 /var/lib/indi-allsky/indi-allsky.sqlite ".backup $HOME/indi-allsky-$D.sqlite" &&
     tar czf ~/indi-allsky-etc-$D.tgz -C / etc/indi-allsky -C ~ .config/systemd/user
   ) && echo BACKUPS OK

   # 2. New code: the pinned commit plus our DHT sensor commit
   cd ~/indi-allsky && git fetch origin &&
   git switch -c kernel-dht-sensor-$D 9cbc74e209c8069650447f5d9f3aa8723632b7fe &&
   git -c user.name=allsky -c user.email=allsky@localhost cherry-pick 45ff271f && git log --oneline -2

   # 3. Settings, then setup.sh (it asks for the sudo password, maybe more than once)
   export INDI_ALLSKY_OS_PACKAGE_UPGRADE=false
   export INDIALLSKY_CAMERA_INTERFACE=indi INDIALLSKY_INSTALL_INDI=false
   export INDIALLSKY_INSTALL_INDISERVER=true RESTART_INDISERVER=true
   export INDIALLSKY_CCD_DRIVER=indi_asi_ccd INDIALLSKY_GPS_DRIVER=None
   export INDIALLSKY_WEBSERVER=apache INDIALLSKY_HTTP_PORT=80 INDIALLSKY_HTTPS_PORT=443
   export INDIALLSKY_INDI_PORT=7624 INDIALLSKY_TIMEZONE=Europe/London
   export INDIALLSKY_FLASK_AUTH_ALL_VIEWS=false INDIALLSKY_INSTALL_MOSQUITTO=false
   export LOCATION_LATITUDE_INPUT=52.2 LOCATION_LONGITUDE_INPUT=0.11
   export INDIALLSKY_AUTOSTART=true INDIALLSKY_START=true
   # already set up by the first install, so leave them alone
   export INDIALLSKY_DISABLE_LEDS=false
   export INDIALLSKY_ENABLE_WATCHDOG=false INDIALLSKY_SYSTEM_OPTIMIZE=false
   export INDIALLSKY_MULTIUSER_RUNLEVEL=false
   ./setup.sh

   # 4. Quick check: "active" twice, then image lines
   systemctl --user is-active indiserver indi-allsky; tail -n 20 /var/log/indi-allsky/indi-allsky.log
   ```
4. **Verify:**
   - `systemctl --user list-unit-files | grep -E 'indi|gunicorn'`: services
     enabled, the old timers gone.
   - Capture running, no config-level notice, `tools/healthcheck.sh` OK.
   - `~/sensor-source.sh status`: source is the weather station with fresh
     readings, and the dew heater still works. (The DHT isn't fitted in the
     garden; `kernel_temp_sensor_dht` only has to be offered in the config.)
   - The scaling fields still show `1280:-2` (it's an upstream choice now).
   - Uploads land on the cluster; the web UI's User page can save.
   - `tools/export-config.sh`; commit any config diff.
5. **First night:** check memory (`free -m`, RSS of the workers) and that the
   dawn timelapse, keogram and star trail build and upload.
6. **Then `UPLOAD_WORKERS` 1 → 2** (§ Image storage), the next day, with a
   config backup as usual.
7. Update this RUNBOOK: §3 commit, §6 patch notes, the old timer note, the
   change log, and indi-allsky-web's README if anything differed.

**Rollback (Pi):** `systemctl --user stop indi-allsky`, `git switch
kernel-dht-sensor`, restore the sqlite backup and `/etc/indi-allsky`, then
`pip install -r ~/venv-freeze-<date>.txt` if a package broke something, and
re-enable the two timers from the tarball. The cluster rolls back by
reverting its image tag; the schema is unchanged, so both directions work.

---

## Change log

- 2026-10-25 — Fitted GYVRM-K240505 buck (replacing LM2596), K018 FET dew
  heater (10 kΩ pull-down + 220 Ω gate), DS3231 RTC and external DHT22. First
  boot after the rebuild took several attempts (hardware fixes on the bench).
  Booted clean: `throttled=0x0`, camera on USB, heater gate held low. DHT22
  unreadable via adafruit_dht → added kernel-driver sensor class (branch
  `kernel-dht-sensor`). SPI disabled (GPIO10 conflict), DHT + RTC overlays
  added, RTC set from NTP, sensor + dew heater configured in indi-allsky (§6).
- 2026-08-29 — Runbook started. Spare Pi baseline captured.
- 2026-08-29 — First attempt on Ubuntu 26.04: completed §2 then found `setup.sh`
  rejects 26.04. Decision: reflash with Ubuntu Server 24.04.x LTS 64-bit.
- 2026-08-29 — Reflashed → Ubuntu 24.04.4, `192.168.0.104`. Redid §2. Cloned
  indi-allsky. Mapped every `setup.sh` prompt to an env override.
- 2026-08-29 — `setup.sh` run failed: `ppa:mutlaqja/ppa` has no noble build, so
  the INDI/driver apt step can't find the vendor packages. Confirmed source
  compile is unavoidable on any supported distro. Plan: `build_indi.sh` (ZWO
  only) then `setup.sh` with `INSTALL_INDI=false`.
- 2026-08-29 — Approved source build. `build_indi.sh` (non-interactive,
  `manual`/`zwo`) built INDI 2.2.4 + ASI driver into `/usr/local` in ~43 min.
- 2026-08-29 — `setup.sh` re-run with `INSTALL_INDI=false` succeeded (extra
  prompt found: OIDC SSO → No). indi-allsky `v2026.08.01-217-g56910616` up:
  indiserver + gunicorn active, web UI reachable, GPIO/optional modules present,
  LEDs disabled, watchdog on. §3 done.
- 2026-08-29 — §4: compared old v3.4 config vs current 249-key schema. Decided
  **not to port the old config** — too much has changed; start from defaults and
  tune from performance. Only **MQTT** configured on the spare; file transfer +
  web password deferred until the card is in the real rig.
- 2026-08-29 — Card swapped into the rig. Booted at `192.168.0.121`, ASI224MC
  enumerates, capture running cleanly at 15 s cadence (stars/SQM/keogram/panorama
  all working). MQTT needs fixing in the UI (disabled + wrong port 38883→31883).
  Darks + file-transfer + web password still to do (§7).
- 2026-08-29 — Image circle was clipped at the top (lens off-axis). User
  reseated the lens → near-centred. Precise `LENS_OFFSET_*` + circle-diameter
  values to be read from a daytime frame.
- 2026-09-27 — Camera had dropped off USB on 2026-09-26 19:36 and stayed down
  ~19 h. Diagnosed (§9): known upstream indi/ZWO-on-RPi bug, triggered by a
  logged undervoltage; not camera EOL. Recovered with a USB hub rebind — no
  reboot. Installed `usb-camera-watchdog` timer. Power chain (LM2596 → GPIO)
  identified as the likely trigger, to be replaced.
- 2026-08-30 — Measured storage rate (~2.6 GB/day, mostly stills). Applied
  bounded-retention settings + the measured image-circle values (dia 937,
  x +4, y +55) via `config.py load --force` + service restart. Capture verified
  healthy; panorama now renders correctly. §8 done; §7 image-circle done.
  Still open: web password, file transfer, darks, SyncAPI. Also: satellite TLE
  downloads fail (`celestrak.org` timeout — rig has no/limited outbound net);
  cosmetic, disable the feature or fix egress.
- 2026-11-05 — v4l2m2m hang found (11-03 day panorama stuck 40 h, video
  worker blocked). Killed; backlog building. Reproduced 3/15 on panorama
  frames. Overnight test matrix started (§ encoder notes).
- 2026-11-06 — Nov 4 day timelapse hung 18 h on v4l2m2m → reverted to
  libx264, lost builds re-queued, PR #3340 → draft. Hang is below ffmpeg
  (driver/firmware); old fw: pano 13/30, main 11/20. Installed RPi OS
  firmware 2026-09-14 (backup in /boot/firmware/fw-backup-20261106/).
- 2026-11-06 — New firmware: 0/50 hangs; frame drops fixed with
  -num_capture_buffers 16. Back on h264_v4l2m2m. Watchdog kills ffmpeg
  >15 min; healthcheck reports it (and now reads the system journal).
  Firmware protected from flash-kernel with dpkg diversions (verified).
- 2026-11-07 — Tested Ubuntu 26.04's firmware (Feb 11 2026): 0/20 main,
  0/30 pano. Restored the RPi OS firmware. Test frame sets are now real
  copies. PR #3340 reworked (firmware, capture buffers, width) and marked
  ready for review; asked about an ffmpeg timeout. Launchpad bug not filed
  (LP #2158366 already asks for the backport).
- 2026-11-08 — Overnight soak on hardware encoding: clean (49/49 checks,
  dawn builds complete, SoC peak 58.4 °C). Bench test passed.
- 2026-11-13 — Unattended kernel update to 6.8.0-1068: flash-kernel ran and
  the diverted RPi OS firmware survived (verified 11-18). Unclean reboot at
  10:37 the same day (log stops mid-upload, no shutdown record): power cut?
- 2026-11-18 — MQTT confirmed working. NOPASSWD sudo removed; narrow
  `allsky-ops` rule for the watchdog and health check.
- 2026-11-18 — Dark frames shot on the bench (16 masters, ~34 °C, no light
  leak); frames now calibrated. Cold-temperature set still to do.
- 2026-11-18 — SyncAPI plan: built ghcr.io/ennui2342/indi-allsky-web
  (1.20261118.2); k8s agent tasks 2ebdb42c (deploy, LAN) and 20ebcd97
  (public zephyr, human).
- 2026-11-18 — Cluster side deployed (k8s 2ebdb42c). Pi SyncAPI enabled,
  uploads working; UPLOAD_WORKERS 2→1 after a folder-creation race
  (upstream fix: PR #3349).
- 2026-11-18 — zephyr.ecafe.org public (k8s 4ad5606d): read-only allowlist
  route via a second publictls port, router 443 → 8445. Verified outside.
- 2026-11-18 — Public landing page drafted and approved (zephyr-site/);
  weather.json from a new WeeWX skin on weatherstation.local. Deploy: k8s
  c2ac591f.
- 2026-11-19 — Home Assistant: MQTT image entity `image.all_sky_camera`
  (topic `indi-allsky/latest`, retained JPEG) added to HA's
  /config/configuration.yaml (backup `configuration.yaml.bak-20261119-allsky`;
  dashboard backup `/config/lovelace.101_elizabeth_way.bak-20261119-allsky`),
  for a picture card on the 101 Elizabeth Way Security tab beside Front Door.
- 2026-11-19 — HA status list: MQTT `binary_sensor.all_sky_night` and sensors
  `all_sky_{exposure,stars,detections,moon_phase,kp_index,camera_temperature}`
  (indi-allsky topics, expire_after 600 s) added to configuration.yaml (backup
  `configuration.yaml.bak-20261119-allsky-status`), shown in an Entities card
  under the All-Sky picture.
- 2026-11-20 — Rewired power (thinner stranded leads) and RTC; checked after
  power-up: throttled 0x0, camera on USB, RTC = system time, DHT reading,
  frames flowing. Dew heater/fan source switched to the weather station over
  MQTT (`~/sensor-source.sh`; WeeWX now also publishes retained per-field
  topics). Found the Pi's DNS failing for *.k8s.ecafe.org since 01:10 (router
  DNS drops private-IP answers), so SyncAPI uploads were failing; see §7.
- 2026-11-20 — Remote logging + alerting requested (k8s tm 1f493a81): Pi
  rsyslog → cluster syslog receiver (192.168.0.8:30514) → Loki, with Loki
  ruler alerts (no frames 10 min, uploads failing, undervoltage, Traceback)
  into Alertmanager → tm + Discord. Pi side ready but NOT installed:
  `tools/rsyslog-05-remote-loki.conf` → `/etc/rsyslog.d/05-remote-loki.conf`
  (must sort before 10-indi-allsky.conf) after the cluster side hands back.
- 2026-11-20 — AllSky hotspot script written (`tools/allsky-ap-setup.sh`, §6),
  copied to the Pi, not yet installed. healthcheck.sh gained hotspot state,
  hotspot restarts and brcmfmac-error checks.
- 2026-11-20 — Remote logging live (k8s 1f493a81 closed; Pi rsyslog file
  installed 14:41); the k8s agent's pre-emptive AllskyNoFrames silence expired
  once frames were arriving. AllSky hotspot installed and up (channel 10).
- 2026-11-20 — Health line timer (`tools/allsky-health-log.sh`) installed;
  remaining alert rules filed (k8s tm 034f40c5). healthcheck.sh: upload
  failures + heater source. Heater was found back on the DHT (stale web-UI
  config page saved at 12:36); switched back to the weather station 14:54.
- 2026-11-20 — Web password changed (CLI; web form is broken upstream). Dew
  heater levels raised (100 % within 10 °C of dew point, 66 % within 15 °C).
  Elevation 300 → 10 m. DuPonts strain-relieved in the rewire.
- 2026-11-20 — Reported the User-page save bug upstream: indi-allsky#3350.
- 2026-11-20 — Unit in the garden (~15:19). Garden Wi-Fi ~3.7 MB/s (OK for the
  60 s upload limit). DHT removed for the garden; `sensor-source.sh weather`
  now also turns sensor A off, `dht` turns it back on.
- 2026-11-20 — Refocused in the garden (15:33-15:52, daylight): focus mode on,
  scored with `tools/focus-score.py` (variance of Laplacian on the bare trees
  at bottom right, plus a contrast-normalised "rel" that survives fading
  light; regions are for this mounting). rel 2.6 at start -> 24.0 at best
  (~9x). Peak was ~40 deg anticlockwise of the old setting. The lens locking
  screw shifts focus when tightened (even snug: 24 -> 11), so re-peak WITH
  the screw snug (needed a few slight clockwise nudges). Dome on: 19.4 (dome
  reflection ring + specks, maybe a small shift). Check stars tonight; clean
  the dome. Focus mode off 15:53; frames saving again.
- 2026-11-20 — Orientation checked (north ~7 deg off top, flips correct); E/W
  labels fixed with CARDINAL_DIRS.SWAP_EW.
- 2026-11-20 — Hosts pin lost at the garden boot (cloud-init `manage_etc_hosts`);
  ~1100 uploads failed 15:19-23:48. Pin now also in the cloud-init template;
  healthcheck checks it.
- 2026-11-22 — Hotspot restart loop from 21:47 after the Pi roamed between
  mesh access points (§6 AllSky hotspot); uploads failing. Watchdog and start
  script fixed (wait for home Wi-Fi, hysteresis, 6 restarts/h cap), `update`
  command added.
- 2026-11-22 — avahi restricted to wlan0 after mDNS renames (§6 AllSky
  hotspot). Two-night review: Wi-Fi fine after the hotspot fix; dark-sky frames
  underexposed (ADU 13-15 vs target 75, pinned at the 15 s max).
- 2026-11-22 — HA aurora alert. Four MQTT sensors added beside the All-Sky
  ones in HA `/config/configuration.yaml`: All-Sky Aurora Chance
  (`indi-allsky/ovation_max`, NOAA % for this location), Solar Wind Bz,
  Solar Wind Speed, Aurora Power (N hemisphere GW). Automation
  `allsky_aurora_alert` in `automations.yaml`: at night, if Kp >= 5, chance
  >= 10 %, or Bz <= -10 nT with wind >= 500 km/s, notify the Pixel 11 (channel
  "Aurora", latest frame attached); at most every 3 h; also checks at dusk.
  Backups `*.bak-20261122-aurora`. Smoke rating removed from the overlay
  (US-only data). Meteor detection's area (and ADU, SQM, stars, star trails,
  stretch) all come from `DETECT_MASK`; without it ADU uses `ADU_ROI`
  [800,350,1000,550] and the detectors a central box.
- 2026-11-23 — Meteor scorer: cloud rule (local activity) cleared night
  2026-11-21's 227 false meteors; NightSkyUCP evaluation; real meteor
  profiles for the injection test (§7 Meteor scorer). Timer not installed.
- 2026-11-23 — Meteor scorer tuned for precision after the user's review of
  night 2026-11-22: track linking across frames, twilight and even-brightness
  demotions, mask-edge penalty; labels in `meteors/data/labels.csv`.
- 2026-11-23 — Meteor scorer moved to the cluster: repo
  ennui2342/allsky-meteors (public, MIT), image 1.20261123.1 built by CI,
  MariaDB/config-file/Celestrak support; CronJob requested (tm a2316080).
  `DISCORD_WEBHOOK` secret not yet set on the repo (CI notify skips).
- 2026-11-30 — Pi rebooted unexpectedly at 11:28 (power cut or hard reset; no
  undervoltage, no cause found). Clear spell on 11-29: white balance set from
  stars (night) and grey card (day), lens geometry plate-solved and applied
  (Pi, and scorer ConfigMap tm d8a9840b). Satellite veto tested
  (`tools/sat_accuracy.py`): with the solved lens, real satellites match
  within 0.5 deg and chance matches only start beyond that. Tolerance
  1.5 -> 0.5 deg, the satellite check runs first, Celestrak fetching now
  follows its usage policy (stop on non-200). Track linking also joins
  streaks that meet end to end (an aircraft on 11-29 21:13:33 had been
  classed meteor). Image 1.20261130.6, deploy tm c1c37436.
- 2026-11-30 (later) — With the solved lens, both of night 22's "good
  meteors" turned out to be satellites: 18:27:46 is the ISS entering Earth's
  shadow (0.02 deg), and 05:54:41 is the Yaogan-40 03 formation (the parallel
  faint streak is 03C). Only 2026-11-21 04:31:52 remains a labelled good
  meteor. Track linking moved to sky coordinates; a red/green alternation
  veto (colour_flips >= 5) added, to recheck after the white-balance change
  (tm 3ddcb235); results db waits for its lock. Image 1.20261130.9: deploy
  c1c37436, then geometry ConfigMap d8a9840b.
- 2026-12-04 — Dew heater level on the image overlay (top left).
- 2026-12-05 — This folder is now a git repo (public, github.com/ennui2342/allsky)
  with an allowlist `.gitignore`. The live config is tracked as
  `pi-config/indi-allsky.json` (`tools/export-config.sh`, secrets blanked on
  the Pi). Left out: `meteors/` (own repo), `.env`, and the retired `old/`,
  `darks/`, `astride/`, `dewheater/`, `disable_leds.sh`. The temporary web UI
  install password removed from this file (it was changed on 2026-11-20).
- 2026-12-12 — First clear night in a while (12-11/12): no meteors; 9
  possibles, two of them obvious aircraft that were pieces of trails already
  vetoed (one split off in the same frame, one following on 1.6 deg off the
  previous frame's path). Track linking now covers both (allsky-meteors
  c0a969d, image 1.20261212.19, live 18:59 via Flux). Chance links measured
  with `tools/track_chance.py`: 0.2-0.7% of streaks on clear nights.
- 2026-12-12 — Meteor strip on zephyr.ecafe.org/allsky/: the scorer now
  writes `public/` (meteors.json + a crop and a marked frame per meteor, the
  `meteor` class only, last 30 nights) after every pass (allsky-meteors
  4b65720, image 1.20261212.20), and the page reads it from
  `/allsky/meteors/`. Serving it (nginx mount of the allsky-meteors PVC's
  `public/`, allowlist, new index.html): tm e9a1ad1b. Live straight away at
  the user's choice; they review the page each morning.
- 2026-12-13 — First morning review of the meteor strip: of 15 meteors, 8
  were glints in raindrops on the dome (11-30, 12-02), 4 aircraft, 3 real.
  New vetoes: wet (drop-shaped dark patches in the new light within ~25 deg
  of the streak, >= 3 per mille) and cloud when the whole new-light image is
  noisy (>= 5); a streak with a frame missing on one side is at most a
  possible. Rule changes now reach older nights: `RULES` in scorer.py, and
  each run rechecks candidates scored under older rules (the 11-29 aircraft
  had been scored before the track rules). Checked on 8 nights of cluster
  frames: only the 3 real meteors and one aircraft (12-05, two parallel
  dashes, not caught yet) remain. allsky-meteors a19477f (PR 12).
- 2026-12-13 (later) — The sky-noise cloud veto now spares long, thin,
  clean streaks (cloud dims a meteor but doesn't distort it; wet stays
  strict). Bright meteors injected into cloudy nights: 47 of 61 that the
  noise or wet vetoes had removed would now get through; no real artefact
  does. 12-12 21:24:05, first called an aircraft, is probably a meteor: ADS-B
  (adsb.lol dump) shows an A321 overhead then, but its trail is the next
  frame's streak (within 1.5 deg; camera clock ~19 s behind), and 21:24:05
  is 6.5-12 deg off its track. allsky-meteors 7cc6333 (PR 13), RULES 2.
- 2026-12-13 (later still) — The recheck had reclassed the 11-23 17:37:26
  meteor as TANDEM-X (0.69 deg) using today's orbits run back three weeks.
  It now keeps the first pass's satellite verdicts on frames over 3 days old
  (allsky-meteors 199eb1d, PR 14, RULES 3); the meteor is back. Page now: the
  meteors of 11-21, 11-23, 11-27 and 12-12 (probably), plus the 12-05 aircraft.
- 2026-12-16 — The Pi's home Wi-Fi went bad from 06:01 UTC: uploads timed out,
  then "No route to host"; its logs reached Loki only in bursts, and from 09:18
  it didn't answer ping or ssh. The Pi itself was healthy (capturing, no
  undervoltage, hotspot up, no brcmfmac errors), so the cause is unknown.
  Mark power cycled it about 09:40, and it has worked since. The burst-wise
  logs made AllskyNoFrames and AllskyHealthLogMissing fire and clear
  repeatedly; better resolve handling filed for the k8s agent (tm d1b63243).
- 2026-12-16 — The power cycle turned the camera about 7.25 deg anticlockwise
  in the image (from the house and trees in frames 09:41 and 09:46, pivot at the
  lens centre). LENS_AZIMUTH 5.3 -> 358.0 (backup
  `~/cfg_backup_20261216_prerotate.json`); the N label moved as expected.
  DETECT_MASK rotated to match (see Detection mask). Same values in
  `meteors-deploy/` for the scorer's ConfigMap (tm 43c165c1). Confirm with a
  plate solve (`lens/`) on the next clear night: the foreground gives the
  angle to about 0.3 deg and can't see a tilt.
- 2026-12-16 — Hotspot watchdog: probe when stuck on the fallback channel, and
  the uplink check (both in §6 AllSky hotspot). Installed 10:00 with `sudo
  ~/allsky-ap-setup.sh update`; watchdog runs clean, router ping fine.
- 2026-12-16 — 13 Dec 17:11:31 on the meteor strip was half of a strobing
  aircraft trail, split at a dim stretch (4.6 deg gap, in line); the beaded
  half had been vetoed. The "follows on" track rule now applies within a
  frame too, and TRACK_RULES makes `run` relink the last 30 nights once
  without re-analysing frames (safe after today's turn). allsky-meteors
  1eca29c (PR 16).
- 2026-12-16 — Alerts reworked by the k8s agent so a flaky link doesn't flap
  (k8s b03b137, tm d1b63243): AllskyHealthLogMissing is now the one "Pi off the
  network" alert (~50 min to clear), AllskyNoFrames means a capture fault on a
  reporting Pi (15 min). §6 "Remote logs + alerts" updated.
- 2026-12-17 — zephyr showed the 14 Dec night timelapse as last night's: the 15
  and 16 Dec videos never uploaded. 15 Dec: Wi-Fi outage. 16 Dec: cut off at
  60 s, the cluster's Traefik upload limit (tm c6a6df11), because the Pi was on
  a weak access point at 0.4 MB/s; good nights take 40-50 s. indi-allsky
  doesn't retry. Re-sent with `misc/upload_sync.py sync --no-syncapi-images`
  (in `~/indi-allsky`, virtualenv active; `report` lists what is missing).
  Stills missed on 15-17 Dec (about 960, plus 490 panoramas) re-sent 11:07 with
  a patched copy of the script: as shipped it fails every still with a 500,
  `KeyError: 'dayDate'`. Fixed upstream by
  [indi-allsky#3414](https://github.com/aaronwmorris/indi-allsky/pull/3414)
  (merged 2026-12-20); until the Pi is upgraded, apply that PR's diff before
  re-sending stills. `report` still lists
  one still as missing (16 Dec 07:39:48); the server has it.
- 2026-12-17 — Why the Pi left the lounge access point: our hotspot watchdog (§6
  AllSky hotspot, "Back to the same, or a better, access point"). Script fixed
  and installed 10:40: wlan0 was back on the lounge unit in 10 s, hotspot on
  its channel (2), and the 15-min scan didn't disturb either. Moving to a
  stronger access point is only tested with stubbed Wi-Fi commands so far. Not explained: slow uploads 15 Dec 04:00-09:00, the 16 Dec
  06:01 outage and the refused joins at 09:42 and 10:00. The lounge unit moved
  from channel 3 to 2 between 10 and 17 Dec. Left on auto: the units sync
  settings, so a fixed channel would put all of them on the same one.
- 2026-12-17 — Meteor scorer: frames re-sent after an outage were marked done
  without being looked at (neighbours went by id, and re-sends arrive newest
  first). It now goes by time taken and re-scores late frames of the last 8
  nights itself, so a re-send needs no manual re-run. allsky-meteors db2ad05
  (PR 17), image 1.20261217.27. First run 12:20 re-scored 350 frames of 14-16
  Dec: no new meteors, one possible (16 Dec 06:43:18).
- 2026-12-20 — Upstream merged PRs #3340 (v4l2m2m-safe scaling choices and
  firmware docs), #3349 (SyncAPI mkdir race) and #3414 (upload_sync dayDate),
  and fixed #3350 (user page save) with #3364. All are on indi-allsky `main`;
  only #3364 is in release `indi_v2026.12.03`. Removed their patches and drafts
  from `upstream/`; only the kernel DHT sensor (#3311) is still carried. The Pi
  is unchanged (still `56910616` + `45ff271f` + `489227cd`, `UPLOAD_WORKERS`
  1) until it is upgraded.
- 2026-12-22 — Lens geometry solved from stars after the 12-16 turn (tm
  2dfc11c9): LENS_AZIMUTH 358.0 -> 356.5, circle 965 -> 963, OFFSET_X 42 -> 33,
  OFFSET_Y 69 -> 62, in VIRTUALSKY, LENS_* and `meteors-deploy/` (backup
  `~/cfg_backup_20261222_prelens2.json`; live on the Pi 10:35). Each of the six
  nights 12-16 to 12-21, fitted on its own, gives azimuth 356.4-356.7, diameter
  963-965, offsets 33/61-62, rms 1.5-1.8 px. The 12-16 values, read off the
  house and trees, had 1-8 % of catalogue stars within 3 px; these have
  46-61 %. DETECT_MASK moved to match (see Detection mask).
  What the wrong lens did to the scorer from 12-16: real satellites weren't
  matched (the "meteor" of 12-22 06:28:19 is TanDEM-X, 0.26 deg), and of 18
  satellite verdicts 15 were chance matches, mostly cloud. The other published
  one, 12-19 20:46:23, was a raindrop's dark patch going away for one frame;
  new veto `own_light` in allsky-meteors PR 18. Of the frames re-scored
  locally, none has a meteor. Nights 12-16 to 12-21 re-scored
  on the cluster the same day (tm 618404e6, scorer 1.20261222.28): no meteors,
  both false ones off the page. The five possibles aren't missed meteors by
  eye: 12-16 17:05:04 and 12-22 07:03:38 are dashed or beaded trails, 12-17
  05:02:48 a wisp above the trees, 12-21 03:05:43 a raindrop's rim, and 12-17
  17:33:54 a thin even line, undecided. 12-16 01:54:41, from before the turn,
  was scored with the lens of that time and matches no satellite, so it stays.
  Compass labels fixed too: `CARDINAL_DIRS.DIAMETER` was still the default
  3000, which drew any lens angle about 3 times too large (N 12.7 deg off the
  lens centre instead of 3.5). Now 963 (backup
  `~/cfg_backup_20261222_prelabels.json`), so E, S and W sit on the rim.
- 2026-12-23 — indi-allsky upgrade pinned to upstream `main` `9cbc74e2` (§10; no
  release has our fixes yet). indi-allsky-web PR 9 and the tasks for the
  cluster, the Pi and the follow-up are filed. The Pi's steps are now one set
  of commands to paste, corrected against `setup.sh` at the pin: the variable
  that skips the OS upgrade prompt is `INDI_ALLSKY_OS_PACKAGE_UPGRADE`, and the
  Pi has no git identity, so the cherry-pick sets one. Nothing deployed yet.
- 2026-12-24 — Upstream bug found during the cluster rollout: `/latestthumbnail`
  always returns 500, because `LatestThumbnailRedirect.getLatestImage()` doesn't
  take the `night` argument it is passed. Still there on `main` `21c1ff1d`. Fix,
  test and PR text in `upstream/`, not posted and not deployed (tm d6965140).
