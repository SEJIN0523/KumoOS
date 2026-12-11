# KumoOS (Aokumo Rin Edition) v1.0

MacBook Pro 13-inch Early 2015(A1502)를 대상으로 한 Debian 13 amd64 기반 OS입니다. ISO에는 Sway, 24px Waybar, Firefox ESR, KumoFiler, KumoTray가 포함됩니다.

## ISO 만들기

- **GitHub Actions** — 저장소를 `main` 또는 `master`에 푸시하거나 Actions에서 **Build KumoOS Bootable ISO (A1502)**를 실행합니다. 성공한 실행에서 **KumoOS-v1.0-A1502-amd64-ISO** 아티팩트를 다운로드하고 압축을 풉니다.
- **로컬** — Debian 13 amd64의 Linux 파일시스템에 체크아웃한 뒤 아래 명령을 실행합니다. WSL2를 사용할 경우 Debian 환경에서 ISO 빌드에 필요한 chroot와 마운트를 사용할 수 있어야 합니다.

```sh
sudo bash iso-builder/build_kumoos_iso.sh
```

로컬 빌드는 `dist/KumoOS-v1.0-A1502-amd64.iso`와 SHA-256 체크섬을 생성합니다. Windows에서는 `Get-FileHash -Algorithm SHA256 .\KumoOS-v1.0-A1502-amd64.iso`의 결과를 함께 받은 `.sha256` 파일과 비교할 수 있습니다.

## A1502에서 부팅하고 설치하기

1. Rufus 또는 balenaEtcher로 ISO를 USB에 기록합니다. 기록 대상 USB의 기존 데이터가 지워집니다.
2. USB를 연결한 뒤 Mac을 켜면서 `Option(Alt)` 키를 길게 누르고 **EFI Boot**를 선택합니다.
3. 먼저 Live 메뉴로 부팅해 화면, 키보드, Wi-Fi, 사운드, 온도와 팬 센서를 확인합니다. 설치하려면 재부팅 후 Debian 설치기 항목을 선택합니다. 전체 디스크 암호화를 사용하려면 파티션 단계에서 암호화된 LVM을 선택합니다.

## 데스크톱 사용

- `Super+D` 앱 메뉴, `Super+E` KumoFiler, `Super+P` KumoTray, `Super+Escape` 화면 잠금. Waybar의 온도를 클릭해도 KumoTray가 열립니다.
- KumoFiler는 HJKL·방향키 탐색, Space 미리보기, Enter·더블클릭으로 폴더나 파일 열기를 지원합니다.
- KumoTray는 Intel CPU 온도와 Apple SMC 팬 회전수를 읽고 밝기, 볼륨, Wi-Fi, Bluetooth를 제어합니다. 터보 부스트 변경에는 관리자 인증이 필요하고, 전원 상태가 바뀌면 TLP 정책이 다시 적용될 수 있습니다. 배터리 충전 제한은 Linux에서 비활성화됩니다.
- 앱 메뉴에서 **Kumo Firefox**를 열면 AV1 차단과 슬림 UI 설정이 적용된 전용 Firefox ESR 프로필이 시작됩니다.

ISO에는 TLP·mbpfan 설정과 UFW, DNS-over-TLS, MAC 랜덤화, 잠금 중 신규 USB 차단 설정이 들어갑니다. 언더볼팅 스크립트는 `/usr/share/kumoos/scripts/`에 포함되며, 실제 A1502에서 값과 동작을 확인한 뒤 개별 적용합니다.
