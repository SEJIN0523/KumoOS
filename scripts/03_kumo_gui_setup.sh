#!/usr/bin/env bash
# ==============================================================================
# File: 03_kumo_gui_setup.sh
# OS: KumoOS (Aokumo Rin Edition)
# Purpose: Wayland(Sway), Waybar, 스크린샷 파이프라인, Intel Iris 6100 VA-API 가속 설치
# ==============================================================================

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
   echo "[ERROR] root 권한(sudo)으로 실행해야 합니다."
   exit 1
fi

echo ">>> [1/3] 초경량 Wayland GUI 및 유틸리티 패키지 설치..."
apt-get update
apt-get install -y --no-install-recommends \
    sway \
    swaybg \
    swayidle \
    swaylock \
    waybar \
    wofi \
    foot \
    grim \
    slurp \
    wl-clipboard \
    mako-notifier \
    brightnessctl \
    pipewire \
    pipewire-pulse \
    wireplumber \
    fonts-noto-cjk \
    fonts-jetbrains-mono \
    papirus-icon-theme

echo ">>> [2/3] Intel Iris Graphics 6100 (Broadwell) 하드웨어 비디오 가속 드라이버 설치..."
apt-get install -y --no-install-recommends \
    intel-media-va-driver \
    i965-va-driver \
    vainfo \
    mesa-vulkan-drivers

echo ">>> [3/3] Wayland 네이티브 환경변수 전역 등록..."
cat << 'EOF' > /etc/environment.d/90-kumo-wayland.conf
MOZ_ENABLE_WAYLAND=1
QT_QPA_PLATFORM=wayland
GDK_BACKEND=wayland
XDG_CURRENT_DESKTOP=sway
LIBVA_DRIVER_NAME=iHD
EOF

echo "=================================================================="
echo " [완료] KumoOS GUI 및 하드웨어 가속 환경 설치가 완료되었습니다."
echo "=================================================================="
