# Pickle PC Bridge — macOS 지원 (`mac/`)

Windows용 키트(`setup.ps1` · `PickleBridgeSetup.exe` · `monitor.html`)는 그대로 두고,
**macOS에서 도는 같은 계약의 브릿지 서버**를 `mac/` 서브폴더에 추가했습니다.

- 서버: `mac/pc_bridge.py` — **Python 3.8+ 표준 라이브러리만** 사용(설치할 패키지 없음)
- 설치: `mac/install.sh` — 한 줄 설치 · 토큰 자동 생성 · launchd 자동 실행 · Tailscale Funnel 안내
- 제거: `mac/uninstall.sh` — launchd 언로드 · plist 제거 (데이터 폴더는 확인 없이 지우지 않음)

> 이 문서에서 `[실기 확인 필요]` 라고 표시한 항목은 **실제 Mac에서 아직 검증하지 않은**
> 내용입니다. 검증은 Linux에서 모의 HTTP 테스트까지만 마쳤습니다(아래 "검증" 절 참고).

---

## 1. 요구사항

| 항목 | 필요성 | 비고 |
|---|---|---|
| macOS 12+ (Apple Silicon / Intel) | 필수 | `scutil`·`launchd`·`caffeinate` 사용 |
| Python 3.8 이상 | 필수 | macOS 기본 `python3`(Xcode CLT) 또는 `brew install python` |
| Tailscale | 선택(외부 접속 시) | `brew install --cask tailscale` · 앱 설치 후 로그인 |
| ffmpeg / ffprobe | 선택(렌더 확장 시) | `brew install ffmpeg` — 현재는 감지·안내만 함 |
| Google Chrome | 선택(CDP 사용 시) | `/Applications/Google Chrome.app` |

---

## 2. 설치 (한 줄)

```bash
curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/install.sh | bash
```

설치 스크립트가 하는 일:

1. `~/.pickle-bridge/` 폴더 생성(`chmod 700`) + `pc_bridge.py` 배치
2. **고정 토큰 자동 생성** → `~/.pickle-bridge/token.txt` (`chmod 600`, 32자리 hex, CSPRNG).
   토큰 원문은 **화면·로그·GitHub에 출력하지 않습니다.**
3. Tailscale 설치 확인 → 없으면 `brew install --cask tailscale` 또는 수동 설치 안내
4. launchd plist 생성·로드 → `~/Library/LaunchAgents/com.pickle.bridge.plist`
   - `RunAtLoad` · `KeepAlive` · 10초 Throttle · 로그 `bridge.stdout.log` / `bridge.stderr.log`
5. 로컬 `GET /ping` 자가 확인(토큰은 표준입력 설정으로만 curl에 전달 — 프로세스 인자에 안 남음)
6. Tailscale이 로그인돼 있으면 `tailscale funnel --bg 8787` 시도, 아니면 안내만 출력

### 옵션

```bash
# 절전 방지 포함 (launchd 실행을 caffeinate -i 로 감쌈)
curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/install.sh | bash -s -- --caffeinate

# 포트 변경 / plist만 만들고 시작 안 함
curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/install.sh | bash -s -- --port=8787 --no-start
```

### 로컬 클론에서 설치(개발용)

```bash
git clone https://github.com/apoco211/pickle-bridge-kit.git
bash pickle-bridge-kit/mac/install.sh            # 옆의 pc_bridge.py를 로컬 복사
```

### 외부 접속 (Tailscale Funnel)

```bash
tailscale up                    # 로그인(최초 1회)
tailscale funnel --bg 8787      # 처음 1회는 안내되는 관리 콘솔에서 Funnel 활성화
tailscale funnel status         # 공개 https://<머신>.<tailnet>.ts.net 주소 확인
```

> 공개 주소는 `https://<PC이름>.<tailnet>.ts.net` 처럼 **사용자마다 다릅니다.** README·이슈·스크린샷에 실제 주소를 올리지 마세요.

### 상태 확인 · 로그

```bash
launchctl print gui/$(id -u)/com.pickle.bridge | head -20
tail -f ~/.pickle-bridge/bridge.log
curl -s -H "Authorization: Bearer $(cat ~/.pickle-bridge/token.txt)" http://127.0.0.1:8787/ping
```

---

## 3. 제거

```bash
curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/uninstall.sh | bash
```

- launchd 언로드 + `~/Library/LaunchAgents/com.pickle.bridge.plist` 삭제
- `~/.pickle-bridge` 는 **삭제하지 않습니다**(토큰·로그·파일 보존). 완전 제거 방법을 안내만 합니다.
- `--purge` 는 **대화형 터미널에서 `DELETE` 를 직접 입력해야만** 삭제합니다(파이프 실행에서는 거부).
- Tailscale Funnel은 자동으로 끄지 않습니다 — `tailscale funnel --bg off` 또는 관리 콘솔에서 끄세요.

---

## 4. API 계약 (Windows `pc-bridge.ps1` 과 동일)

모든 응답에 아래 헤더가 붙습니다.

```
Access-Control-Allow-Origin: *
Access-Control-Allow-Headers: Authorization, Content-Type, X-Render-Key
Access-Control-Allow-Methods: GET, POST, OPTIONS
Access-Control-Max-Age: 600
Access-Control-Expose-Headers: Retry-After
X-Content-Type-Options: nosniff
Cache-Control: no-store
Referrer-Policy: no-referrer
```

`OPTIONS` preflight는 인증 없이 `204`로 응답합니다.

### 4.1 `GET /ping`

```bash
curl -s -H "Authorization: Bearer <token>" http://127.0.0.1:8787/ping
```

```json
{"ok":true,"version":"2.3.1-sec-mac","host":"MacBook-Pro","user":"me","os":"macOS 15.2 (arm64)","time":"2027-01-01T20:30:00","busy":false,"owner":"","license_status":"local"}
```

- `busy`·`owner` 는 직렬 잠금(`/exec`) 상태입니다.
- 라이선스 게이트가 켜져 있으면 `license_ok` · `license_plan` · `license_expires_at` 가 추가되고,
  **게이트로 막혀 있어도 `/ping` 은 200 + 상태만** 보고합니다(Windows v2.1과 동일).

### 4.2 `GET /lock`

```json
{"ok":true,"busy":false,"owner":"","since":"","cmd":""}
```

`/exec` 실행 중에는 `busy:true`, `owner`, `since`(시작 시각), `cmd`(명령 앞 80자, 비밀값 마스킹)가 보입니다.

### 4.3 `POST /exec`

요청 JSON:

```json
{"cmd":"sw_vers","timeout":180,"owner":"my-ai","nolock":false,"waitSec":60}
```

| 필드 | 기본 | 동작 |
|---|---|---|
| `cmd` | (필수) | `/bin/zsh -lc <cmd>` 로 실행 (zsh 없으면 bash). 빈 문자열 → `400 {"ok":false,"error":"empty cmd"}` |
| `timeout` | 180 | 5 ~ 900초. 초과 시 프로세스 그룹 `SIGKILL` → `504` |
| `owner` | `"unknown"` | 잠금 점유자 표시 |
| `nolock` | `false` | `true` 면 직렬 잠금 없이 실행(Windows와 동일) |
| `waitSec` | `timeout` 값 | 잠금 대기 시간(0 ~ 900). 못 잡으면 `503` |

응답:

```json
{"ok":true,"exitCode":0,"stdout":"...","stderr":"","elapsedSec":0.1}
```

- 타임아웃: `504 {"ok":false,"timeout":true,"timeoutSec":180,"exitCode":-1,"stdout":"...","stderr":"...\n[killed by bridge: exec exceeded 180s]"}`
- 잠금 대기 초과: `503 {"ok":false,"busy":true,"heldBy":"...","since":"...","error":"bridge busy (another task is running)"}`
- JSON 오류: `400 {"ok":false,"error":"invalid json"}`

### 4.4 파일 읽기/쓰기 (`/file`) — macOS 추가 라우트

> **근거 고지**: 공개 저장소의 Windows 키트(`pc-bridge.ps1` v2.1 템플릿)에는 파일 전용 라우트가 없고
> 파일 작업은 `/exec`로 했습니다. macOS에서는 편의를 위해 `/file` 라우트를 **추가**했습니다.
> 사무실 PC의 비공개 `v2.3.1-sec` 에 다른 이름의 파일 라우트가 있다면 이 표의 이름만 맞춰 바꾸면 됩니다.

**읽기** — `GET /file?path=<상대경로>`

```bash
curl -s -H "Authorization: Bearer <token>" "http://127.0.0.1:8787/file?path=notes/hello.txt"
```

```json
{"ok":true,"path":"notes/hello.txt","size":12,"encoding":"utf-8","content":"안녕하세요\n"}
```

**쓰기** — `POST /file`

```json
{"path":"notes/hello.txt","content":"안녕하세요\n","encoding":"utf-8","append":false}
```

| 필드 | 설명 |
|---|---|
| `path` | **상대경로만**. 루트(`~/.pickle-bridge/files`) 밖으로 나가는 경로는 전부 거부 |
| `content` | 문자열. `encoding:"base64"` 이면 base64 디코딩 후 저장(바이너리용) |
| `append` | `true` 면 이어쓰기, 기본은 임시 파일 + `os.replace` 원자적 덮어쓰기 |

**경로 안전 검사** (모두 `400 {"ok":false,"error":"invalid_path"}`):

- 절대경로(`/...`) · `~` 시작 · `..` 포함 · NUL 문자 → 거부
- `realpath` 로 정규화한 결과가 루트 밖이면 거부 → **심볼릭 링크로 루트 밖을 가리켜도 차단**
- 읽기 상한 기본 2 MiB(`413 too_large`), 쓰기 상한 기본 8 MiB, 요청 본문 상한 16 MiB
- 상한은 환경변수 `PICKLE_BRIDGE_MAX_READ_BYTES` · `PICKLE_BRIDGE_MAX_WRITE_BYTES` · `PICKLE_BRIDGE_MAX_BODY_BYTES` 로 조절
- 파일 루트 변경: `PICKLE_BRIDGE_FILES_ROOT`

### 4.5 렌더 라우트 (스텁) — `/render-shorts` · `/render-status` · `/render-result` · `/render-bgm`

Windows `v2.3.1-sec` 의 렌더 파이프라인(`render_shorts.py` · edge-tts · faster-whisper · ffmpeg 덕킹)은
아직 macOS로 이식·검증하지 않았습니다. 그래서 이 네 경로는 **가짜 결과를 만들지 않고** HTTP `501` +
감지 결과만 돌려주는 스텁입니다.

```json
{
  "ok": false,
  "error": "render_not_implemented",
  "route": "/render-shorts",
  "platform": "macos",
  "version": "2.3.1-sec-mac",
  "message": "macOS 브릿지는 렌더 라우트 스텁만 제공합니다. 실제 영상 렌더는 아직 지원되지 않습니다.",
  "detected": {"ffmpeg": "/opt/homebrew/bin/ffmpeg", "ffmpegVersion": "ffmpeg version 7.x", "ffprobe": "...", "chrome": "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "node": "...", "python3": "..."},
  "missing": [],
  "hint": "..."
}
```

- 인증: `Authorization: Bearer <마스터 토큰>` 또는 `/render-*` 경로에서 `X-Render-Key: <렌더 키>` /
  `Authorization: Bearer <렌더 키>` (shorts-bench 클라이언트가 Bearer로 렌더 키를 보내는 방식 허용).
- 렌더 키 파일: `~/.pickle-bridge/render-key.txt` (선택 · 없으면 렌더 키 인증은 꺼짐).
- `detected` 로 ffmpeg·Chrome·node 설치 여부를 확인할 수 있습니다.

---

## 5. 보안 (Windows v1.0.6 / v2.1 보안 강화와 동일한 정책)

| 항목 | 동작 |
|---|---|
| 토큰 인증 | `Authorization: Bearer <token>` · **SHA-256 고정 길이 후 `hmac.compare_digest` 상수 시간 비교** · 실패 시 `401 {"ok":false,"error":"unauthorized"}` |
| IP별 인증 실패 잠금 | 같은 IP에서 5분 이내 **연속 5회** 실패 → **10분** 잠금 · `429 {"ok":false,"error":"too_many_attempts"}` + `Retry-After` (잠금 중엔 올바른 토큰도 429) |
| 성공 시 초기화 | 인증 성공하면 그 IP의 실패 횟수·비인증 버킷 초기화 |
| 요청 속도 제한 | IP별 **분당 60회**(일반) · 인증 없이 들어온 요청 **분당 30회** → `429 rate_limited` + `Retry-After` |
| 클라이언트 IP | 루프백(`127.0.0.1`/`::1`) 또는 Tailscale 대역(`100.64.0.0/10`, `fd7a:115c:a1e0::/48`)에서 온 요청만 `X-Forwarded-For` 첫 IP를 신뢰(Tailscale Funnel이 실제 클라이언트 IP 전달) |
| 비밀값 마스킹 로그 | `bridge.log`의 명령·오류에서 토큰·렌더 키·라이선스 키·`Bearer …`·`X-Render-Key`·`license_key` 값을 `***` 로 가림 |
| 최소 오류 응답 | 401·429·500 모두 `{"ok":false,"error":"..."}` 만. 내부 경로·스택·예외 원문은 응답에 넣지 않음 |
| 보안 헤더 | 모든 응답(204·오류 포함)에 `nosniff` · `no-store` · `no-referrer` |
| 바인딩 | 기본 `127.0.0.1:8787` (로컬만) — 외부 노출은 Tailscale Funnel이 담당 |

### 선택적 라이선스 게이트 (`license.json`)

`LICENSE-BILLING-DESIGN.md` · Windows v2.1 클라이언트와 같은 계약입니다.

`~/.pickle-bridge/license.json` (그 Mac에만 두는 파일 · **저장소에 절대 커밋 금지**):

```json
{
  "license_url": "https://script.google.com/macros/s/<비공개>/exec",
  "license_key": "<발급받은 키>",
  "grace_hours": 48,
  "check_interval_minutes": 60
}
```

- 파일이 없거나 `license_url` 이 비어 있으면 → **소유자 로컬 모드**(게이트 없음, `license_status:"local"`).
- 있으면 `POST {license_url}` 로 `{"action":"verify","license_key":...,"device_id":...,"device_name":...,"bridge_version":...}` (6초 타임아웃) 검증.
- 상태 기계: `active`(유예 이내 허용) / `expired`·`suspended`(즉시 403) / 오프라인 유예 초과(403 `license_unverified`).
- 캐시 `license-cache.json` 에는 `key_id`(키 SHA-256 앞 12자) · `status` · `plan` · `expires_at` · `last_verified_at` 만 저장(`chmod 600`).
- 기기 ID `device-id.txt` — 최초 1회 CSPRNG 16바이트 hex(하드웨어 지문 아님).
- 차단 시에도 `GET /ping` 은 200 + `license_status`·`license_ok`·`license_plan`·`license_expires_at` 만 보고. 나머지 경로는 `403 {"ok":false,"error":...}`.
- 잘못된 설정(`https://` 아님 · 키 8자 미만)은 게이트를 끄지 않고 `license_invalid_config` 로 차단.

### 비밀값 취급 규칙 (Windows `docs/SECURITY.md` 와 동일)

**절대 커밋하지 말 것**: `token.txt`, `render-key.txt`, `license.json`, `license-cache.json`,
`device-id.txt`, `bridge.log`, `bridge.stdout.log`, `bridge.stderr.log`, 실제 `*.ts.net` 주소,
고객 라이선스 키, 비공개 백엔드 URL·배포 ID.
`mac/` 소스에는 토큰·키·실제 주소가 **하나도 없습니다**(전부 설치 시 무작위 생성, 문서는 자리표시자만).

---

## 6. macOS에서 카톡 · Chrome CDP (선택 · `[실기 확인 필요]`)

### 6.1 카카오톡 UI 자동화 — AppleScript + 손쉬운 사용(Accessibility)

Windows의 `KakaoTalkUI`(UIAutomation) 같은 라이브러리가 macOS 카톡에는 없습니다.
macOS에서는 **시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용(Accessibility)** 에서
브릿지(또는 `osascript`/터미널)에 권한을 **1회 수동 허용**해야 AppleScript로 카톡 창을 제어할 수 있습니다.

```bash
# 예시(개념): 카톡 실행/활성화 — 실제 UI 제어는 실기 확인 필요
osascript -e 'tell application "KakaoTalk" to activate'
osascript -e 'tell application "System Events" to tell process "KakaoTalk" to get name of windows'
```

- **선택 기능**이며 이 PR에는 자동화 스크립트를 넣지 않았습니다. 브릿지 `/exec`로 위 `osascript`를 실행하는 구조로 확장 가능합니다.
- 메시지 발송·대화방 검색 등 실제 동작은 **`[실기 확인 필요]`** — macOS 카톡 버전·접근성 트리 구조가 Windows와 달라 그대로 이식되지 않습니다.
- 손쉬운 사용 권한은 보안 민감 권한이므로, 필요할 때만 사용자가 직접 켜세요.
- 잠금 화면·다른 사용자 세션에서는 UI 자동화가 제한됩니다.

### 6.2 Chrome CDP (`--remote-debugging-port=9222`)

```bash
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --remote-debugging-port=9222 \
  --user-data-dir="$HOME/.pickle-chrome-cdp" \
  --no-first-run --no-default-browser-check \
  about:blank &

# 확인
curl -s http://127.0.0.1:9222/json/version
```

- Chrome 136+ 는 기본 프로필에서 원격 디버깅이 막히므로 **별도 `--user-data-dir`** 를 반드시 지정합니다(로그인 세션 필요 시 그 프로필에서 1회 로그인).
- CDP는 로컬 `127.0.0.1:9222` 에만 엽니다. 외부에 열지 마세요.
- macOS에서는 첫 실행 시 "다른 앱의 제어를 허용할까요?" 같은 시스템 안내가 뜰 수 있습니다. (`[실기 확인 필요]`)

---

## 7. 실기 Mac 테스트 시 확인할 체크리스트

1. `bash mac/install.sh` 후 `launchctl print gui/$(id -u)/com.pickle.bridge` 가 `running` 인지, 재부팅 뒤에도 자동 기동되는지
2. `curl -H "Authorization: Bearer $(cat ~/.pickle-bridge/token.txt)" http://127.0.0.1:8787/ping` → `200`·`"version":"2.3.1-sec-mac"`, 토큰 없이 호출하면 `401`
3. `tailscale funnel --bg 8787` 후 외부 https 주소로 `/ping` 200 · `/exec`에 `{"cmd":"sw_vers"}` 실행 결과 확인 · `--caffeinate` 재설치 시 절전 안 되는지

---

## 8. 검증 · 알려진 한계 (정직한 메모)

- **검증 환경**: Linux 샌드박스에서 `python3 -m py_compile` · `bash -n` · 비밀값 스캔 · 실제 기동 후 모의 HTTP 테스트(401/200/429 · `/exec` · `/file` 경로 탈출 차단 · 렌더 스텁 · 라이선스 잘못된 설정 403). macOS 실기에서는 **아직 실행하지 않았습니다.** `[실기 확인 필요]`
- `launchd` · `caffeinate` · `scutil` · `tailscale funnel` 은 macOS 전용이라 Linux 테스트에서는 실행 경로만 대조했습니다. `[실기 확인 필요]`
- `/render-*` 는 스텁입니다 — 실제 영상 렌더는 macOS에서 지원하지 않습니다(ffmpeg·Chrome 감지 안내만).
- 라이선스 게이트는 클라이언트 측 훅입니다. 로컬 파일 변조까지 막는 강한 DRM이 아닙니다(Windows와 동일한 한계).
- `X-Forwarded-For` 는 루프백/Tailscale 대역에서만 신뢰합니다. Tailscale Funnel 앞단 동작은 Tailscale 정책을 따릅니다.
- macOS는 Windows `KakaoTalkUI` 같은 사전 설치 자동화 모듈이 없어 카톡 자동화는 별도 작업(손쉬운 사용 권한 + AppleScript)이 필요합니다.
