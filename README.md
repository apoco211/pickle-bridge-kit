# Pickle PC Bridge 설치 (Windows 10 / 11)

설치 페이지(버튼 하나): https://apoco211.github.io/pickle-bridge-kit/install.html

1. [**PickleBridgeSetup.exe 다운로드**](https://github.com/apoco211/pickle-bridge-kit/releases/latest/download/PickleBridgeSetup.exe)
2. 내려받은 `PickleBridgeSetup.exe`를 **더블클릭** — 파란 경고가 뜨면 **[추가 정보] → [실행]**
3. 바로 열리는 GUI 설정 화면에서 안내받은 **설치 비밀번호**를 입력하고 **[확인하고 설치 시작]** → 진행률·5단계·실시간 로그가 보이며 자동 설치

콘솔 창 없이 클릭하면 바로 설정 상황이 보이는 설치 마법사가 열립니다.

**다른 방법:** [`Pickle-Bridge-Install.bat`](./Pickle-Bridge-Install.bat) 더블클릭 · 또는 PowerShell에서 `irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1 | iex`

상세 매뉴얼: [docs/GUIDE.md](docs/GUIDE.md)

## 보안 · 배포 (v1.0.6)

- 브릿지(`pc-bridge.ps1`)에 **상수시간 토큰 비교**, **IP별 인증 실패 잠금**(5회 연속 실패 → 10분, HTTP 429 + `Retry-After`), **요청 속도 제한**, **보안 응답 헤더**(`nosniff` · `no-store` · `no-referrer`), **비밀값 마스킹 로그**·최소 오류 응답이 기본으로 들어 있습니다.
- 키 교체: `C:\pickle-bridge\rotate-keys.ps1 -Target token|render|all` (원문은 출력하지 않고 마스킹 미리보기만 보여 줍니다)
- 배포용 보안 점검표(수강생·고객 제공 전): [docs/SECURITY.md](docs/SECURITY.md)
- 사용기간 · 과금(라이선스) 준비 설계: [LICENSE-BILLING-DESIGN.md](LICENSE-BILLING-DESIGN.md)
  - 기본은 `license.json` 없음 = **로컬(소유자) 모드**로 그대로 동작합니다.
  - 수강생·유료 고객에게는 각 PC의 `C:\pickle-bridge\license.json`에 `license_url` + `license_key`를 두면 비공개 백엔드에서 기간·상태를 검증합니다. (만료·중지 시 `/exec` 등은 HTTP 403, `/ping`은 상태만 보고)

## macOS 지원 (`mac/` · 실험적 · 실기 확인 필요)

Windows 파일은 그대로 두고, **macOS용 브릿지 서버(`mac/pc_bridge.py`, Python 3 표준 라이브러리만)** 와 설치·제거 스크립트를 `mac/` 서브폴더에 추가했습니다.

**한 줄 설치** (macOS 12+ · Python 3.8+ · [실기 확인 필요])

```bash
curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/install.sh | bash
```

- 고정 토큰 자동 생성: `~/.pickle-bridge/token.txt` (`chmod 600` · 화면/로그/GitHub에 출력하지 않음)
- launchd 자동 실행: `~/Library/LaunchAgents/com.pickle.bridge.plist` (`--caffeinate` 옵션으로 절전 방지)
- Tailscale: 없으면 `brew install --cask tailscale` 안내 → 로그인 후 `tailscale funnel --bg 8787`
- API 계약은 Windows와 동일: `GET /ping` · `GET /lock` · `POST /exec` · `Authorization: Bearer <token>` · 선택적 라이선스 게이트(`license.json`)
- 추가 라우트: `GET/POST /file`(경로 안전 검사 · `~/.pickle-bridge/files` 샌드박스) · `/render-*` 는 ffmpeg/Chrome 감지·안내만 하는 **스텁(HTTP 501)**
- 제거: `curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/uninstall.sh | bash` (데이터 폴더는 확인 없이 삭제하지 않음)
- macOS 카톡 자동화는 Windows `KakaoTalkUI` 대신 **손쉬운 사용(Accessibility) 권한 + AppleScript**가 필요(선택 기능 · `[실기 확인 필요]`), Chrome CDP 예시는 [`mac/README.md`](mac/README.md)

자세한 사용법·API 표·보안·실기 체크리스트: [mac/README.md](mac/README.md)
