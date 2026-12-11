#!/usr/bin/env bash
set -euo pipefail

export XDG_RUNTIME_DIR=/tmp/runtime-kumo
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

export WLR_BACKENDS=headless
export WLR_LIBINPUT_NO_DEVICES=1
export WAYLAND_DISPLAY=wayland-1

echo ">>> [1/3] KumoOS Headless Sway 컴포지터 시작..."
sway -c /home/kumo/.config/sway/config &
SWAY_PID=$!
sleep 2

# A1502 논리 해상도(1440x900 HiDPI 스케일 기준)로 가상 디스플레이 설정
swaymsg output HEADLESS-1 resolution 1440x900 scale 1 || true

echo ">>> [2/3] WayVNC 서버 시작 (127.0.0.1:5900)..."
wayvnc 127.0.0.1 5900 &
sleep 1

echo ">>> [3/3] noVNC 웹 브릿지 시작 (http://localhost:6080/vnc.html)..."
echo "=================================================================="
echo " KumoOS GUI 프리뷰가 준비되었습니다!"
echo " 브라우저에서 http://localhost:6080/vnc.html 로 접속하세요."
echo "=================================================================="

websockify --web=/usr/share/novnc/ 6080 127.0.0.1:5900
wait $SWAY_PID
