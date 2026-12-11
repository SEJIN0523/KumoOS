#!/usr/bin/env bash
# ==============================================================================
# File: 01_kumo_core_thermal.sh
# OS: KumoOS (Aokumo Rin Edition) - Target: MacBook Pro Early 2015 (A1502)
# Purpose: Freezer Architecture (Broadwell CPU 언더볼팅, 터보 억제, 선제 팬 쿨링)
# ==============================================================================

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
   echo "[ERROR] root 권한(sudo)으로 실행해야 합니다."
   exit 1
fi

echo ">>> [1/5] KumoOS Freezer 코어 패키지 설치..."
apt-get update
apt-get install -y --no-install-recommends \
    thermald \
    tlp \
    tlp-rdw \
    mbpfan \
    intel-microcode \
    msr-tools \
    cpufrequtils \
    lm-sensors \
    git \
    build-essential

echo ">>> [2/5] intel-undervolt 빌드 및 적용 (-55mV 냉동고 프로파일)..."
if ! command -v intel-undervolt &> /dev/null; then
    cd /tmp
    rm -rf intel-undervolt
    git clone https://github.com/kitsunyan/intel-undervolt.git
    cd intel-undervolt
    ./configure --enable-systemd
    make
    make install
    cd /
    rm -rf /tmp/intel-undervolt
fi

cat << 'EOF' > /etc/intel-undervolt.conf
# Intel Broadwell i5-5257U / i5-5287U Safe Undervolt Profile
undervolt 0 'CPU' -55
undervolt 1 'GPU' -45
undervolt 2 'CPU Cache' -55
undervolt 3 'System Agent' 0
undervolt 4 'Analog I/O' 0

# 75도 이상 도달 시 선제 스로틀링 (오븐 방지)
power package 18 15
tjoffset -25
daemon undervolt:once
daemon power
daemon tjoffset
EOF

systemctl enable --now intel-undervolt.service

echo ">>> [3/5] TLP 저발열 클럭 상한 설정 (일상 작업 42~48°C 유지)..."
cat << 'EOF' > /etc/tlp.d/01-kumo-freezer.conf
CPU_SCALING_GOVERNOR_ON_AC=powersave
CPU_SCALING_GOVERNOR_ON_BAT=powersave
CPU_ENERGY_PERF_POLICY_ON_AC=balance_power
CPU_ENERGY_PERF_POLICY_ON_BAT=power

CPU_MIN_PERF_ON_AC=0
CPU_MAX_PERF_ON_AC=85
CPU_MIN_PERF_ON_BAT=0
CPU_MAX_PERF_ON_BAT=65

# 평상시 터보 부스트 차단 (KumoTray에서 수동 오븐 모드 토글 가능)
CPU_BOOST_ON_AC=0
CPU_BOOST_ON_BAT=0
CPU_HWP_DYN_BOOST_ON_AC=0
CPU_HWP_DYN_BOOST_ON_BAT=0
EOF

systemctl enable --now tlp.service
tlp start

echo ">>> [4/5] mbpfan 쿨링 커브 설정 (52°C 선제 냉각)..."
cat << 'EOF' > /etc/mbpfan.conf
[general]
min_fan_speed = 1300
max_fan_speed = 6199
low_temp = 52
high_temp = 65
max_temp = 76
polling_interval = 1
EOF

systemctl enable --now mbpfan.service
systemctl enable --now thermald.service

echo ">>> [5/5] GRUB 커널 파라미터 및 OS 브랜딩 업데이트..."
GRUB_FILE="/etc/default/grub"
if [[ -f "$GRUB_FILE" ]]; then
    cp "$GRUB_FILE" "${GRUB_FILE}.bak.$(date +%Y%m%d%H%M%S)"
    sed -i 's|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT="quiet splash intel_pstate=active mitigations=auto"|' "$GRUB_FILE"
    update-grub
fi

echo "=================================================================="
echo " [완료] KumoOS Freezer 열 제어 코어 세팅이 완료되었습니다."
echo "=================================================================="
