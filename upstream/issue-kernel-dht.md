<!--
POSTED 2026-10-25 as https://github.com/aaronwmorris/indi-allsky/issues/3311
Patch: upstream/0001-Add-DHT-sensor-using-the-kernel-dht11-driver.patch
(branch kernel-dht-sensor, commit 45ff271f, in ~/indi-allsky on the Pi)
-->

# DHT22 unreadable with adafruit_dht on Pi 4 / Ubuntu 24.04; kernel dht11 driver works. Interested in a kernel-driver sensor option?

Hi Aaron, thanks for indi-allsky.

I can't read a DHT22 through the existing DHT22 sensor in either `DHT_USE_PULSEIO` mode. The same sensor on the same pin reads fine through the kernel's `dht11` IIO driver. Before opening a PR I wanted to check whether you'd want a kernel-driver option, and in what form.

## Environment

- Raspberry Pi 4 Model B Rev 1.5, Ubuntu 24.04.4 LTS, kernel `6.8.0-1065-raspi`
- Python 3.12.3; Adafruit-Blinka 9.2.0, adafruit-circuitpython-dht 4.0.12, libgpiod 1.6.3
- indi-allsky `56910616` (2026-08-28), `build_indi.sh` + `setup.sh`
- DHT22 (cased AM2302 type, built-in pull-up) on BCM 24. Powered from 3.3 V, short cable.

I have **not** tested Raspberry Pi OS, so this may be specific to Ubuntu or this kernel.

## What happens

- **`DHT_USE_PULSEIO` false (bitbang):** every read raises `DHT sensor not found, check wiring`.
- **`DHT_USE_PULSEIO` true:** every read raises `Checksum did not validate`.

The wiring is fine. GPIO24 idles high against the internal pull-down, so the pull-up is present, and the kernel driver reads the same sensor (below).

I dumped the pulseio buffer. It's a full 81 pulses with clean timings (~58 µs lows, highs a crisp 26 or 74 µs), and it's the same on every read. Decoding the highs gives:

```
0xC7 0xEA 0x00 0x00 0x00
```

That's consistent with the capture starting ~24 bits late. A reading of 19.9 °C has temperature low byte `0xC7`, and with ~54 % RH the checksum is `0xE9`/`0xEA`. So the buffer looks like the *last two bytes* of a valid frame, padded with zeros. The sensor's preamble, humidity and temperature high byte are missed.

## Kernel driver

With `dtoverlay=dht11,gpiopin=24` (the `dht11` driver handles DHT11/21/22):

```
$ cat /sys/bus/iio/devices/iio:device0/{in_temp_input,in_humidityrelative_input}
19900
54400
```

About 85 % of reads succeed at a 15 s cadence. The driver returns `EIO` when IRQ latency costs it an edge, rather than returning bad data.

## Proposed change (patch ready)

A new sensor, `kernel_temp_sensor_dht`, **alongside** the existing `blinka_temp_sensor_dht*` classes, following the same split as `kernel_temp_sensor_ds18x20_w1`. It does not change the existing DHT sensors.

- Reuses `TempSensorDht2x.update()` through a small adapter that exposes `.temperature`/`.humidity` from `/sys/bus/iio`. Dew point, frost point, heat index and unit conversion behave identically to the existing DHT sensors.
- Picks the IIO device from the configured pin (`D24` or `24`). The overlay names the node `dht11@<gpio hex>`, so multiple sensors work. If the overlay is missing, the error names the line to add (`dtoverlay=dht11,gpiopin=N`).
- A failed read raises `SensorReadException` like the other sensors. The sensor loop keeps the previous value.
- 3 files, +124 lines: a new `tempSensorDhtKernel.py`, a registration line in `devices/sensors/__init__.py`, and a choice in `forms.py`.

Running on my unit since 2026-10-25, feeding the dew heater thresholds.

## Questions

1. Would you take this as a separate sensor type, or would you prefer it handled differently? For example, the existing DHT sensors could fall back to the kernel device when one exists for the pin.
2. With ~15 % of reads returning `EIO`, the log shows an `ERROR` line every minute or two. Would you prefer a quieter log level for this sensor, or a single retry inside `update()` (the DHT needs ~2 s between reads)?
3. Happy to write the wiki note for the overlay line if you point me at the right page.

Possibly related: #2344 (the pulseio toggle) and #2608 (sensor readings freezing on a Pi 5 with a DHT22).

## AI disclosure

I diagnosed this and wrote the patch and this issue with Claude (Anthropic's AI assistant), working on my own unit. I've reviewed it, and the hardware testing and the results above are from my setup. The commit carries a `Co-Authored-By: Claude` trailer. If you have a policy on AI-assisted contributions, or would rather not take them, just say. I'm happy to adapt or leave it as a write-up for anyone else who hits this.
