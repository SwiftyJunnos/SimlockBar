# SimlockBar

[English](README.md) · 한국어

여러 Mac의 [Simlock](https://github.com/callstackincubator/simlock) 상태를 메뉴바에서 보여 주는 비공식 macOS 앱입니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/popover-dark.png">
  <img src="docs/images/popover-light.png" width="340" alt="기기별 리스 현황과 대기열을 표시한 SimlockBar 팝오버">
</picture>

- 기기별 리스 현황
- 리스 중인 세션의 제목과 리스 기간
- 대기열과 대기 중인 세션
- 영어, 한국어, 중국어(간체·번체), 일본어 지원

## 설치

1. [SimlockBar.dmg](https://github.com/SwiftyJunnos/SimlockBar/releases/latest/download/SimlockBar.dmg)를 내려받아 엽니다.
2. SimlockBar를 Applications 폴더로 옮긴 뒤 실행합니다.

새 버전은 자동으로 내려받습니다. 팝오버에서 **업데이트하고 다시 시작**을 누르거나 앱을 종료하면 설치됩니다.

macOS 13 이상이 필요합니다. 소스에서 빌드하려면 Swift 6 이상을 설치하고 아래 명령을 실행하세요.

```bash
git clone https://github.com/SwiftyJunnos/SimlockBar.git
cd SimlockBar
./scripts/bundle.sh --install
open ~/Applications/SimlockBar.app
```

## 기기 추가

이 Mac은 자동으로 연결됩니다. 다른 Mac은 **설정… → 기기 추가**에서 HTTP나 SSH로 연결하세요.

직접 입력한 토큰은 `~/.config/simlock-menubar/config.json`에 평문으로 저장됩니다. 원하지 않으면 토큰 파일을 지정하세요.

## 라이선스

[MIT](LICENSE)
