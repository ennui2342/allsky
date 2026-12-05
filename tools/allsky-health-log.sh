#!/bin/bash
# Log one line of Pi health measurements to syslog every 5 minutes, for the
# cluster's Loki alert rules (rsyslog forwards it; see RUNBOOK §6, "Remote logs
# + alerts"). Same checks as tools/healthcheck.sh, for the things that are
# measurements rather than log events. Runs on the Pi as ubuntu, no sudo:
#
#   ~/allsky-health-log.sh             log one line now (and print it)
#   ~/allsky-health-log.sh install     install + start the 5-minute user timer
#   ~/allsky-health-log.sh uninstall
#
# The line is logfmt under the syslog tag allsky-health, e.g.
#   uptime_s=9000 soc_temp_c=45.2 throttled=0x0 undervolt_now=0 ...

set -uo pipefail

UNITS=~/.config/systemd/user
LOG=/var/log/indi-allsky/indi-allsky.log

measure() {
    local t th since dht_ok dht_err src ap
    t=$(vcgencmd measure_temp | grep -oE '[0-9.]+')
    th=$(vcgencmd get_throttled | cut -d= -f2)
    th=$(( th ))
    since=$(date -u -d '-5 min' +%Y-%m-%dT%H:%M:%S)
    dht_ok=$(awk -v s="$since" '$1 >= s' "$LOG" | grep -ac 'DHT - temp')
    dht_err=$(awk -v s="$since" '$1 >= s' "$LOG" | grep -ac 'Kernel DHT read failed')
    # Which sensor the dew heater uses (~/sensor-source.sh): DHT health only
    # matters when it's the heater's source.
    # (Straight from the DB: config.py dump costs ~15 s of CPU.)
    case $(sqlite3 /var/lib/indi-allsky/indi-allsky.sqlite "select json_extract(data, '$.DEW_HEATER.TEMP_USER_VAR_SLOT') from config order by id desc limit 1") in
        sensor_user_10) src=dht ;;
        sensor_user_20) src=weather ;;
        *) src=other ;;
    esac
    if systemctl is-enabled --quiet allsky-ap.service 2>/dev/null; then
        ap=$(systemctl is-active allsky-ap.service 2>/dev/null)
    else
        ap=none
    fi
    # get_throttled bits: 0 undervoltage, 2 throttled, 3 soft temperature limit
    # (now); 16, 18, 19 the same since boot
    printf 'uptime_s=%d soc_temp_c=%s throttled=0x%x undervolt_now=%d undervolt_since_boot=%d throttled_now=%d temp_limit_now=%d disk_pct=%s dht_ok_5m=%d dht_err_5m=%d heater_source=%s ffmpeg_oldest_s=%d hotspot=%s\n' \
        "$(cut -d. -f1 /proc/uptime)" "$t" "$th" \
        $(( th & 0x1 ? 1 : 0 )) $(( th & 0x10000 ? 1 : 0 )) \
        $(( th & 0x4 ? 1 : 0 )) $(( th & 0x8 ? 1 : 0 )) \
        "$(df --output=pcent / | tail -1 | tr -dc 0-9)" \
        "$dht_ok" "$dht_err" "$src" \
        "$(ps -o etimes= -C ffmpeg 2>/dev/null | sort -n | tail -1 | tr -d ' ' | grep . || echo 0)" \
        "$ap"
}

case "${1:-}" in
    "")
        line=$(measure)
        logger -t allsky-health -- "$line"
        echo "$line"
        ;;
    install)
        mkdir -p "$UNITS"
        cat > "$UNITS/allsky-health-log.service" <<'EOF'
[Unit]
Description=Log Pi health measurements for the cluster's alert rules

[Service]
Type=oneshot
ExecStart=%h/allsky-health-log.sh
EOF
        cat > "$UNITS/allsky-health-log.timer" <<'EOF'
[Unit]
Description=Log Pi health measurements every 5 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
EOF
        systemctl --user daemon-reload
        systemctl --user enable --now allsky-health-log.timer
        systemctl --user start allsky-health-log.service
        journalctl -t allsky-health -n 1 --no-pager
        ;;
    uninstall)
        systemctl --user disable --now allsky-health-log.timer 2>/dev/null
        rm -f "$UNITS/allsky-health-log.service" "$UNITS/allsky-health-log.timer"
        systemctl --user daemon-reload
        ;;
    *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
