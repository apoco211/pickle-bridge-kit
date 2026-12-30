# 보안 · 배포 점검표 (Pickle PC Bridge Kit v1.0.6)

이 문서는 키트를 **수강생 · 고객에게 배포하기 전에** 확인해야 할 보안 기준과, v1.0.6에서
추가된 보호 기능의 범위를 정리합니다. (`work/refs/app-security-standard.md`의 제1~3원칙을 따른다)

---

## 1. 공개 저장소 점검 결과 (2026-12-30, v1.0.6 작업 시점)

`apoco211/pickle-bridge-kit` (PUBLIC) 전체 파일을 검사한 결과:

| 항목 | 결과 |
|---|---|
| 개인 이메일 · 전화번호 | **0건** |
| 실제 Tailscale 호스트명(`*.ts.net`) · 공개 주소 | **0건** (모두 `https://<PC이름>.<tailnet>.ts.net` 자리표시자) |
| 하드코딩 토큰 · 렌더 키 · 라이선스 키 | **0건** (토큰은 설치 때마다 CSPRNG로 새로 생성) |
| 공인 IP · 내부 IP | `127.0.0.1`(루프백)만 존재 |
| 비밀값으로 남는 값 | `passcode.sha256` 1개 — **설치 비밀번호의 SHA-256 해시**(설계상 공개) |

> ⚠️ **설치 비밀번호 게이트의 한계**: `passcode.sha256`은 공개 저장소에 있으므로 누구나 내려받아
> SHA-256 해시를 대조해 볼 수 있습니다. 짧은 숫자 비밀번호(예: 4자리)는 오프라인 무차별 대입으로
> 몇 초 만에 뚫릴 수 있습니다. 게이트는 "실수로 아무나 실행하는 것"을 막는 수준으로만 보고,
> **민감한 고객 배포에는 충분히 긴 비밀번호로 교체**하거나 아래 "Private 전환"을 검토하세요.
> (비밀번호를 바꾸려면 `passcode.sha256` 값만 새 SHA-256 hex로 커밋하면 됩니다.)

---

## 2. v1.0.6에 추가된 보안 기능

### 2.1 브릿지 서버 (`pc-bridge.ps1`, 설치 시 `C:\pickle-bridge\pc-bridge.ps1`)

| 기능 | 동작 |
|---|---|
| **상수시간 비밀값 비교** (`Test-SecureEqual`) | 토큰(`token.txt`), 렌더 키(`render-key.txt`, `/render-*` 경로에서만), 설치 비밀번호 해시를 비교할 때 SHA-256으로 양쪽을 고정 길이로 만든 뒤 단축평가 없이 비교. PowerShell 7(.NET Core+)은 `CryptographicOperations.FixedTimeEquals`, Windows PowerShell 5.1은 비단축 XOR 루프 |
| **IP별 인증 실패 잠금** | 같은 IP에서 5분 이내 **연속 5회** 인증 실패 → 그 IP를 **10분** 잠그고 HTTP **429** + `Retry-After` + `{"ok":false,"error":"too_many_attempts"}`. 성공한 인증은 그 IP의 실패 횟수를 초기화. 잠금 중에는 올바른 토큰도 429 |
| **IP 식별** | `RemoteEndPoint`가 루프백(`127.0.0.1`/`::1`) 또는 Tailscale 대역(`100.64.0.0/10`, `fd7a:115c:a1e0::/48`)이면 `X-Forwarded-For`의 첫 IP를 사용(Tailscale Funnel이 실제 클라이언트 IP를 전달). 그 외에는 `RemoteEndPoint.Address` |
| **완만한 요청 속도 제한** | IP별 **분당 60회** 일반 요청(모니터 5초 폴링 = 분당 24회, 워치독·설치 확인 포함 여유). 초과 시 HTTP 429 + `Retry-After` + `{"ok":false,"error":"rate_limited"}`. `OPTIONS` preflight는 세지 않으며 `Access-Control-Max-Age: 600`으로 preflight 횟수를 줄임 |
| **인증 실패 버킷** | 인증 없이 들어온 요청은 별도로 **분당 30회** 제한(위 잠금과 함께 동작) |
| **비밀값 마스킹 로그** | `bridge.log`에 기록되는 명령·오류 메시지에서 토큰·렌더 키·라이선스 키·`Authorization: Bearer …`·`X-Render-Key`·`license_key` 값을 `***`로 가림. `/lock`에 보이는 명령 미리보기도 마스킹 |
| **최소 오류 응답** | 401 `{"ok":false,"error":"unauthorized"}`, 429(위), 500 `{"ok":false,"error":"internal_error"}`. 내부 파일 경로·스택 트레이스·예외 원문을 외부에 노출하지 않음(상세는 `bridge.log`에만, 마스킹해서 기록) |
| **보안 응답 헤더** | 모든 응답(204·오류 포함)에 `X-Content-Type-Options: nosniff`, `Cache-Control: no-store`, `Referrer-Policy: no-referrer` |
| **CORS** | 기존 그대로 `Access-Control-Allow-Origin: *`, 허용 헤더 `Authorization, Content-Type, X-Render-Key`, `Retry-After` 노출(`Access-Control-Expose-Headers`) |

### 2.2 키 교체 도구 (`rotate-keys.ps1`, 설치 시 `C:\pickle-bridge\rotate-keys.ps1`)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\rotate-keys.ps1 -Target token
powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\rotate-keys.ps1 -Target render
powershell -NoProfile -ExecutionPolicy Bypass -File C:\pickle-bridge\rotate-keys.ps1 -Target all
```

- CSPRNG(`RandomNumberGenerator`)로 새 32자리 hex 키 발급 → 임시 파일에 쓴 뒤 원자적 교체(`File.Replace`)
- 현재 사용자 전용 ACL 적용 시도(`icacls /inheritance:r /grant:r *<SID>:(F)`, 실패해도 계속 진행)
- `token`을 바꾸면 `AI-연결정보.txt` 안의 예전 토큰도 새 토큰으로 동기화
- 화면에는 **마스킹 미리보기(앞 4자 + 길이)와 완료 문구만** 출력 — 원문은 출력·로그 기록 없음
- 교체 후 브릿지 재시작(`restart-bridge.ps1` 또는 `PicklePCBridge` 작업 재시작)해야 적용

### 2.3 설치 마법사 (`setup.ps1`)

- 설치 비밀번호 비교를 `Test-SecureEqual`(상수시간)로 변경
- 1단계 로그에서 토큰 원문을 출력하지 않고 마스킹 미리보기만 표시 (원문은 완료 화면 · `AI-연결정보.txt`에서만 확인)
- 기존 설치 백업 대상에 `rotate-keys.ps1`, `render-key.txt`, `license.json`, `license-cache.json`, `device-id.txt` 추가
- `rotate-keys.ps1`을 설치 시 함께 배치

---

## 3. 비밀값 취급 규칙

**절대 커밋하지 말 것** (이 저장소는 PUBLIC):

- `token.txt`, `render-key.txt`, `license.json`, `license-cache.json`, `device-id.txt`
- `AI-연결정보.txt`, `bridge.log`, `watchdog.log`
- 실제 `*.ts.net` 주소, 이메일, 전화번호, 스크린샷에 찍힌 토큰/주소
- 고객 라이선스 키, 비공개 백엔드 URL·시트 ID·Apps Script 배포 ID(비밀 취급)

**자주 확인할 것**

- PR diff에서 `[0-9a-f]{32}`(토큰)처럼 보이는 문자열, `Bearer ` 뒤 값, `ts.net` 도메인 검색
- 스크린샷(`docs/*.png`)에 토큰·주소가 선명하게 찍혀 있지 않은지
- 토큰이 샌 것 같으면: 그 PC에서 `rotate-keys.ps1 -Target token` → 새 토큰을 AI/모니터에 다시 등록

---

## 4. 수강생 · 고객 배포 전 체크리스트

- [ ] 이 저장소(PUBLIC)에 비밀값이 없다 (§1, §3 재확인)
- [ ] 설치 비밀번호를 충분히 긴 값으로 바꾸고 `passcode.sha256`만 커밋했는가
- [ ] 각 PC는 설치할 때마다 **그 PC 전용 토큰**이 새로 만들어지는가 (토큰 공유 금지)
- [ ] 유료 고객이면 `license.json`(`license_url` + `license_key`)을 그 PC에만 두고, 키는 개별 발급했는가
- [ ] 비공개 백엔드(Apps Script/Worker)에 라이선스 시트·검증 로직이 있고, 저장소에는 **URL·키를 넣지 않았는가** ([LICENSE-BILLING-DESIGN.md](../LICENSE-BILLING-DESIGN.md))
- [ ] 고객이 `bridge.log`·`AI-연결정보.txt`를 남에게 공유하지 않도록 안내했는가
- [ ] Windows 로그인(PIN) 없이 재부팅 후 자동 시작하는 구조(작업 스케줄러)와 잠금 화면 정책을 이해했는가

---

## 5. 저장소를 `Private`로 바꾸는 선택지 (선택 사항 — 별도 결정)

지금은 `PUBLIC`을 유지합니다(기존 `irm .../setup.ps1 | iex`, `Pickle-Bridge-Install.bat`,
GitHub Pages `monitor.html` 링크를 깨지 않기 위해). 배포 정책을 바꿀 때만 검토하세요:

| | PUBLIC 유지 (현재) | PRIVATE 전환 |
|---|---|---|
| `irm` 한 줄 설치 · `.bat` · exe 릴리스 링크 | 그대로 동작 | 익명 다운로드 불가 (토큰 필요) |
| GitHub Pages `monitor.html` | 그대로 동작 | Pages는 Private에 Pro 이상 필요, 또는 로컬 파일로 사용 |
| Builder-a4u에서 PR 확인·병합 | 가능 | GitHub 연동에 그 비공개 저장소를 허용하면 동일하게 가능 |
| 소스 공개 범위 | 누구나 열람 (비밀값은 없음) | 초대된 사람만 |
| 실질적 보호 | 토큰·키가 각 PC에만 있음 + 비공개 백엔드 검증 | 소스까지 숨김 + 배포는 릴리스 exe/안내 링크로 |

전환 시 순서: ① 수강생·고객에게 새 배포 경로(비공개 릴리스 링크·파일 공유) 안내 →
② `Settings → General → Danger Zone → Change visibility` → ③ Pages·Actions·설치 링크 점검 →
④ `Pickle-Bridge-Install.bat` / `GUIDE.md`의 공개 URL 문구 교체.
**`Private` 전환은 저장소 링크가 살아 있는 동안에는 기존 설치가 깨지므로 반드시 사용자 승인 후 진행합니다.**

---

## 6. 알려진 한계 (정직한 메모)

- 이 키트는 **사용자가 자기 PC의 관리자**인 구조입니다. 로컬 `pc-bridge.ps1`·`license.json`·
  `license-cache.json`을 고쳐 쓰는 것 자체는 막을 수 없습니다. 라이선스 게이트는 "정상 사용자의
  기간 경과 차단 + 비공개 백엔드 기록"을 위한 것이며, 강한 DRM이 아닙니다.
- `X-Forwarded-For`는 루프백/Tailscale 프록시에서만 신뢰합니다. Tailscale Funnel 앞단이 헤더를
  덮어쓰는지 여부는 Tailscale 정책에 따르며, 필요하면 Funnel 대신 별도 인증 프록시를 두세요.
- 설치 비밀번호 게이트는 §1의 한계를 가집니다.
- 보안 헤더·속도 제한은 브릿지 프로세스 안에 있고, Tailscale Funnel이 HTTPS를 종단합니다.
