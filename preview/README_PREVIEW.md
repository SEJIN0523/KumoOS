# KumoOS 가상 GUI 프리뷰 가이드 (Windows 로컬 검증용)

## 1. 실행 방법
Windows PowerShell 또는 터미널에서 프로젝트 루트(`a1502-liteos/`)로 이동한 뒤 아래 명령어를 실행합니다.

```powershell
# 1. 가상 프리뷰 이미지 빌드 (최초 1회, 약 1~2분 소요)
docker build -t kumoos-preview -f preview/Dockerfile .

# 2. KumoOS GUI 컨테이너 백그라운드 실행
docker run -d --name kumoos-gui -p 6080:6080 kumoos-preview
```

## 2. 화면 접속 및 테스트 방법
1. Windows 크롬/엣지 브라우저를 열고 **`http://localhost:6080/vnc.html`** 로 접속합니다.
2. `Connect` 버튼을 누르면 **KumoOS의 실제 Sway 데스크탑과 상단 24px Waybar**가 나타납니다!
3. 테스트해 볼 항목:
   - 상단 Waybar의 KumoOS 로고, 아오쿠모 린 컬러 테마(`#0B1120`, `#38BDF8`), 시계/상태 표시 확인
   - 터미널(`foot`) 실행 후 `firefox-esr`를 입력해 **상단 한 줄 압축 UI(`userChrome.css`)** 직접 확인
   - 창 분할(`Super + T` 탭 전환) 및 여백 제로 레이아웃 확인

## 3. 종료 및 정리
```powershell
docker stop kumoos-gui && docker rm kumoos-gui
```
