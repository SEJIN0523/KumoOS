#!/usr/bin/env bash
# ==============================================================================
# File: 04_firefox_aokumo_tune.sh
# OS: KumoOS (Aokumo Rin Edition)
# Purpose: Firefox 데드스페이스 제로(One-Line UI) + AV1 코덱 차단 + Betterfox 보안 튜닝
# ==============================================================================

set -euo pipefail

FF_DIR="$HOME/.mozilla/firefox"
if [[ ! -d "$FF_DIR" ]]; then
    echo "[INFO] Firefox 프로필 폴더가 없어 기본 프로필을 초기화합니다..."
    timeout 5s firefox --headless || true
fi

PROFILE_DIR=$(find "$FF_DIR" -maxdepth 1 -type d -name "*.default*" | head -n 1)
if [[ -z "$PROFILE_DIR" ]]; then
    echo "[ERROR] Firefox 프로필 디렉토리를 찾을 수 없습니다."
    exit 1
fi

echo ">>> 대상 프로필: $PROFILE_DIR"
mkdir -p "$PROFILE_DIR/chrome"

# 1. user.js: AV1 차단 (CPU 발열 방지) + VA-API 강제 + 프라이버시 하드닝
cat << 'EOF' > "$PROFILE_DIR/user.js"
// KumoOS Firefox Performance, Thermal & Privacy Profile
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);

// [발열 핵심] Broadwell 미지원 AV1 코덱 차단 -> H.264 / VP9 GPU 가속 유도
user_pref("media.av1.enabled", false);
user_pref("media.ffmpeg.vaapi.enabled", true);
user_pref("media.hardware-video-decoding.force-enabled", true);
user_pref("gfx.webrender.all", true);

// [보안 및 프라이버시] 텔레메트리 및 트래킹 차단
user_pref("toolkit.telemetry.enabled", false);
user_pref("toolkit.telemetry.unified", false);
user_pref("datareporting.healthreport.uploadEnabled", false);
user_pref("privacy.trackingprotection.enabled", true);
user_pref("privacy.trackingprotection.socialtracking.enabled", true);
user_pref("dom.security.https_only_mode", true);
EOF

# 2. userChrome.css: 아오쿠모 린 테마 + 13인치 데드스페이스 제거 (탭/주소창 초슬림 압축)
cat << 'EOF' > "$PROFILE_DIR/chrome/userChrome.css"
/* KumoOS Aokumo Rin Edition - Zero-Deadspace Compact UI */
:root {
  --kumo-bg: #0B1120 !important;
  --kumo-surface: #162032 !important;
  --kumo-accent: #38BDF8 !important;
  --kumo-text: #F8FAFC !important;
  --tab-min-height: 26px !important;
}

#navigator-toolbox {
  background-color: var(--kumo-bg) !important;
  border-bottom: 1px solid #1E293B !important;
}

/* 탭 높이 극단적 축소 (13인치 세로 화면 확보) */
.tabbrowser-tab {
  min-height: 26px !important;
  max-height: 26px !important;
  font-size: 12px !important;
}

.tab-background[selected="true"] {
  background-color: var(--kumo-surface) !important;
  border-top: 2px solid var(--kumo-accent) !important;
}

/* 주소창 슬림화 */
#nav-bar {
  min-height: 30px !important;
  max-height: 30px !important;
  background-color: var(--kumo-surface) !important;
  padding-top: 0px !important;
  padding-bottom: 0px !important;
}

#urlbar-container {
  min-height: 24px !important;
  max-height: 24px !important;
}

#urlbar {
  min-height: 24px !important;
  font-size: 12px !important;
  background-color: var(--kumo-bg) !important;
  color: var(--kumo-text) !important;
  border: 1px solid #334155 !important;
}

/* 불필요한 창 제어 버튼(최소화/최대화/닫기) 제거 - Sway 타일링 환경 */
.titlebar-buttonbox-container {
  display: none !important;
}
EOF

echo "=================================================================="
echo " [완료] Firefox 아오쿠모 린 슬림 UI 및 저발열 설정이 적용되었습니다."
echo "=================================================================="
