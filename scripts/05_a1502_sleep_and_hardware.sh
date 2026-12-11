#!/usr/bin/env bash
# Configure A1502 suspend, backlight access and Broadcom Wi-Fi.
set -euo pipefail

if (( EUID != 0 )); then
    echo '이 설정은 root 권한으로 적용해야 합니다.' >&2
    exit 1
fi

root=/
if (( $# != 0 )); then
    if [[ $# != 2 || $1 != --root || ! -d $2/etc ]]; then
        echo '사용법: 05_a1502_sleep_and_hardware.sh [--root 이미지_루트]' >&2
        exit 2
    fi
    root="$(realpath -- "$2")"
    [[ $root != / ]] || exit 2
fi

etc="${root%/}/etc"
install -d -m 0755 "$etc/systemd/logind.conf.d" "$etc/systemd/sleep.conf.d" \
    "$etc/udev/rules.d" "$etc/NetworkManager/conf.d"

cat > "$etc/systemd/logind.conf.d/60-kumo-lid.conf" <<'CONF'
[Login]
HandleLidSwitch=suspend
HandleLidSwitchExternalPower=suspend
HandleLidSwitchDocked=ignore
CONF

# systemd tries the available kernel sleep modes in this order.
cat > "$etc/systemd/sleep.conf.d/60-kumo-sleep.conf" <<'CONF'
[Sleep]
MemorySleepMode=deep s2idle
CONF

cat > "$etc/udev/rules.d/90-kumo-backlight.rules" <<'RULES'
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/usr/bin/chgrp video %S%p/brightness", RUN+="/usr/bin/chmod g+w %S%p/brightness"
ACTION=="add", SUBSYSTEM=="leds", KERNEL=="smc::kbd_backlight", RUN+="/usr/bin/chgrp video %S%p/brightness", RUN+="/usr/bin/chmod g+w %S%p/brightness"
RULES

cat > "$etc/NetworkManager/conf.d/kumo-wifi-powersave.conf" <<'CONF'
[connection]
wifi.powersave=2
CONF

if [[ $root == / ]]; then
    echo 'A1502 설정을 저장했습니다. 재부팅 후 설정이 적용됩니다.'
fi
