# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A personal collection of scripts and configuration for a Raspberry Pi + ZWO
ASI224MC all-sky camera installed at ~52.2°N, 0.11°E (Cambridge, UK), running
[indi-allsky](https://github.com/aaronwmorris/indi-allsky). It is **not** a
single application: there is no top-level build, test suite or package
manifest. `/Users/ennui2342/projects` is a symlink to `/Volumes/SSD/sync/projects`,
so both working-directory paths are the same tree.

The top level is a **public** git repo (github.com/ennui2342/allsky). Its
`.gitignore` is an allowlist: only the paths listed there are tracked. Never
commit secrets: `.env` (Discord webhook), the SyncAPI key, the hotspot
password, MQTT/DB passwords, Pi config backups. Add a new top-level path to the
allowlist deliberately.

## Tracked

- `RUNBOOK.md`: rebuild procedure, tuning log and change log for the Pi.
  Keep it current.
- `pi-config/indi-allsky.json`: the live indi-allsky config (it lives in the
  Pi's database), exported with secrets blanked by `tools/export-config.sh`.
  Re-export and commit after every config change.
- `tools/`: Pi-side and Mac-side helpers (health check and health log,
  hotspot setup, sensor-source switch, detection mask, focus score, Loki
  rsyslog config, config export).
- `upstream/`: local changes to indi-allsky, kept on a branch in the Pi's
  `~/indi-allsky` checkout and lost on upgrade. Each has a `git am`-able patch
  plus draft upstream issue/PR text (drafts are **not posted**; the user
  decides). See RUNBOOK §6 for re-applying after an upgrade. The
  `/latestthumbnail` fix is there only as a patch to post, not on the Pi.
- `lens/`: plate-solve scripts that fitted the lens geometry from raw FITS,
  and `starcolour.py` (star colours from a night's JPEGs, for white balance;
  its `fit_lens` refits the lens from the same JPEGs if the camera moves).
- `meteors-deploy/`: camera config and detection mask for the meteor scorer's
  k8s ConfigMap.
- `zephyr-site/`: the All-sky tab of zephyr.ecafe.org.

## Not tracked (on disk only)

- `meteors/`: the meteor scorer, its own public repo
  (github.com/ennui2342/allsky-meteors, MIT; CI builds
  `ghcr.io/ennui2342/allsky-meteors:1.YYYYMMDD.RUN`). Runs as a k8s CronJob in
  the `allsky` namespace and also on the Pi in indi-allsky's virtualenv.
  README there and RUNBOOK §7 "Meteor scorer".
- Retired: `old/` (the pre-indi-allsky `thomasjacquin/allsky` clone and its
  old config.json), `darks/` (2022 darks for the old gains), `astride/`
  (2022 streak experiment), `dewheater/` (GPIO on/off scripts, replaced by
  indi-allsky's PWM control), `disable_leds.sh` (replaced by
  `/boot/firmware/config.txt` dtparams).

## Working notes

- Almost everything runs on the Pi (`ssh ubuntu@indi-allsky.local`), not this
  machine. Capture behaviour is set in indi-allsky's config: change it on the
  Pi (`config.py dump` to a chmod-600 backup, edit, `config.py load -c --force`,
  `systemctl --user reload indi-allsky`), then `tools/export-config.sh`.
- Cluster changes go through the k8s agent via tm tasks, not directly.
