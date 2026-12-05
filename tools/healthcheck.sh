#!/bin/bash
# Health check for the allsky Pi, run from the Mac.
#
#   tools/healthcheck.sh [host]       (default: ubuntu@indi-allsky.local)
#
# Prints one STATUS line, then one line per problem (PROBLEM: ...) and per
# notable-but-fine item (NOTE: ...). Exit 0 = all OK, 1 = problems, 2 = unreachable.
# Remembers the Pi's boot time between runs so an unexpected reboot is reported.

HOST="${1:-ubuntu@indi-allsky.local}"
STATE="${HOME}/.cache/allsky-healthcheck-lastboot"
mkdir -p "$(dirname "$STATE")"

OUT=$(ssh -o ConnectTimeout=10 -o BatchMode=yes "$HOST" bash -s 2>/dev/null <<'REMOTE'
LOG=/var/log/indi-allsky/indi-allsky.log
SINCE=$(date -u -d '-60 min' +%Y-%m-%dT%H:%M:%S)
recent() { awk -v s="$SINCE" '$1 >= s' "$LOG" | grep -a "$@"; }
cnt() { recent -c "$@"; }

echo "boot=$(uptime -s)"
echo "throttled=$(vcgencmd get_throttled | cut -d= -f2)"
echo "undervolt_boot=$(sudo dmesg | grep -ci undervolt)"
echo "rtc_settime_boot=$(sudo dmesg | grep -c 'rtc-ds1307.*SET TIME')"
echo "soc_temp=$(vcgencmd measure_temp | grep -oE '[0-9.]+')"
lsusb | grep -q 03c3:224a && echo "camera=present" || echo "camera=MISSING"
for s in indiserver indi-allsky usb-camera-watchdog.timer; do
    n=${s%%.*}; echo "svc_${n//-/_}=$(systemctl --user is-active $s)"
done
f=/var/www/html/allsky/images/latest.jpg
[ -f "$f" ] && echo "latest_age=$(( $(date +%s) - $(stat -c %Y "$f") ))" || echo "latest_age=none"
echo "disk_pct=$(df --output=pcent / | tail -1 | tr -dc 0-9)"
echo "dht_ok_1h=$(cnt 'DHT - temp')"
echo "dht_err_1h=$(cnt 'Kernel DHT read failed')"
echo "dht_last=$(grep -a 'DHT - temp' "$LOG" | tail -1 | sed -E 's/^([^ ]+).*temp: ([0-9.-]+)c, humidity: ([0-9.]+)%.*/\1 \2C \3%/')"
echo "heater_last=$(grep -aE 'Dew Heater threshold|Set dew heater state' "$LOG" | tail -1 | sed -E 's/^([^ ]+).*(\(([0-9]+%)\)|state: ([0-9]+%)).*/\1 \3\4/')"
echo "cam_removed_1h=$(cnt 'camera has been removed')"
echo "capture_exc_1h=$(cnt 'Capture worker exception')"
echo "gpio_busy_1h=$(cnt 'GPIO busy')"
echo "watchdog_rebind_boot=$(journalctl -b -t usb-camera-watchdog --no-pager 2>/dev/null | grep -c MISSING; true)"
echo "ffmpeg_killed_boot=$(journalctl -b -t usb-camera-watchdog --no-pager 2>/dev/null | grep -c 'killing hung encode'; true)"
echo "upload_fail_1h=$(recent -cE 'uploader.processUpload.*(Connection failure|Tranfer failure)')"
echo "sync_host_pin=$(grep -c '^192\.168\.0\.8[[:space:]]\+allsky\.k8s\.ecafe\.org' /etc/hosts)"
echo "heater_source=$(sqlite3 /var/lib/indi-allsky/indi-allsky.sqlite "select json_extract(data, '$.DEW_HEATER.TEMP_USER_VAR_SLOT') from config order by id desc limit 1")"
echo "ap_enabled=$(systemctl is-enabled allsky-ap.service 2>/dev/null; true)"
echo "ap_state=$(systemctl is-active allsky-ap.service 2>/dev/null; true)"
echo "ap_restarts_boot=$(journalctl -b -t allsky-ap --no-pager 2>/dev/null | grep -c restarting; true)"
echo "brcmf_err_boot=$(sudo dmesg | grep -i brcmf | grep -v txcap_blob | grep -ciE 'error|fail|halt|timeout'; true)"
echo "ffmpeg_oldest=$(ps -o etimes= -C ffmpeg 2>/dev/null | sort -n | tail -1 | tr -d ' ')"
echo "mdns_name=$(journalctl -u avahi-daemon --no-pager 2>/dev/null | grep -o 'Host name is [^ ]*' | tail -1 | cut -d' ' -f4)"
REMOTE
)

if [ -z "$OUT" ]; then
    echo "STATUS: UNREACHABLE - $HOST did not answer over SSH"
    # avahi renames itself indi-allsky-2.local etc. after a (false) name conflict
    echo "  (try ubuntu@192.168.0.121; if that works, see RUNBOOK §6 AllSky hotspot, mDNS name)"
    exit 2
fi

eval "$(echo "$OUT" | grep -E '^[a-z_0-9]+=' | sed -E 's/^([a-z_0-9]+)=(.*)$/\1="\2"/')"

problems=()
notes=()

last_boot=$(cat "$STATE" 2>/dev/null)
if [ -n "$last_boot" ] && [ "$last_boot" != "$boot" ]; then
    problems+=("Pi REBOOTED: was up since $last_boot, now up since $boot")
fi
echo "$boot" > "$STATE"

# vcgencmd get_throttled bits: 0/16 undervoltage, 1/17 ARM freq capped,
# 2/18 throttled, 3/19 soft temperature limit (low bits = now, high = since boot)
t=$(( throttled ))
(( t & 0x1 ))     && problems+=("UNDERVOLTAGE right now (throttled=$throttled)")
(( t & 0x10000 )) && ! (( t & 0x1 )) && problems+=("undervoltage has occurred since boot (throttled=$throttled)")
(( t & 0x8 ))     && problems+=("SoC at its soft temperature limit right now (throttled=$throttled)")
(( t & 0x80000 )) && ! (( t & 0x8 )) && notes+=("SoC hit its soft temperature limit at some point since boot (throttled=$throttled); usually the end-of-night timelapse build")
(( t & 0x6 ))     && problems+=("CPU frequency capped/throttled right now (throttled=$throttled)")
[ "${undervolt_boot:-0}" -gt 0 ] && problems+=("$undervolt_boot undervoltage event(s) in dmesg this boot")
[ "$camera" != "present" ] && problems+=("camera not on USB (watchdog should rebind within 5 min)")
[ "$svc_indiserver" != "active" ] && problems+=("indiserver service is $svc_indiserver")
[ "$svc_indi_allsky" != "active" ] && problems+=("indi-allsky (capture) service is $svc_indi_allsky")
[ "$svc_usb_camera_watchdog" != "active" ] && problems+=("usb-camera-watchdog timer is $svc_usb_camera_watchdog")
if [ "$latest_age" = "none" ]; then
    problems+=("no latest.jpg")
elif [ "$latest_age" -gt 300 ]; then
    problems+=("no new image for $((latest_age / 60)) min")
fi
[ "${disk_pct:-0}" -ge 80 ] && problems+=("disk ${disk_pct}% full")
# The DHT is only fitted (and only matters) when it's the heater's source
# (~/sensor-source.sh dht, for travel); in the garden it's removed.
if [ "$heater_source" = sensor_user_10 ]; then
    [ "${dht_ok_1h:-0}" -eq 0 ] && problems+=("no good DHT reading in the last hour")
    total=$(( ${dht_ok_1h:-0} + ${dht_err_1h:-0} ))
    if [ "$total" -gt 0 ] && [ $(( ${dht_err_1h:-0} * 100 / total )) -gt 40 ]; then
        problems+=("DHT failing ${dht_err_1h}/${total} reads in the last hour")
    fi
fi
[ "${cam_removed_1h:-0}" -gt 0 ] && problems+=("camera removed ${cam_removed_1h}x in the last hour")
[ "${capture_exc_1h:-0}" -gt 0 ] && problems+=("${capture_exc_1h} capture worker exception(s) in the last hour")
[ "${gpio_busy_1h:-0}" -gt 0 ] && problems+=("dew heater GPIO busy in the last hour (heater not under control)")
[ "${rtc_settime_boot:-0}" -gt 0 ] && notes+=("RTC flagged SET TIME at boot (oscillator stopped since last set)")
[ "${watchdog_rebind_boot:-0}" -gt 0 ] && notes+=("watchdog rebound the camera ${watchdog_rebind_boot}x this boot")
[ "${ffmpeg_killed_boot:-0}" -gt 0 ] && problems+=("watchdog killed ${ffmpeg_killed_boot} hung timelapse encode(s) this boot (video lost; see RUNBOOK §9)")
[ "${ffmpeg_oldest:-0}" -gt 900 ] && problems+=("an ffmpeg has been running $((ffmpeg_oldest / 60)) min (hung encode?)")
[ "${upload_fail_1h:-0}" -gt 10 ] && problems+=("${upload_fail_1h} failed uploads to the cluster in the last hour")
[ -n "${mdns_name:-}" ] && [ "$mdns_name" != "indi-allsky.local." ] && problems+=("mDNS name is $mdns_name, not indi-allsky.local (sudo systemctl restart avahi-daemon)")
[ "${sync_host_pin:-0}" -eq 0 ] && problems+=("/etc/hosts has lost the allsky.k8s.ecafe.org pin (cloud-init rewrites it at boot; RUNBOOK §6, Pi DNS)")
case "$heater_source" in
    sensor_user_20) notes+=("dew heater on the weather station (MQTT)") ;;
    sensor_user_10) notes+=("dew heater on the DHT22 - expected only when travelling (~/sensor-source.sh weather)") ;;
    *) problems+=("dew heater temperature slot is '$heater_source', neither the DHT nor the weather station") ;;
esac
[ "$ap_enabled" = enabled ] && [ "$ap_state" != active ] && problems+=("AllSky hotspot is $ap_state (5 GHz radar channel? journalctl -t allsky-ap)")
[ "${ap_restarts_boot:-0}" -gt 0 ] && notes+=("hotspot restarted ${ap_restarts_boot}x this boot (home Wi-Fi channel change or hostapd exit)")
[ "${brcmf_err_boot:-0}" -gt 0 ] && problems+=("${brcmf_err_boot} Wi-Fi driver (brcmfmac) error(s) in dmesg this boot")
[ "${soc_temp%.*}" -ge 75 ] 2>/dev/null && problems+=("SoC at ${soc_temp}C")

summary="up since $boot | throttled $throttled | SoC ${soc_temp}C | last image ${latest_age}s ago | disk ${disk_pct}% | DHT ${dht_ok_1h} ok/${dht_err_1h} err (1h), last $dht_last | heater $heater_last"

if [ ${#problems[@]} -eq 0 ]; then
    echo "STATUS: OK - $summary"
else
    echo "STATUS: PROBLEMS (${#problems[@]}) - $summary"
fi
for p in "${problems[@]}"; do echo "PROBLEM: $p"; done
for n in "${notes[@]}"; do echo "NOTE: $n"; done
[ ${#problems[@]} -eq 0 ]
