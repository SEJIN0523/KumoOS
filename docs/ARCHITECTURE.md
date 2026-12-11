# KumoOS (Aokumo Rin Edition) System Architecture Blueprint v1.0

## 1. 프로젝트 정체성 및 브랜딩 (Identity & Branding)
- **OS Name:** KumoOS (쿠모 OS - Aokumo Rin Edition)
- **Target Hardware:** MacBook Pro 13-inch Early 2015 (A1502 / Core i5 Broadwell / 16GB RAM / 2TB NVMe)
- **Official Emblem:** Option 1 ("The Flat Crest" - Pure Snow White Cloud Outline + Aokumo Sky 4-Point Star)
- **Color Palette (Aokumo Theme):**
  - `Base Background`: `#0B1120` (Deep Maid Navy)
  - `Surface / Panel`: `#162032` (Slate Cloud)
  - `Primary Accent`: `#38BDF8` (Aokumo Sky)
  - `Text / Highlight`: `#F8FAFC` (Pure Snow)
  - `Thermal Warning`: `#F97316` (Oven Orange - CPU > 65°C)

## 2. 핵심 엔지니어링 아키텍처
### A. 코어 & 열 관리 (Freezer Architecture)
- **Base System:** Debian 13 (Trixie) Minimal (불필요한 백그라운드 데몬 배제, 부팅 시 RAM < 450MB)
- **Thermal Control:**
  - `intel-undervolt`: CPU Core `-55mV`, CPU Cache `-55mV`, Intel Iris 6100 GPU `-45mV`
  - `TLP`: 평상시 Turbo Boost 비활성화(`CPU_BOOST_ON_AC=0`), 클럭 상한 85% 제한 → 일상 작업 온도 **42~48°C (냉동고 모드 ❄️)** 유지
  - `mbpfan`: 52°C부터 저소음 선제 쿨링 개시, 65°C 초과 시 '오븐 주의 🔥' 알림 트리거

### B. 13.3인치 화면 극대화 GUI (Zero-Deadspace UX)
- **Compositor:** Wayland + **Sway** (GPU 연산 최소화)
- **Layout Strategy:** 자동 타일링(Tiling) + 탭(Tabbed) 하이브리드 모드. 창 타이틀바 완전 제거, 테두리 `1px` 최소화.
- **Status Bar (`Waybar`):** 화면 최상단 `24px` 고정. 좌측(KumoOS 로고 + 워크스페이스), 중앙(활성 창 탭), 우측(`[❄️ 냉동고 44°C]`, Wi-Fi, 배터리, 시계).
- **Browser (`Firefox Hardened`):**
  - `userChrome.css` 주입으로 탭 바 + 주소창을 한 줄(One-Line UI)로 압축 및 자동 숨김.
  - `Betterfox` 프라이버시/보안 튜닝 + **AV1 코덱 강제 차단** (Iris 6100 GPU 가속 코덱인 H.264/VP9만 허용하여 유튜브 시청 시 발열 원천 차단).

### C. 보안 아키텍처 (Level 2: Isolation & Integrity)
- **Disk Encryption:** 설치 시 LUKS2 전체 디스크 암호화.
- **Network Hardening:** UFW 인바운드 전면 차단, `systemd-resolved` DNS-over-TLS(DoT) 암호화, Wi-Fi MAC 주소 랜덤화.
- **App Sandboxing:** `AppArmor` 강제 적용으로 브라우저 및 외부 앱의 개인 파일 접근 격리.
- **Physical Security:** `swaylock` 기반 아오쿠모 린 테마 잠금 화면 + 잠금 상태 시 신규 USB 장치 연결 차단(BadUSB 방어).

## 3. 자체 개발 네이티브 소프트웨어 스펙 (Rust + GTK4)
투박한 리눅스 기본 툴을 대체하는 초경량 네이티브 앱 (앱당 RAM 점유율 25MB 미만, 0.1초 콜드 스타트):
1. **`KumoFiler` (파일 탐색기):** macOS 파인더 스타일 컬럼 뷰(Miller Columns), 키보드 방향키(`HJKL`) 탐색, `Space` 키 즉시 미리보기.
2. **`KumoTray` (통합 냉동고 제어 센터):** 상단 바 클릭 시 드롭다운되는 제어 패널. 실시간 코어 온도 그래프, 밝기/볼륨 슬라이더, 터보 부스트(오븐 모드) 수동 토글 스위치 제공.
