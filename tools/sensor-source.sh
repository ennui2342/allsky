#!/bin/bash
# Switch where the dew heater (and fan) get outside temperature and dew point.
# Runs on the Pi, as ubuntu (no sudo needed).
#
#   ~/sensor-source.sh status     show the current source and latest readings
#   ~/sensor-source.sh weather    at home: weather station over MQTT
#   ~/sensor-source.sh dht        travelling: the DHT22 on the camera
#
# weather: sensor B = mqtt_broker_sensor on the cluster broker (192.168.0.8:31883),
#          WeeWX topics -> slots sensor_user_20/21/22 (temp, RH, dew point).
#          The DHT (sensor A) is switched off: it isn't fitted in the garden.
# dht:     sensor A = the DHT22 again (kernel dht11 driver, GPIO 24, slots
#          sensor_user_10/11/12); sensor B removed (an unreachable broker would
#          only log errors, but there is no point carrying it); heater back on
#          the DHT's slots 10/12.
#
# Each switch saves the previous config to ~/cfg_backup_<time>_sensorsource.json
# (mode 600: it holds the encrypted secrets) and restarts indi-allsky.

set -euo pipefail

IA=~/indi-allsky
LOG=/var/log/indi-allsky/indi-allsky.log
TOPICS="weather/outTemp_C,weather/outHumidity,weather/dewpoint_C"

dump() { (cd "$IA" && ./config.py dump 2>/dev/null); }

status() {
    dump | jq -r '
        "source:     \(if .DEW_HEATER.TEMP_USER_VAR_SLOT == "sensor_user_20" then "weather station (MQTT)" elif .DEW_HEATER.TEMP_USER_VAR_SLOT == "sensor_user_10" then "DHT22" else "other: \(.DEW_HEATER.TEMP_USER_VAR_SLOT)" end)",
        "heater:     temp \(.DEW_HEATER.TEMP_USER_VAR_SLOT), dew point \(.DEW_HEATER.DEWPOINT_USER_VAR_SLOT)",
        "fan:        temp \(.FAN.TEMP_USER_VAR_SLOT)",
        "sensor A:   \(if .TEMP_SENSOR.A_CLASSNAME == "" then "none" else "\(.TEMP_SENSOR.A_CLASSNAME) (\(.TEMP_SENSOR.A_LABEL))" end)",
        "sensor B:   \(if .TEMP_SENSOR.B_CLASSNAME == "" then "none" else "\(.TEMP_SENSOR.B_CLASSNAME) (\(.TEMP_SENSOR.B_LABEL)) \(.TEMP_SENSOR.B_PIN_1)" end)"'
    echo "latest readings:"
    grep -a -E "DHT - temp|MQTT Broker - values|Dew Heater threshold" "$LOG" | tail -n 2000 \
        | awk '/DHT - temp/{d=$0} /MQTT Broker/{m=$0} /Dew Heater threshold/{h=$0} END{if(d)print "  " d; if(m)print "  " m; if(h)print "  " h}' \
        | sed -E 's/ [A-Za-z0-9-]+\/MainThread [^:]+: / /'
}

switch() {
    local mode=$1 filter
    case $mode in
        weather) filter='
            .TEMP_SENSOR.B_CLASSNAME = "mqtt_broker_sensor"
          | .TEMP_SENSOR.B_LABEL = "Weather station"
          | .TEMP_SENSOR.B_PIN_1 = $topics
          | .TEMP_SENSOR.B_USER_VAR_SLOT = "sensor_user_20"
          | .TEMP_SENSOR.MQTT_HOST = "192.168.0.8"
          | .TEMP_SENSOR.MQTT_PORT = 31883
          | .TEMP_SENSOR.MQTT_TLS = false
          | .TEMP_SENSOR.A_CLASSNAME = ""
          | .TEMP_SENSOR.A_LABEL = "Sensor A"
          | .DEW_HEATER.TEMP_USER_VAR_SLOT = "sensor_user_20"
          | .DEW_HEATER.DEWPOINT_USER_VAR_SLOT = "sensor_user_22"
          | .FAN.TEMP_USER_VAR_SLOT = "sensor_user_20"' ;;
        dht) filter='
            .TEMP_SENSOR.A_CLASSNAME = "kernel_temp_sensor_dht"
          | .TEMP_SENSOR.A_LABEL = "Outside (DHT22)"
          | .TEMP_SENSOR.A_PIN_1 = "D24"
          | .TEMP_SENSOR.A_USER_VAR_SLOT = "sensor_user_10"
          | .TEMP_SENSOR.B_CLASSNAME = ""
          | .TEMP_SENSOR.B_LABEL = "Sensor B"
          | .DEW_HEATER.TEMP_USER_VAR_SLOT = "sensor_user_10"
          | .DEW_HEATER.DEWPOINT_USER_VAR_SLOT = "sensor_user_12"
          | .FAN.TEMP_USER_VAR_SLOT = "sensor_user_10"' ;;
    esac

    if [ "$mode" = weather ] && ! timeout 5 bash -c '</dev/tcp/192.168.0.8/31883' 2>/dev/null; then
        echo "Can't reach the MQTT broker at 192.168.0.8:31883 - not switching." >&2
        exit 1
    fi

    umask 077
    local backup=~/cfg_backup_$(date +%Y%m%d_%H%M%S)_sensorsource.json
    new=$(mktemp)
    trap 'rm -f "${new:-}"' EXIT
    dump > "$backup"
    jq --arg topics "$TOPICS" "$filter" "$backup" > "$new"

    if cmp -s <(jq -S . "$backup") <(jq -S . "$new"); then
        echo "Already using the $mode source; nothing to change."
        rm -f "$backup"
        return
    fi

    (cd "$IA" && ./config.py load -c "$new" --force >/dev/null)
    echo "Config saved (previous config: $backup). Restarting indi-allsky..."
    systemctl --user restart indi-allsky.service
    sleep 30
    status
}

case "${1:-}" in
    status) status ;;
    weather|dht) switch "$1" ;;
    *) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
