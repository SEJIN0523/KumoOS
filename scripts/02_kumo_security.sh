#!/usr/bin/env bash
# ==============================================================================
# File: 02_kumo_security.sh
# OS: KumoOS (Aokumo Rin Edition) - Level 2 Isolation & Integrity Security
# Purpose: UFW 인바운드 차단, 커널 sysctl 하드닝, DoT 암호화 DNS, MAC 랜덤화, BadUSB 방어
# ==============================================================================

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
   echo "[ERROR] root 권한(sudo)으로 실행해야 합니다."
   exit 1
fi

echo ">>> [1/5] 보안 필수 데몬 설치 (UFW, AppArmor, systemd-resolved)..."
apt-get update
apt-get install -y --no-install-recommends \
    ufw \
    apparmor \
    apparmor-utils \
    systemd-resolved

echo ">>> [2/5] UFW 방화벽 인바운드 전면 차단..."
ufw default deny incoming
ufw default allow outgoing
ufw --force enable

echo ">>> [3/5] 커널 네트워크 및 메모리 보안 파라미터(sysctl) 하드닝..."
cat << 'EOF' > /etc/sysctl.d/99-kumo-security.conf
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.randomize_va_space = 2
EOF

sysctl --system

echo ">>> [4/5] DNS-over-TLS(DoT) 및 Wi-Fi MAC 주소 랜덤화..."
mkdir -p /etc/systemd/resolved.conf.d
cat << 'EOF' > /etc/systemd/resolved.conf.d/kumo-dot.conf
[Resolve]
DNS=1.1.1.1#cloudflare-dns.com 9.9.9.9#dns.quad9.net
DNSOverTLS=yes
DNSSEC=yes
EOF

systemctl restart systemd-resolved

mkdir -p /etc/NetworkManager/conf.d
cat << 'EOF' > /etc/NetworkManager/conf.d/kumo-mac-rand.conf
[device]
wifi.scan-rand-mac-address=yes

[connection]
wifi.cloned-mac-address=random
ethernet.cloned-mac-address=random
EOF

echo ">>> [5/5] 화면 잠금(swaylock) 시 신규 USB 장치 연결 차단 (BadUSB 방어)..."
cat << 'EOF' > /etc/udev/rules.d/99-kumo-usbguard.rules
# 화면 잠금 상태일 때 새로 꽂히는 USB 저장장치 및 HID 장치 자동 차단
ACTION=="add", SUBSYSTEM=="usb", PROGRAM="/usr/bin/pgrep -x swaylock", ATTR{authorized}="0"
EOF

udevadm control --reload-rules

echo "=================================================================="
echo " [완료] KumoOS Level 2 보안 아키텍처 적용이 완료되었습니다."
echo "=================================================================="
