#!/bin/bash
# Set up (or remove) the Pi's own "AllSky" Wi-Fi hotspot, running alongside the
# home Wi-Fi connection on the same radio. Run on the Pi:
#
#   sudo ./allsky-ap-setup.sh install      prompts for the network name + password
#   sudo ./allsky-ap-setup.sh update       rewrite the scripts after editing this
#                                          file; keeps the name + password
#   sudo ./allsky-ap-setup.sh uninstall
#   sudo ./allsky-ap-setup.sh status
#
# How it works (see RUNBOOK §6, "AllSky hotspot"):
# - wlan0 stays exactly as netplan/networkd configure it (home Wi-Fi). The
#   hotspot is a second, virtual interface ap0 on the same chip, run by hostapd
#   (allsky-ap.service). The chip has one radio, so ap0 must use wlan0's
#   channel; allsky-ap-run reads it at start.
# - ap0 is 192.168.4.1/24; systemd-networkd hands phones an address (no DNS,
#   no gateway, no forwarding: the hotspot reaches the Pi only, never the home
#   network). Web UI: http://192.168.4.1/indi-allsky/
# - allsky-ap-watchdog.timer (every minute) restarts the hotspot if hostapd
#   died or the home Wi-Fi moved channel (roamed to the other access point) and
#   stayed there for 2 checks. Not connected to home Wi-Fi (travelling): channel
#   6, but only after 90 s at start, or 5 min while running, so a brief drop
#   doesn't pull the radio off the home channel. No more than 6 restarts an
#   hour: a 2026-11-22 restart loop knocked the Pi off the home Wi-Fi.
# - The chip can only use one channel, so a hotspot on channel 6 can keep wlan0
#   off a home Wi-Fi on another channel. While the Pi is off the home Wi-Fi but
#   can see it in a scan, the watchdog stops the hotspot for up to 3 minutes
#   (at most every 15) so wlan0 can rejoin.
# - Restarting the hotspot also drops wlan0 (driver quirk), so the watchdog puts
#   wlan0 back on the access point it was on. Every 15 min it also looks for one
#   at least 8 dB stronger and moves to it (at most hourly, and not while a
#   phone is on the hotspot).
# - Uplink check (every minute, hotspot or not): wlan0 associated but the router
#   not answering ping for 5 minutes -> reassociate; still failing 10 minutes
#   later -> avoid that access point for an hour and reassociate. Logs:
#   journalctl -t allsky-uplink.
# - Home Wi-Fi on a 5 GHz radar (DFS) channel, 52-144: the hotspot can't share
#   it and won't start; it logs why (journalctl -t allsky-ap), and the
#   watchdog starts it once the home Wi-Fi moves off that channel.
# - To turn it off for a while: sudo systemctl disable --now allsky-ap.service
#   (the watchdog leaves a disabled hotspot alone).
#
# Run it with a keyboard + screen or an Ethernet cable attached the first time:
# if the Wi-Fi firmware objects to the second interface, wlan0 can drop.

set -euo pipefail

ETC=/etc/allsky-ap
LIB=/usr/local/lib/allsky-ap
UNITS=/etc/systemd/system
NETWORK=/etc/systemd/network/30-allsky-ap0.network
UDEV=/etc/udev/rules.d/90-allsky-ap0-nm-unmanaged.rules
UFW_RULES=(
    "in on ap0 to any port 67 proto udp"
    "in on ap0 to any port 22,80,443 proto tcp"
)

install_ap() {
    local ssid pass pass2
    read -r -p "Hotspot network name [AllSky]: " ssid
    ssid=${ssid:-AllSky}
    while :; do
        read -r -s -p "Hotspot password (8-63 characters): " pass; echo
        read -r -s -p "Again: " pass2; echo
        [ "$pass" = "$pass2" ] || { echo "They don't match."; continue; }
        [ ${#pass} -ge 8 ] && [ ${#pass} -le 63 ] && break
        echo "Must be 8-63 characters."
    done

    local backup=/root/allsky-ap-backup-$(date +%Y%m%d_%H%M%S).tgz
    tar czf "$backup" /etc/netplan /etc/systemd/network /etc/NetworkManager /etc/ufw 2>/dev/null || true
    echo "Backed up network + firewall config to $backup"

    apt-get install -y iw hostapd
    # Debian/Ubuntu's own hostapd.service would want /etc/hostapd/hostapd.conf;
    # ours runs hostapd itself.
    systemctl disable --now hostapd.service 2>/dev/null || true

    install -d -m 755 "$ETC" "$LIB"
    umask 077
    {
        printf 'SSID=%q\n' "$ssid"
        printf 'PASSPHRASE=%q\n' "$pass"
        echo COUNTRY=GB
        echo FALLBACK_CHANNEL=6
    } > "$ETC/ap.env"
    umask 022

    write_files

    cat > "$NETWORK" <<'EOF'
# AllSky hotspot (allsky-ap.service). Phones get 192.168.4.11-50; no DNS or
# gateway is offered, so they keep using mobile data for the internet.
[Match]
Name=ap0

[Link]
RequiredForOnline=no

[Network]
Address=192.168.4.1/24
DHCPServer=yes
LinkLocalAddressing=no
IPv6AcceptRA=no

[DHCPServer]
PoolOffset=10
PoolSize=40
EmitDNS=no
EmitRouter=no
EOF

    # NetworkManager is installed but manages nothing; by default it would grab
    # any new Wi-Fi interface, so keep it off ap0.
    cat > "$UDEV" <<'EOF'
SUBSYSTEM=="net", KERNEL=="ap0", ENV{NM_UNMANAGED}="1"
EOF
    udevadm control --reload

    for r in "${UFW_RULES[@]}"; do ufw allow $r comment allsky-ap >/dev/null; done

    networkctl reload
    systemctl daemon-reload
    systemctl enable --now allsky-ap.service allsky-ap-watchdog.timer
    sleep 10
    status_ap
}

# The scripts and units, without touching ap.env (network name + password),
# networkd or the firewall. Used by install and update.
write_files() {
    install -d -m 755 "$LIB"
    cat > "$LIB/common.sh" <<'EOF'
# Shared by allsky-ap-run and allsky-ap-watchdog.
. /etc/allsky-ap/ap.env
log() { logger -t allsky-ap "$*"; echo "$*"; }

# Sets $chan and $mode from wlan0's current frequency. Returns 1 if the hotspot
# can't share it (5 GHz DFS channel).
wlan0_channel() {
    local freq
    freq=$(iw dev wlan0 link 2>/dev/null | awk '/freq:/{print int($2)}')
    if [ -z "$freq" ]; then
        chan=$FALLBACK_CHANNEL; mode=g      # not on home Wi-Fi (travelling)
    elif [ "$freq" -lt 3000 ]; then
        chan=$(( (freq - 2407) / 5 )); mode=g
    else
        chan=$(( (freq - 5000) / 5 )); mode=a
        [ "$chan" -ge 52 ] && [ "$chan" -le 144 ] && return 1
    fi
    return 0
}

wlan0_linked() { iw dev wlan0 link 2>/dev/null | grep -q 'freq:'; }
wlan0_bssid() { iw dev wlan0 link 2>/dev/null | awk '/^Connected to/{print $3}'; }

# Stop the hotspot, put wlan0 on access point $1, start the hotspot again (it
# takes wlan0's channel). Stopping ap0 makes this chip's driver drop wlan0 too,
# and wpa_supplicant then ignores the access point it was on for 10 s or more:
# on 2026-12-17 that left the Pi on a weak one for good. So clear that list
# (keeping what the uplink check avoids) and ask for $1 by name if wlan0 lands
# elsewhere. Returns 1 if it isn't on $1 after about 45 s; the hotspot starts
# either way.
hotspot_restart_on() {
    local want=$1 avoid i ok=1
    avoid=$(cat /run/allsky-ap/uplink/ignored 2>/dev/null)
    systemctl stop allsky-ap.service
    sleep 1
    wpa_cli -i wlan0 bssid_ignore clear >/dev/null 2>&1
    [ -z "$avoid" ] || wpa_cli -i wlan0 bssid_ignore "$avoid" >/dev/null 2>&1
    for i in $(seq 15); do
        sleep 3
        if [ "$(wlan0_bssid)" = "$want" ]; then ok=0; break; fi
        # give it time to settle first; ask at 15 s and 30 s
        case $i in 5|10) wpa_cli -i wlan0 roam "$want" >/dev/null 2>&1 ;; esac
    done
    [ "$ok" -eq 0 ] || log "couldn't join $want; on $(wlan0_bssid) instead"
    systemctl start allsky-ap.service
    return "$ok"
}
EOF

    cat > "$LIB/uplink.sh" <<'EOF'
# Sourced by allsky-ap-watchdog. wlan0 associated but the router unreachable
# (2026-12-16: an access point kept the Pi associated but passed no traffic
# for 3.5 hours, and neither wpa_supplicant nor the hotspot noticed). After 5
# minutes of failed pings, reassociate; if that hasn't helped 10 minutes
# later, keep away from that access point for an hour and reassociate. At
# most 4 kicks an hour.
UP=/run/allsky-ap/uplink
install -d -m 700 "$UP"

uplink_log() { logger -t allsky-uplink "$*"; echo "$*"; }

# Forget an access point ignored over an hour ago.
if [ -n "$(find "$UP/ignored" -mmin +60 2>/dev/null)" ]; then
    wpa_cli -i wlan0 bssid_ignore clear >/dev/null 2>&1
    uplink_log "no longer avoiding $(cat "$UP/ignored")"
    rm -f "$UP/ignored"
fi

gw=$(ip -4 route show default dev wlan0 2>/dev/null | awk '{print $3; exit}')
if ! wlan0_linked || [ -z "$gw" ] || ping -c 3 -W 2 -I wlan0 "$gw" >/dev/null 2>&1; then
    rm -f "$UP/failing-since"
else
    [ -f "$UP/failing-since" ] || { touch "$UP/failing-since"; uplink_log "router $gw not answering"; }
    kicks=$(journalctl -t allsky-uplink --since -1h --no-pager 2>/dev/null | grep -c 'kick:')
    bssid=$(iw dev wlan0 link 2>/dev/null | awk '/^Connected to/{print $3}')
    if [ "$kicks" -lt 4 ] && [ -n "$(find "$UP/failing-since" -mmin +5 2>/dev/null)" ]; then
        if [ -z "$(find "$UP/kicked" -mmin -10 2>/dev/null)" ] && [ ! -f "$UP/kicked-once" ]; then
            uplink_log "kick: router $gw unreachable for 5 min via $bssid; reassociating"
            wpa_cli -i wlan0 reassociate >/dev/null
            touch "$UP/kicked" "$UP/kicked-once"
        elif [ -z "$(find "$UP/kicked" -mmin -10 2>/dev/null)" ]; then
            uplink_log "kick: still no router via $bssid; avoiding it for an hour"
            wpa_cli -i wlan0 bssid_ignore "$bssid" >/dev/null
            echo "$bssid" > "$UP/ignored"
            wpa_cli -i wlan0 reassociate >/dev/null
            touch "$UP/kicked"
            rm -f "$UP/kicked-once"
        fi
    fi
fi
# a healthy run ends the episode
[ -f "$UP/failing-since" ] || rm -f "$UP/kicked-once"
EOF

    cat > /usr/local/sbin/allsky-ap-run <<'EOF'
#!/bin/bash
# allsky-ap.service: create ap0 next to wlan0 and run hostapd on wlan0's channel.
set -euo pipefail
. /usr/local/lib/allsky-ap/common.sh

# wlan0 drops for a few seconds when it roams between access points, and when
# the hotspot itself restarts. Starting on the fallback channel then would drag
# the radio off the home channel and keep wlan0 from reconnecting, so give the
# home Wi-Fi time to come back; only if it doesn't are we travelling.
for _ in $(seq 90); do
    wlan0_linked && break
    sleep 1
done

if ! wlan0_channel; then
    # exit 0 so Restart= doesn't retry every minute; the watchdog starts it
    # again once the home Wi-Fi is off the radar channel
    log "home Wi-Fi is on 5 GHz radar channel $chan; the hotspot can't share it, not starting"
    exit 0
fi

# Power save on wlan0 makes AP+client mode on this chip flakier.
iw dev wlan0 set power_save off 2>/dev/null || true

if ! iw dev ap0 info >/dev/null 2>&1; then
    mac=$(cat /sys/class/net/wlan0/address)
    # wlan0's MAC with the locally administered bit set
    apmac=$(printf '%02x' $(( 0x${mac%%:*} | 0x02 ))):${mac#*:}
    iw dev wlan0 interface add ap0 type __ap addr "$apmac"
fi

install -d -m 700 /run/allsky-ap
umask 077
cat > /run/allsky-ap/hostapd.conf <<CONF
interface=ap0
driver=nl80211
ssid=$SSID
country_code=$COUNTRY
ieee80211d=1
hw_mode=$mode
channel=$chan
ieee80211n=1
wmm_enabled=1
auth_algs=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=$PASSPHRASE
CONF
echo "$chan" > /run/allsky-ap/channel

log "starting hotspot '$SSID' on channel $chan"
exec /usr/sbin/hostapd /run/allsky-ap/hostapd.conf
EOF

    cat > /usr/local/sbin/allsky-ap-watchdog <<'EOF'
#!/bin/bash
# allsky-ap-watchdog.timer: restart the hotspot if hostapd isn't running or the
# home Wi-Fi has settled on a different channel (roamed to another access
# point, or gone: travelling).
. /usr/local/lib/allsky-ap/common.sh

RUN=/run/allsky-ap
MAX_RESTARTS=6                   # per hour; more means something is looping

# restart <reason> [<access point wlan0 should be on afterwards>]
restart() {
    local n
    n=$(journalctl -t allsky-ap --since -1h --no-pager 2>/dev/null | grep -c restarting)
    if [ "$n" -ge "$MAX_RESTARTS" ]; then
        # log once per hour, not every minute
        if [ -z "$(find "$RUN/gave-up" -mmin -60 2>/dev/null)" ]; then
            log "$n restarts in the last hour; leaving the hotspot alone for now ($1)"
            touch "$RUN/gave-up"
        fi
        return 1
    fi
    log "$1; restarting hotspot"
    rm -f "$RUN/pending" "$RUN/unlinked-since"
    if [ -n "${2:-}" ]; then
        hotspot_restart_on "$2"
    else
        systemctl restart allsky-ap.service
    fi
}

# wpa_supplicant doesn't look for a better access point while it's connected, so
# after any drop the Pi can sit on a weak one for days. Every 15 min, scan; if
# another access point of the same network is 8 dB or more stronger, and still is
# a minute later, move to it. Not while a phone is on the hotspot (the move
# restarts it), at most once an hour, and not to one that refused us in the
# last 6 hours. 2.4 GHz only.
BETTER_DB=8
prefer_stronger() {
    local cur ssid avoid best
    if [ ! -f "$RUN/candidate" ] && [ -n "$(find "$RUN/scanned" -mmin -15 2>/dev/null)" ]; then return; fi
    if [ -n "$(find "$RUN/moved" -mmin -60 2>/dev/null)" ]; then return; fi
    if iw dev ap0 station dump 2>/dev/null | grep -q '^Station'; then return; fi
    touch "$RUN/scanned"
    cur=$(wlan0_bssid)
    ssid=$(wpa_cli -i wlan0 status 2>/dev/null | sed -n 's/^ssid=//p')
    if [ -z "$cur" ] || [ -z "$ssid" ]; then return; fi
    avoid=$(cat "$UP/ignored" 2>/dev/null)
    find "$RUN/refused" -mmin +360 -delete 2>/dev/null
    avoid="$avoid $(cat "$RUN/refused" 2>/dev/null)"
    wpa_cli -i wlan0 scan >/dev/null 2>&1
    sleep 8
    # bssid / frequency / signal level / flags / ssid
    best=$(wpa_cli -i wlan0 scan_results 2>/dev/null |
        SSID_WANT="$ssid" awk -F'\t' -v cur="$cur" -v avoid="$avoid" -v by="$BETTER_DB" '
            $5 != ENVIRON["SSID_WANT"] || $2 >= 3000 { next }
            $1 == cur { have = 1; now = $3; next }
            index(avoid, $1) { next }
            !found || $3 > sig { found = 1; sig = $3; b = $1 }
            END { if (have && found && sig - now >= by) print b, sig, now }')
    if [ -z "$best" ]; then rm -f "$RUN/candidate"; return; fi
    set -- $best
    if [ "$(cat "$RUN/candidate" 2>/dev/null)" != "$1" ]; then
        echo "$1" > "$RUN/candidate"       # look again in a minute
        return
    fi
    rm -f "$RUN/candidate"
    touch "$RUN/moved"
    restart "access point $1 is stronger ($2 dBm, $cur is $3); moving to it" "$1" ||
        echo "$1" > "$RUN/refused"
}

. /usr/local/lib/allsky-ap/uplink.sh   # runs whether or not the hotspot is enabled

systemctl is-enabled --quiet allsky-ap.service || exit 0
install -d -m 700 "$RUN"

# Probe: the hotspot is stopped so wlan0 can rejoin the home Wi-Fi on another
# channel (below). Start it again once wlan0 is back, or after 3 minutes.
if [ -f "$RUN/probe-since" ]; then
    if wlan0_linked; then
        log "home Wi-Fi back during probe; starting hotspot"
    elif [ -n "$(find "$RUN/probe-since" -mmin +3 2>/dev/null)" ]; then
        log "home Wi-Fi didn't come back during probe; starting hotspot"
    else
        exit 0
    fi
    rm -f "$RUN/probe-since" "$RUN/unlinked-since" "$RUN/pending"
    touch "$RUN/probed"
    systemctl start allsky-ap.service
    exit 0
fi

state=$(systemctl show -p ActiveState --value allsky-ap.service)
if [ "$state" = inactive ] || [ "$state" = failed ]; then
    wlan0_channel || exit 0      # DFS: nothing to do until it moves
    restart "hotspot not running ($state)"
    exit 0
fi
[ "$state" = active ] || exit 0  # starting (waiting for wlan0), or on Restart=

if ! wlan0_linked; then
    # Brief drops (roaming, reconnecting) are normal: leave the hotspot where
    # it is. Off the home Wi-Fi for 5 minutes means travelling.
    [ -f "$RUN/unlinked-since" ] || touch "$RUN/unlinked-since"
    rm -f "$RUN/pending"
    if [ -n "$(find "$RUN/unlinked-since" -mmin +5 2>/dev/null)" ] &&
       [ "$(cat "$RUN/channel" 2>/dev/null)" != "$FALLBACK_CHANNEL" ]; then
        restart "no home Wi-Fi for 5 min; moving to channel $FALLBACK_CHANNEL"
        exit 0
    fi
    # The chip runs the hotspot and the client on one channel only, so a
    # hotspot on the fallback channel can keep wlan0 from rejoining a home
    # Wi-Fi on another one, and the hotspot only follows once wlan0 is back.
    # Break that: if the home network shows up in a scan (or scans see
    # nothing at all, so we can't tell), stop the hotspot for up to 3 minutes,
    # at most every 15 minutes. Travelling, the home network never shows, so
    # the hotspot stays up.
    [ "$(cat "$RUN/channel" 2>/dev/null)" = "$FALLBACK_CHANNEL" ] || exit 0
    [ -n "$(find "$RUN/unlinked-since" -mmin +5 2>/dev/null)" ] || exit 0
    if [ -n "$(find "$RUN/probed" -mmin -15 2>/dev/null)" ]; then exit 0; fi
    home=$(wpa_cli -i wlan0 list_networks 2>/dev/null | awk -F'\t' 'NR > 1 && $2 != "" {print $2}')
    seen=$(wpa_cli -i wlan0 scan_results 2>/dev/null | awk -F'\t' 'NR > 1 {print $5}')
    wpa_cli -i wlan0 scan >/dev/null 2>&1     # fresh results for the next check
    if [ -z "$seen" ]; then
        # blind: probe hourly, not every 15 min
        if [ -n "$(find "$RUN/probed" -mmin -60 2>/dev/null)" ]; then exit 0; fi
        why="no scan results"
    elif [ -n "$home" ] && grep -qxFf <(echo "$home") <<< "$seen"; then
        why="home Wi-Fi in range"
    else
        exit 0
    fi
    log "$why but not joined; stopping the hotspot for up to 3 min so wlan0 can rejoin"
    touch "$RUN/probe-since"
    systemctl stop allsky-ap.service
    exit 0
fi
rm -f "$RUN/unlinked-since"

wlan0_channel || exit 0          # DFS: hotspot can't follow
if [ "$(cat "$RUN/channel" 2>/dev/null)" = "$chan" ]; then
    rm -f "$RUN/pending"
    prefer_stronger
elif [ "$(cat "$RUN/pending" 2>/dev/null)" = "$chan" ]; then
    restart "home Wi-Fi moved to channel $chan" "$(wlan0_bssid)"
else
    # wait for the next check (1 min) before following, in case it roams back
    echo "$chan" > "$RUN/pending"
fi
EOF
    chmod 755 /usr/local/sbin/allsky-ap-run /usr/local/sbin/allsky-ap-watchdog

    cat > "$UNITS/allsky-ap.service" <<'EOF'
[Unit]
Description=AllSky Wi-Fi hotspot (ap0, alongside the home Wi-Fi on wlan0)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/sbin/allsky-ap-run
ExecStopPost=-/usr/sbin/iw dev ap0 del
Restart=on-failure
RestartSec=60

[Install]
WantedBy=multi-user.target
EOF

    cat > "$UNITS/allsky-ap-watchdog.service" <<'EOF'
[Unit]
Description=Restart the AllSky hotspot if it died or the home Wi-Fi changed channel, and rejoin the home Wi-Fi if the router stops answering

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/allsky-ap-watchdog
EOF

    cat > "$UNITS/allsky-ap-watchdog.timer" <<'EOF'
[Unit]
Description=Check the AllSky hotspot every minute

[Timer]
OnBootSec=3min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
EOF
}

update_ap() {
    [ -f "$ETC/ap.env" ] || { echo "Not installed; use install." >&2; exit 1; }
    write_files
    rm -f /run/allsky-ap/pending /run/allsky-ap/unlinked-since /run/allsky-ap/gave-up \
          /run/allsky-ap/probe-since /run/allsky-ap/probed \
          /run/allsky-ap/{candidate,scanned,moved,refused}
    systemctl daemon-reload
    if systemctl is-enabled --quiet allsky-ap.service; then
        # go back to the access point wlan0 is on now; watchdog out of the way
        . "$LIB/common.sh"
        local bssid; bssid=$(wlan0_bssid || true)
        systemctl stop allsky-ap-watchdog.timer allsky-ap-watchdog.service
        if [ -n "$bssid" ]; then
            hotspot_restart_on "$bssid" || true
        else
            systemctl restart allsky-ap.service
        fi
        systemctl start allsky-ap-watchdog.timer
    fi
    sleep 10
    status_ap
}

uninstall_ap() {
    systemctl disable --now allsky-ap-watchdog.timer allsky-ap.service 2>/dev/null || true
    for r in "${UFW_RULES[@]}"; do ufw delete allow $r >/dev/null 2>&1 || true; done
    rm -f "$UNITS"/allsky-ap.service "$UNITS"/allsky-ap-watchdog.{service,timer} \
          /usr/local/sbin/allsky-ap-run /usr/local/sbin/allsky-ap-watchdog \
          "$NETWORK" "$UDEV"
    rm -rf "$LIB" "$ETC" /run/allsky-ap
    iw dev ap0 del 2>/dev/null || true
    udevadm control --reload
    networkctl reload
    systemctl daemon-reload
    echo "Hotspot removed (iw and hostapd packages left installed). Firewall rules left for ap0:"
    ufw status | grep ap0 || echo "  none"
}

status_ap() {
    systemctl --no-pager --lines=0 status allsky-ap.service || true
    echo
    iw dev 2>/dev/null | grep -E "Interface|channel|ssid|type" || true
    echo
    networkctl status ap0 --no-pager 2>/dev/null | grep -E "State|Address" || true
    echo
    journalctl -t allsky-ap -n 5 --no-pager || true
}

case "${1:-}" in
    install|update|uninstall) [ "$(id -u)" -eq 0 ] || { echo "Run with sudo." >&2; exit 1; } ;;
esac

case "${1:-}" in
    install) install_ap ;;
    update) update_ap ;;
    uninstall) uninstall_ap ;;
    status) status_ap ;;
    *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
