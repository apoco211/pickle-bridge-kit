# Pickle PC Bridge Kit — 내 PC 원격 AI 브릿지 3분 한 줄 설치

**빌더스튜디오랩** · Windows 10 / 11

PowerShell에서 **한 줄**을 실행하면 깔끔한 **GUI 설치 마법사**가 뜹니다.
마법사가 열리면 먼저 **설치 비밀번호(코드)** 입력 화면이 나오고, 안내받은 설치 비밀번호를 입력해 **[확인하고 설치 시작]** 을 누르면(Enter 키도 됩니다) 5단계 설치가 자동으로 시작됩니다.
브릿지 서버(v2.1, CORS 지원) · 2분 자동복구 워치독 · Windows 작업 스케줄러 · Tailscale Funnel을 자동으로 세팅하고, 마지막에 AI에게 전달할 **접속 주소 + Bearer 토큰**을 한 번에 복사해 주는 키트입니다.
같이 설치되는 **PC 자가진단·복구 도구**(`브릿지-점검-복구.bat`, 바탕화면 바로가기)와 **폰용 연결 확인 웹앱**(`monitor.html`)으로, 문제가 생겼을 때 PC와 폰에서 바로 상태를 확인하고 복구할 수 있습니다.

![설치 비밀번호 입력 화면](gui-passcode.png)

![설치 마법사 진행 화면](gui-progress.png)

![PC 자가진단·복구 도구](gui-diagnose.png)

![폰용 연결 확인 웹앱](web-monitor.png)

## 한 줄 설치

```powershell
irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1 | iex
```

- **Windows PowerShell 5.1** (Windows 기본) / **PowerShell 7** 모두 동작합니다.
- 실행하면 마법사 창이 먼저 **설치 비밀번호 입력 화면**을 보여 줍니다. 안내받은 설치 비밀번호를 입력하고 **[확인하고 설치 시작]** (또는 Enter)을 누르면 설치가 시작됩니다.
- 관리자 권한은 없어도 대부분 그대로 설치됩니다. (권한이 없으면 절전 설정 자동 변경만 건너뛰고 안내를 보여 줍니다)
- 스크립트를 여러 번 다시 실행해도 안전합니다. 기존 설치는 `C:\pickle-bridge\backup-<시각>` 으로 자동 백업되고, **새 32자리 랜덤 토큰**으로 교체됩니다.

### 더블클릭 간편 설치 (Windows)

1. [`Pickle-Bridge-Install.bat`](../Pickle-Bridge-Install.bat) 파일을 내려받아 **더블클릭**하면 위 설치 마법사가 그대로 실행됩니다.
2. **Windows의 PC 보호**(SmartScreen) 경고가 뜨면 **[추가 정보] → [실행]** 을 누릅니다.

## GUI 설치 마법사 화면

- **설치 시작 전 비밀번호 입력 화면**: 마법사 창이 열리면 설치가 바로 시작되지 않고, 같은 `BuilderStudioLab · 내 PC 원격 AI 브릿지 설치` 헤더 아래에
  `설치 비밀번호(코드)를 입력해 주세요.` 안내 문구 · 마스킹 입력창 · **[확인하고 설치 시작]** 파란 버튼 · **[닫기]** 버튼이 먼저 표시됩니다.
  비밀번호가 틀리면 빨간 안내 문구(`설치 비밀번호가 올바르지 않습니다. 다시 확인해 주세요.`)가 나오고 다시 입력을 기다립니다. 검증에 성공하면 즉시 5단계 설치 화면으로 전환되어 자동 설치가 시작됩니다.
- **상단 헤더**: `BuilderStudioLab · 내 PC 원격 AI 브릿지 설치` / `3분 만에 내 PC를 AI와 안전하게 연결합니다`
- **진행률 바**: `0% → 100%`
- **5단계 체크리스트** (`대기 → 진행 중 → 완료` 표시)
  1. 설치 폴더·보안 토큰 생성 (`C:\pickle-bridge`)
  2. 브릿지 v2.1 엔진 & 2분 자동복구 워치독 배치
  3. Windows 자동 시작 스케줄러 등록 & 실행
  4. Tailscale 로그인 & 원격 터널(Funnel) 연결 — **🌐 로그인 창 열기 / 🔄 재확인** 버튼 지원
  5. 연결 테스트(`/ping`) 및 완료!
- **하단 상태 로그**: 실시간 진행 로그 (접기/펼치기 가능)
- **완료 화면**: 공개 URL · Bearer 토큰 · `/ping` 성공 배지 + 큰 **[📋 AI에게 보낼 연결 정보 한 번에 복사]** 버튼 (클릭 → 클립보드 복사 + "복사 완료!" 피드백)

## 설치 완료 화면

![설치 완료 화면](gui-complete.png)

공개 URL · Bearer 토큰 · `/ping` 성공 배지가 한 화면에 나오고, 초록색 **[📋 AI에게 보낼 연결 정보 한 번에 복사]** 버튼을 누르면 클립보드에 복사됩니다.

## PC 자가진단·복구 도구 (`브릿지-점검-복구.bat`)

설치가 끝나면 바탕화면에 **내 PC 브릿지 점검·복구** 바로가기가 생기고, `C:\pickle-bridge\브릿지-점검-복구.bat` 를 더블클릭해도 같은 창이 열립니다.

- 창이 열리면 4가지를 자동으로 점검해, 각 항목을 초록 **정상** / 빨강 **오류·주의** 배지와 설명으로 보여 줍니다.
  1. **브릿지 엔진 프로세스** — `pc-bridge.ps1` 이 실행 중인지 (PID 포함)
  2. **작업 스케줄러** — `PicklePCBridge` · `PicklePCWatchdog` 등록·상태
  3. **Tailscale 로그인 · Funnel** — 로그인 여부와 Funnel 이 `127.0.0.1:8787` 로 연결됐는지
  4. **로컬 · 공개 `/ping` · `/lock` 응답** — 응답 코드·속도(ms), `/lock` 대기 중/작업 중(`owner`, 경과 시간)
- 하단 버튼
  - **[🔄 다시 점검]** — 4가지를 즉시 다시 확인
  - **[🔧 원클릭 복구 실행]** — 작업 스케줄러 다시 사용 + `restart-bridge.ps1` 로 브릿지 재시작 + Tailscale Funnel 재연결 + 자동 재점검
  - **[📋 연결 정보 다시 복사]** — `AI-연결정보.txt` 내용을 클립보드에 복사 (파일이 없으면 `token.txt`·`public-url.txt` 로 구성)
  - **[닫기]**
- 콘솔(헤드리스) 점검도 됩니다. 정상 4/4 면 종료 코드 `0`, 하나라도 오류면 `1`.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\diagnose-bridge.ps1 -Headless
```

## 폰용 연결 확인 웹앱 (`monitor.html`)

저장소 루트의 **`monitor.html`** 은 폰 세로 화면에 맞춘 PWA(홈 화면에 추가 가능)입니다. 내 PC 브릿지가 지금 살아 있는지, 다른 AI가 작업 중인지 폰에서 바로 확인할 수 있습니다.

- **여는 법**: GitHub Pages 를 켜면 `https://apoco211.github.io/pickle-bridge-kit/monitor.html` 에서 열 수 있습니다 (저장소 **Settings → Pages → Build and deployment → Deploy from a branch → `main` / `(root)` → Save**). 켜지 않아도 `monitor.html` 파일을 직접 열면 동작합니다.
- **PC 등록/전환**: `＋ PC 추가` 에서 **PC 별명 · 공개 주소(URL) · Bearer 토큰**(`AI-연결정보.txt`)을 입력하면 여러 PC 를 칩(chip)으로 저장·전환할 수 있습니다.
  - 입력한 주소·토큰은 **이 기기의 브라우저 `localStorage` 에만 저장**되며 어디로도 전송되지 않습니다. 요청은 입력한 내 PC 주소로만 직접 나갑니다. (외부 전송 0건)
- **[지금 연결 확인] 버튼 / 자동 새로고침 토글(5초)**
  - `/ping` 호출 → **온라인 / 오프라인** 배지, **응답 속도(ms)**, **PC 이름**, **버전**, **마지막 확인 시각**
  - `/lock` 호출 → **대기 중 / 작업 중**(`owner`, 경과 시간, 실행 명령 미리보기)
- 동작 조건: 브릿지가 이 키트(v2.1 + CORS)로 설치되어 있어야 합니다. 브라우저에서 직접 호출하려면 CORS 헤더(`Access-Control-Allow-Origin: *`, `OPTIONS` preflight `204`)가 필요하며, 최신 `setup.ps1` 로 설치하면 자동으로 켜집니다.
- 토큰 보안: 토큰은 그 PC 의 열쇠입니다. 공용 기기 대신 본인 폰에서만 쓰고, 브라우저 데이터 삭제로 언제든 지울 수 있습니다.

## 설치 비밀번호 게이트

- 설치를 시작하기 전에 안내받은 **설치 비밀번호**를 입력해야 합니다. (비밀번호는 문서·저장소 어디에도 적지 않습니다)
- 마법사는 실행할 때마다 GitHub 의 [`passcode.sha256`](https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/passcode.sha256) 파일을 캐시 없이(`?t=<타임스탬프>`) 실시간으로 내려받아, 입력한 비밀번호의 SHA-256 해시와 비교합니다.
  - 비밀번호를 바꾸려면 저장소의 `passcode.sha256` 값만 새 비밀번호의 SHA-256 해시(UTF-8, 소문자 hex)로 바꿔 커밋하면 됩니다. `setup.ps1` 은 수정하지 않아도 즉시 새 비밀번호가 적용됩니다.
- 비밀번호가 틀리면 `설치 비밀번호가 올바르지 않습니다. 다시 확인해 주세요.` 라는 빨간 안내가 나오고 다시 입력을 기다립니다. 확인 서버에 연결할 수 없을 때도 설치가 시작되지 않습니다.
- 콘솔(헤드리스) 실행에서는 `-Passcode` 로 넘기거나 콘솔에서 입력받아 검증하고, 비밀번호가 없거나 틀리면 **종료 코드 1** 로 중단합니다.

## 미리 준비할 것

- **Windows 10 / 11 PC** (인터넷 연결)
- **Tailscale 계정** — 무료. Google/Microsoft/이메일 계정으로 30초면 가입됩니다. (https://tailscale.com)
  - Tailscale이 설치되어 있지 않으면 설치 마법사가 winget으로 설치를 시도합니다.
- **PC를 꺼 두지 않기** — 절전·최대절전은 "안 함"으로 (설치 마법사가 `powercfg` 로 자동 설정을 시도하고, 권한이 없으면 수동 설정 방법을 안내합니다)

## 함께 자동으로 설치되는 것

| 구성 | 역할 |
|---|---|
| `C:\pickle-bridge\pc-bridge.ps1` **v2.1 (+CORS)** | 브릿지 서버(`127.0.0.1:8787`). 요청마다 독립 스레드, `/exec` 타임아웃(기본 180초·최대 900초), **기본 직렬 잠금**(`SemaphoreSlim(1,1)`) + `/lock` 조회, `owner`/`nolock`/`waitSec` 지원. 모든 응답에 `Access-Control-Allow-Origin: *` + `OPTIONS` preflight `204` (폰 웹앱 `monitor.html` 이 브라우저에서 직접 `/ping`·`/lock` 호출) |
| `C:\pickle-bridge\watch-bridge.ps1` | **2분마다** 자동 점검. `/ping` 3회 연속 실패 시 브릿지 재시작, Tailscale 서비스·Funnel 설정·공개 주소까지 자동 복구 |
| `C:\pickle-bridge\restart-bridge.ps1` | 원격에서 브릿지를 안전하게 재시작(새 버전 배포 + 실패 시 자동 롤백) |
| `C:\pickle-bridge\diagnose-bridge.ps1` | **PC 자가진단·원클릭 복구 GUI**. 4가지 점검(프로세스·작업 스케줄러·Tailscale/Funnel·로컬/공개 `/ping`·`/lock`)과 원클릭 복구·연결 정보 복사 |
| `C:\pickle-bridge\브릿지-점검-복구.bat` · 바탕화면 `내 PC 브릿지 점검·복구.lnk` | 자가진단 도구를 더블클릭으로 실행 (바탕화면 바로가기는 만들 수 있으면 자동 생성) |
| 작업 스케줄러 `PicklePCBridge` | Windows **로그온 시 자동 시작**, 실패 시 1분 간격 재시작, 실행 시간 제한 없음 |
| 작업 스케줄러 `PicklePCWatchdog` | **2분 간격** 실행, 브릿지가 죽으면 자동으로 살림 |
| Tailscale Funnel | `https://<PC이름>.<tailnet>.ts.net` → `127.0.0.1:8787` (공유기 포트포워딩 불필요) |
| `C:\pickle-bridge\rotate-keys.ps1` | **키 교체 도구**(v1.0.6). `-Target token\|render\|all` 로 CSPRNG 새 키 발급·원자적 교체·현재 사용자 전용 ACL 시도. 원문은 출력하지 않고 마스킹 미리보기만 표시. 토큰 교체 시 `AI-연결정보.txt`도 자동 동기화 |
| `C:\pickle-bridge\token.txt` | 실행할 때마다 새로 만드는 32자리 랜덤 hex 토큰 |
| `C:\pickle-bridge\AI-연결정보.txt` | AI에게 전달할 접속 정보(주소·토큰·사용법·`/ping` 결과) |

## Tailscale 로그인 & Funnel

- 4단계에서 **브라우저로 Tailscale 로그인 창**이 자동으로 열립니다 → 계정으로 로그인 → **Connect**.
- 로그인 상태는 자동으로 감지됩니다. 필요하면 화면 아래 **🌐 Tailscale 로그인 창 열기 / 🔄 재확인** 버튼을 누르세요.
- 로그인이 끝나면 마법사가 자동으로 `tailscale funnel --bg 8787` 을 실행합니다.
- **처음 한 번**은 Funnel이 꺼져 있어 자동 설정이 안 될 수 있습니다. 그때는:
  1. https://login.tailscale.com/admin 로그인 (화면의 **🌐 Tailscale 관리 콘솔 열기** 버튼)
  2. 이 PC(머신) 항목의 **"..." → Edit...** 에서 **Funnel** 켜기
  3. Admin 콘솔 → **DNS → HTTPS Certificates** 가 꺼져 있으면 먼저 켜기
  4. 화면의 **🔄 재확인** 버튼 클릭
- `tailscale funnel status` 에 아래처럼 보이면 성공입니다.

```
https://<PC이름>.<tailnet>.ts.net (Funnel on)
|-- / proxy http://127.0.0.1:8787
```

## 설치 후 사용법 (AI에게 전달하는 내용)

완료 화면의 **[📋 AI에게 보낼 연결 정보 한 번에 복사]** 버튼을 누르고 AI 채팅창에 붙여넣으면 끝입니다.
같은 내용이 `C:\pickle-bridge\AI-연결정보.txt` 에도 저장됩니다.

| 메서드 | 경로 | 설명 |
|---|---|---|
| `GET` | `/ping` | 헬스 체크. `{"ok":true,"version":"2.1","host":"...","user":"...","os":"...","time":"...","busy":false,"owner":""}` |
| `GET` | `/lock` | 현재 잠금 점유자·시작 시각·명령 미리보기 |
| `POST` | `/exec` | PowerShell 실행. 본문 예: `{"cmd":"Get-Date","owner":"my-ai","timeout":180}` |

- 모든 요청에 `Authorization: Bearer <토큰>` 헤더가 필요합니다. (틀리면 HTTP 401 / 5회 연속 실패 시 10분 잠금 HTTP 429 `{"ok":false,"error":"too_many_attempts"}` + `Retry-After`)
- IP별 요청 속도 제한(분당 60회, 초과 시 HTTP 429 `{"ok":false,"error":"rate_limited"}` + `Retry-After`)이 있습니다. 응답에는 보안 헤더 `X-Content-Type-Options: nosniff` · `Cache-Control: no-store` · `Referrer-Policy: no-referrer` 가 붙습니다.
- `license.json` 이 설정된 PC에서는 `/ping` 응답에 `license_status`(local/active/unverified/expired/suspended)·`license_ok`·`license_plan`·`license_expires_at` 이 추가되며, 만료·중지 시 `/ping` 외 경로는 HTTP 403 최소 JSON을 돌려줍니다.
- **CORS**: 모든 응답에 `Access-Control-Allow-Origin: *`, `Access-Control-Allow-Headers: Authorization, Content-Type, X-Render-Key`, `Access-Control-Allow-Methods: GET, POST, OPTIONS`, `Access-Control-Max-Age: 600`, `Access-Control-Expose-Headers: Retry-After` 헤더가 붙습니다. `OPTIONS` preflight 요청은 인증 없이 `204 No Content` 로 즉시 응답하므로 `monitor.html` 같은 브라우저 페이지가 `/ping`·`/lock` 을 직접 호출할 수 있습니다.
- `/exec` 선택 필드
  - `owner` — 요청자 이름(권장). 로그와 `/lock` 에 표시됩니다. 여러 AI가 함께 쓸 때 서로 다르게 지정
  - `timeout` — 실행 제한 초. 기본 **180초**, 최대 **900초** (초과 시 HTTP 504)
  - `waitSec` — 잠금 대기 시간(기본값 = timeout). 대기 초과 시 **HTTP 503 busy**
  - `nolock` — `true` 면 잠금 없이 즉시 실행. **단순 조회 전용. Edge·카카오톡·파일 쓰기 작업에는 절대 금지.**

```powershell
$base  = 'https://<내PC이름>.<tailnet>.ts.net'
$token = '<32자리 토큰>'
$h = @{ Authorization = "Bearer $token" }

Invoke-RestMethod "$base/ping" -Headers $h

$body = @{ cmd = 'Get-Date'; owner = 'my-ai'; timeout = 180 } | ConvertTo-Json
Invoke-RestMethod "$base/exec" -Method Post -Headers $h -ContentType 'application/json; charset=utf-8' -Body $body
```

## 보안 · 주의사항

- **접속 주소 + 토큰 = 그 PC 계정 권한의 PowerShell 열쇠입니다.** 믿는 AI·사람에게만 전달하세요. 공개 게시글·스크린샷·단체 채팅방·깃허브에 올리지 마세요.
- 주소만 알아서는 아무것도 못 합니다(토큰 없는 요청은 401). **토큰이 샜다면** `C:\pickle-bridge\rotate-keys.ps1 -Target token` 으로 즉시 교체하고 브릿지를 재시작하세요(또는 스크립트를 다시 실행 — 매번 새 토큰으로 교체됩니다).
- **v1.0.6 보안 강화(기본 켬)**: 상수시간 비밀값 비교 · IP별 인증 실패 잠금(5분 내 5회 → 10분, HTTP 429 + `Retry-After`) · 완만한 요청 속도 제한(분당 60회, 초과 시 429 + `Retry-After`) · 비밀값 마스킹 로그 · 최소 오류 응답 · 보안 응답 헤더(`X-Content-Type-Options: nosniff`, `Cache-Control: no-store`, `Referrer-Policy: no-referrer`).
- 브릿지는 `127.0.0.1:8787` (PC 내부)에만 듣고, 외부에는 Tailscale Funnel HTTPS 주소 하나만 열립니다. 공유기 포트포워딩·공인 IP 노출은 하지 마세요.
- 이 저장소의 `setup.ps1` 은 특정 PC의 토큰·주소를 담지 않은 범용 템플릿입니다.
- 설치 비밀번호는 평문으로 저장하지 않고 SHA-256 해시(`passcode.sha256`)만 저장소에 둡니다. 설치 마법사는 실행할 때마다 그 해시를 캐시 없이 실시간으로 내려받아 대조합니다(비교는 상수시간). 비밀번호를 바꾸려면 `passcode.sha256` 값만 바꿔 커밋하면 됩니다. — 해시가 공개되어 있으므로 **민감한 배포에는 추측하기 어려운 긴 비밀번호**를 쓰세요.
- 도구는 `C:\pickle-bridge\rotate-keys.ps1 -Target token|render|all` — 새 키는 마스킹된 미리보기만 출력하고 원문은 파일에만 있습니다. 교체 후 `restart-bridge.ps1`(또는 `PicklePCBridge` 작업 재시작) 필요.

### 사용기간 · 과금(라이선스) — 선택 기능

- **기본은 로컬(소유자) 모드**: `C:\pickle-bridge\license.json` 이 없으면 지금처럼 게이트 없이 동작합니다.
- 수강생·유료 고객에게는 각 PC에 `license.json` (`license_url` · `license_key`, 선택 `grace_hours`/`check_interval_minutes`)을 두면, 브릿지(v1.0.6)가 비공개 백엔드에 주기적으로 검증을 요청합니다.
  - 만료·중지 시 `/lock`·`/exec` 등은 **HTTP 403** (`{"ok":false,"error":"license_expired"}` / `license_suspended`), `/ping` 은 HTTP 200으로 살아 있으면서 `license_status` 만 알려 줍니다.
  - 네트워크 장애로 살아 있는 고객이 잠기지 않도록 마지막 성공 검증을 **유예(기본 48시간)** 동안 신뢰합니다.
- 비공개 백엔드(Google Sheets + Apps Script `/exec` 또는 Cloudflare Worker)·시트 스키마·수명주기는 [LICENSE-BILLING-DESIGN.md](../LICENSE-BILLING-DESIGN.md), 배포 전 점검표는 [SECURITY.md](SECURITY.md) 참고.

### 재부팅 후에는 Windows 로그인(PIN)을 한 번 해야 살아납니다

- 브릿지(`PicklePCBridge`)는 **사용자 로그온 시** 자동 시작됩니다. 재부팅 후 PIN 입력 전까지는 공개 주소가 **HTTP 502** 가 됩니다.
- Windows Update 등으로 재부팅되면 PC 앞에서 PIN 을 한 번 눌러 주세요.

### 문제 해결 (FAQ)

| 증상 | 확인 / 해결 |
|---|---|
| 공개 주소가 **502** | 재부팅 후 로그인 전이거나 브릿지가 꺼진 상태 → `Start-ScheduledTask PicklePCBridge` 실행, 또는 스크립트 다시 실행 |
| `/ping` 이 **401** | 토큰 불일치(재실행 시 토큰이 바뀝니다) → **가장 최근** `AI-연결정보.txt` 의 토큰 사용 |
| `/exec` 이 **503 busy** | 다른 AI 작업이 실행 중 → `/lock` 으로 확인 후 잠시 뒤 재시도 |
| Funnel 자동 설정 실패 | 관리 콘솔에서 Funnel·HTTPS Certificates 켜기 → 화면의 **🔄 재확인** (또는 `tailscale funnel --bg 8787`) |
| 브릿지 재시작 | `Start-ScheduledTask PicklePCBridge` (또는 `powershell -File C:\pickle-bridge\restart-bridge.ps1`) |
| 브릿지가 안 될 때(한 번에 점검·복구) | 바탕화면 **내 PC 브릿지 점검·복구** 또는 `C:\pickle-bridge\브릿지-점검-복구.bat` → **[🔧 원클릭 복구 실행]** (콘솔: `powershell -File C:\pickle-bridge\diagnose-bridge.ps1 -Headless`) |
| 폰 웹앱이 계속 **오프라인** | ① PC 가 켜져 있고 Windows 로그인(PIN)이 된 상태인지 ② `브릿지-점검-복구.bat` 로 4가지 점검이 정상인지 ③ 브릿지가 최신 키트(CORS 지원)인지 확인 — 구버전이면 `setup.ps1` 다시 실행 |
| 로그 보기 | `Get-Content C:\pickle-bridge\bridge.log -Tail 30` · `Get-Content C:\pickle-bridge\watchdog.log -Tail 30` |
| 작업 상태 보기 | `Get-ScheduledTask PicklePCBridge,PicklePCWatchdog` · `tailscale funnel status` |
| 토큰 재발급 | `C:\pickle-bridge\rotate-keys.ps1 -Target token` (원문 미출력 · `AI-연결정보.txt` 자동 동기화 · 재시작 필요) 또는 스크립트를 다시 실행 |

### 제거 방법

```powershell
Stop-ScheduledTask -TaskName PicklePCBridge -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName PicklePCWatchdog -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName PicklePCBridge -Confirm:$false
Unregister-ScheduledTask -TaskName PicklePCWatchdog -Confirm:$false
tailscale funnel reset
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*pc-bridge.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Remove-Item C:\pickle-bridge -Recurse -Force
```

## 헤드리스(콘솔) 실행 · 수동 다운로드

```powershell
# GUI 없이 콘솔에서 실행 (자동화·테스트용) — -Passcode 를 넘기거나 콘솔에서 비밀번호를 입력받습니다
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1))) -Headless -Passcode '비밀번호'"

# -Passcode 없이 실행하면 콘솔에서 설치 비밀번호를 입력받습니다 (틀리면 종료 코드 1)
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1))) -Headless"

# setup.ps1 을 직접 내려받은 경우 (Windows PowerShell 5.1 은 BOM 없는 UTF-8 파일을 ANSI 로 읽으므로 UTF-8 로 읽어 실행)
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText('.\setup.ps1', [Text.Encoding]::UTF8)))"

# 위 명령에 -Headless 를 붙이면 GUI 없이 콘솔(헤드리스)로 실행됩니다.
```

- 저장소: https://github.com/apoco211/pickle-bridge-kit
- 스크립트 원본: https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1
