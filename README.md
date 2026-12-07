# allsky

Notes, scripts and configuration for a home all-sky camera: a Raspberry Pi 4
and a ZWO ASI224MC with a fisheye lens in a dome, near Cambridge, UK, running
[indi-allsky](https://github.com/aaronwmorris/indi-allsky). Images sync to a
web instance on a home Kubernetes cluster, public at
[zephyr.ecafe.org](https://zephyr.ecafe.org/allsky/).

| | |
|---|---|
| [`RUNBOOK.md`](RUNBOOK.md) | Building the Pi from a fresh SD card, then the tuning and change logs: exposure, white balance, darks, dew heater, lens geometry, USB drop-outs, storage, remote logging and alerts |
| [`pi-config/`](pi-config/) | The live indi-allsky config, secrets removed |
| [`tools/`](tools/) | Health checks, hotspot setup, sensor-source switch, detection mask builder, focus score, config export |
| [`upstream/`](upstream/) | Patches carried against indi-allsky, with their upstream issue and PR drafts |
| [`lens/`](lens/) | Fitting the lens geometry (centre, image circle, rotation) to catalogue stars in raw FITS frames |
| [`meteors-deploy/`](meteors-deploy/) | Camera settings and detection mask for the meteor scorer |
| [`zephyr-site/`](zephyr-site/) | The All-sky page of the website |

The meteor scorer has its own repo:
[allsky-meteors](https://github.com/ennui2342/allsky-meteors).

This is a personal setup, shared in case it helps other indi-allsky users;
hostnames and addresses are for this network.

## Licence

MIT (`LICENSE`), except the patches in `upstream/`, which change indi-allsky
and so fall under its GPL-3.0 licence.

Written with AI assistance (Claude Code).
