# SimlockBar

여러 Mac의 [Simlock](https://github.com/callstackincubator/simlock) 상태를 한눈에 모니터링하는 macOS 네이티브 메뉴바 앱입니다. Simlock의 공식 앱이 아닌 개인 프로젝트입니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/popover-dark.png">
  <img src="docs/images/popover-light.png" width="340" alt="기기별 리스 현황, 리스 중인 세션, 대기열을 표시한 팝오버">
</picture>

*이미지의 기기와 세션은 샘플 데이터입니다.*

## 요구 사항

- macOS 13 이상
- Swift 5.9 이상 (Xcode 또는 Command Line Tools)
- 모니터링할 기기에서 실행 중인 Simlock (0.12.0에서 확인)

## 주요 기능

- **메뉴바 상시 표시**: `2/2`, `Air 2/2 · Pro 0/2 · Q1` 형태로 기기별 리스 현황(`m/n`)과 대기열 수(`Q`) 표시
- **세션 타이틀 자동 매핑**: Simlock `requesterId` (`claude-code:<uuid>` 등)를 아래 순서로 자동 해석
  1. T3 Code 로컬 DB (`~/.t3/userdata/statev2.sqlite`, read-only 인덱스 조회)
  2. Claude Code 로컬 세션 파일 (`~/.claude/projects/*/<uuid>.jsonl`)
  3. Simlock `--label`
  4. 축약 `requesterId`
- **리스 기간 표시**: 리스 경과 시간과 대기 시간을 분 단위로 표시. 만료까지 5분 이하로 남으면 `3분 후 만료`처럼 알림 (정확한 시작·만료 시각은 행의 도움말에 표시)
- **통합 대기열(Queue)**: Gateway 대기열과 각 Worker 로컬 대기열을 중복 없이 합쳐 표시
- **저부하 설계**: 로컬 Simlock 데몬은 Unix 소켓(`daemon.sock`) NDJSON으로 직접 통신(~2ms, Node.js 프로세스 미생성)

## 앱 내 설정

팝오버 하단의 **설정…** 버튼을 누르면 설정 창이 열립니다. 변경 사항은 자동으로 저장되고 메뉴바에 바로 반영됩니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
  <img src="docs/images/settings-light.png" width="500" alt="기기, 일반, 세션 제목 위치를 설정하는 창">
</picture>

- **기기**:
  - 스위치로 모니터링을 켜고 끄며, 행의 `⋯` 메뉴에서 편집 · 연결 테스트 · 순서 변경 · 삭제
  - 연결 방식 선택: **로컬 자동**, **로컬 Gateway**, **로컬 Worker**, **원격 HTTP (Bearer 토큰 / 토큰 파일 선택)**, **원격 SSH (원격 T3 타이틀 조회 포함)**, **Unix 소켓**
  - 켜 둔 기기는 현재 연결 상태와 리스 현황을 행에 표시
- **일반**:
  - macOS 로그인 시 자동 실행 토글
  - 새로고침 주기(2~30초), Simlock 콘솔 주소
- **세션 제목을 찾는 위치**: T3 Code 데이터베이스와 Claude 세션 폴더 경로 (비워 두면 찾지 않음)

설정은 `~/.config/simlock-menubar/config.json`에 `0600` 권한으로 저장됩니다. 직접 입력한 Bearer 토큰도 이 파일에 평문으로 저장됩니다. 토큰을 따로 관리하려면 **토큰 파일**을 선택하세요.

## 빌드 및 설치

```bash
git clone https://github.com/SwiftyJunnos/SimlockBar.git
cd SimlockBar
./scripts/bundle.sh --install
open ~/Applications/SimlockBar.app
```

테스트:

```bash
swift test
```

화면 캡처(메뉴를 열지 않고 별도로 렌더링):

```bash
swift build && .build/debug/SimlockBar --screenshot-dir screenshots
```

디버그 빌드는 실제 상태와 함께 다중 기기 · 대기열 · 연결 실패 샘플도 캡처합니다. `*-live-*` 캡처에는 실제 세션 제목이 나오므로 `screenshots/`는 Git에서 제외합니다.
