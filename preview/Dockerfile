FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive
ENV XDG_RUNTIME_DIR=/tmp/runtime-kumo
ENV WLR_BACKENDS=headless
ENV WLR_LIBINPUT_NO_DEVICES=1
ENV MOZ_ENABLE_WAYLAND=1

# 1. Wayland(Sway), Waybar, Firefox ESR, VNC 웹 스트리밍(wayvnc + noVNC) 설치
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    sway \
    swaybg \
    waybar \
    wofi \
    foot \
    grim \
    slurp \
    wl-clipboard \
    mako-notifier \
    firefox-esr \
    fonts-noto-cjk \
    fonts-jetbrains-mono \
    papirus-icon-theme \
    wayvnc \
    novnc \
    websockify \
    python3 \
    procps \
    && rm -rf /var/lib/apt/lists/*

# 2. 일반 사용자(kumo) 생성 및 런타임 디렉토리 세팅
RUN useradd -m -s /bin/bash kumo && \
    mkdir -p /tmp/runtime-kumo /home/kumo/.config /home/kumo/Pictures/Screenshots && \
    chown -R kumo:kumo /tmp/runtime-kumo /home/kumo

# 3. KumoOS 설정 파일 및 에셋 복사
COPY configs/sway /home/kumo/.config/sway
COPY configs/waybar /home/kumo/.config/waybar
COPY assets /home/kumo/assets
COPY scripts/04_firefox_aokumo_tune.sh /usr/local/bin/tune-firefox.sh
COPY preview/start-preview.sh /usr/local/bin/start-preview.sh

RUN chmod +x /usr/local/bin/tune-firefox.sh /usr/local/bin/start-preview.sh && \
    chown -R kumo:kumo /home/kumo

USER kumo
WORKDIR /home/kumo

# 4. Firefox 아오쿠모 린 슬림 UI 사전 적용
RUN /usr/local/bin/tune-firefox.sh || true

EXPOSE 6080

CMD ["/usr/local/bin/start-preview.sh"]
