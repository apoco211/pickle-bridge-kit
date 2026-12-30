# Pickle PC Bridge — 사용기간 · 과금(라이선스) 설계 (v1.0.6 준비 문서)

> 목적: 수강생 · 유료 고객이 쓰는 PC 브릿지에 **사용기간 만료 / 상태 중지 / 요금제**를,
> **공개 저장소에 비밀을 두지 않고**(`work/refs/app-security-standard.md` 제1원칙),
> **0원 백엔드**로 붙일 수 있게 한다.
>
> 이 PR(v1.0.6)에는 **클라이언트 쪽 훅(선택형 게이트)** 만 들어간다.
> 비공개 백엔드는 별도 비공개 공간에 만들고, 공개 저장소에는 이 문서만 둔다.

---

## 1. 원칙

1. **과금·만료 판정은 서버(비공개 백엔드)가 한다.** 클라이언트(공개 `pc-bridge.ps1`)는 물어보고 결과만 따른다.
   로컬 파일의 `expires_at`을 진실로 쓰지 않는다.
2. **공개 저장소에는 URL·키·시트 ID·배포 ID를 넣지 않는다.** 서버 주소와 라이선스 키는 각 PC의
   `C:\pickle-bridge\license.json`(설치 후 수동/안내 스크립트로 입력)에만 둔다.
3. **소유자(대표님·사무실 PC)는 무마찰.** `license.json`이 없으면 **로컬(소유자) 모드**로 지금과 똑같이 동작한다.
4. **살아 있는 고객을 네트워크 장애로 잠그지 않는다.** 마지막 성공 검증을 **유예(grace)** 동안 신뢰한다(기본 48시간).
5. **로그·응답에 비밀을 남기지 않는다.** 라이선스 키는 로그에 쓰지 않고, `/ping`은 상태만 보고한다.

---

## 2. 구성

```
[각 PC: 공개 키트]
  C:\pickle-bridge\pc-bridge.ps1        ← v1.0.6: 선택형 라이선스 게이트 (검증 클라이언트)
  C:\pickle-bridge\license.json          ← license_url + license_key (그 PC에만)
  C:\pickle-bridge\license-cache.json    ← 마지막 검증 결과 캐시(유예용, 참고용)
  C:\pickle-bridge\device-id.txt         ← 익명 기기 ID (랜덤 16바이트 hex, 하드웨어 지문 아님)
            │  POST JSON (HTTPS, 6초 타임아웃)
            ▼
[비공개 백엔드 — 0원]
  (A) Google Sheets + Apps Script `/exec`   ← 기본 추천 (무료, 시트 = 관리자 화면)
  (B) Cloudflare Worker + D1/KV             ← 요청 수가 늘면
            │
            ▼
  라이선스 표(시트/DB): 키 · 고객 · 요금제 · 상태 · 만료일 · 허용 기기 수 · 마지막 접속
```

- **(A) Google Sheets + Apps Script**: 시트 1장(라이선스 표) + Apps Script 프로젝트 1개(웹 앱 `/exec`, "URL을 아는 누구나" 실행)로 끝. 비용 0원.
  Apps Script 코드·시트 ID는 **비공개**(스크립트 편집 권한 있는 계정만)에 둔다.
- **(B) Cloudflare Worker + D1/KV**: 무료 한도 내에서 속도·동시성이 더 좋고 CSV/시트 의존이 없다.
  어느 쪽이든 **공개 저장소에는 엔드포인트 주소조차 적지 않는다**(각 PC의 `license.json`에만).
- `/exec` 응답은 JSON만 반환한다. 시트/스크립트 편집 화면·API 키를 절대 내려주지 않는다.

---

## 3. 라이선스 표 스키마 (시트 또는 D1 테이블)

| 컬럼 | 형식 | 설명 |
|---|---|---|
| `license_key` | 문자열(예: 32자리 hex, CSPRNG) | 라이선스 키. **키를 그대로 저장·표시하지 말고 해시로 비교**해도 됨(해시 저장 시 발급 시 1회만 원문 전달) |
| `customer_label` | 문자열 | 누구에게 발급했는지(이름/닉네임/수강생 번호 등) |
| `plan` | `trial` \| `monthly` \| `course_1y` \| `owner` | 요금제 |
| `status` | `active` \| `expired` \| `suspended` | 상태. `expired`는 만료일 경과 시 자동 계산해도 됨 |
| `expires_at` | ISO 8601 UTC (`2027-03-31T14:59:59Z`) | 사용 종료 시각. `trial`·`monthly`·`course_1y`에 사용, `owner`는 비움(무제한) |
| `max_devices` | 정수 (1~N) | 동시에 허용할 기기 수 (`device_id` 기준) |
| `last_seen_at` | ISO 8601 UTC | 서버가 마지막 검증 성공 때 자동 기록 |
| `note` | 문자열 | 메모 (결제 회차, 상담 내용 등) |
| (선택) `devices` | JSON/별도 시트 | `device_id` → 마지막 접속 시각. `max_devices` 초과 시 정책(가장 오래된 기기 밀어내기 또는 거부) 결정 |

- 시트 1장이 곧 관리자 화면이 된다: `status`를 `suspended`로 바꾸거나 `expires_at`만 늘리면 즉시 반영(자동 만료 판정 포함).
- 발급 스크립트(비공개): `plan`·`expires_at`·`max_devices`를 넣고 CSPRNG 키를 만들어 `customer_label`과 함께 저장 → 고객에게 키를 1회 전달.

---

## 4. API 계약 (클라이언트 ↔ 비공개 백엔드)

### 요청 — `POST` `license_url` (`Content-Type: application/json`)

```json
{
  "action": "verify",
  "license_key": "<그 PC의 license.json 값>",
  "device_id": "<device-id.txt 값>",
  "device_name": "DESKTOP-XXXX",
  "bridge_version": "2.1"
}
```

### 응답 (HTTP 200 JSON)

```json
{ "ok": true, "status": "active", "plan": "monthly", "expires_at": "2027-01-31T14:59:59Z" }
```

- `status`는 반드시 이 셋 중 하나: `active` / `expired` / `suspended`
- `plan`, `expires_at`은 표시용(선택). 미래 필드가 늘어도 클라이언트는 모르는 필드를 무시한다.
- 무효·미등록 키, `max_devices` 초과, 정지된 키 → `{"ok": true, "status": "suspended", "reason": "..."}` (또는 `expired`).
  **응답에 키 원문·시트 구조·스택을 넣지 않는다.**
- 서버 오류 시 HTTP 5xx 또는 `{"ok": false, "error": "..."}` → 클라이언트는 **직전 캐시를 유예 기간 동안만** 사용.

### 백엔드 의사코드 (Apps Script 예)

```js
function doPost(e) {
  const j = JSON.parse(e.postData.contents);
  if (j.action !== 'verify') return json({ ok: false, error: 'bad_action' });
  const row = findLicenseRow(hashOrKey(j.license_key));     // 시트 조회
  if (!row) return json({ status: 'suspended', reason: 'unknown_key' });
  if (row.status === 'suspended') return json({ status: 'suspended', plan: row.plan, expires_at: row.expires_at });
  const expired = row.expires_at && Date.now() > Date.parse(row.expires_at);
  if (expired || row.status === 'expired') return json({ status: 'expired', plan: row.plan, expires_at: row.expires_at });
  if (!checkDevices(row, j.device_id)) return json({ status: 'suspended', reason: 'max_devices' });
  touchLastSeen(row, j.device_id, j.device_name);
  return json({ status: 'active', plan: row.plan, expires_at: row.expires_at });
}
```

> Apps Script 웹 앱은 배포 시 실행 권한·액세스 범위(비공개)를 정하고, `/exec` 주소는 공개 글·저장소에 쓰지 않는다.
> 고객이 응답을 위조한 로컬 캐시를 쓰는 것까지 막는 건 선택 사항(§6).

---

## 5. 클라이언트 동작 (v1.0.6 `pc-bridge.ps1`에 구현됨)

### 설정 파일 — `C:\pickle-bridge\license.json` (그 PC에만 존재)

```json
{
  "license_url": "https://script.google.com/macros/s/<비공개>/exec",
  "license_key": "<발급받은 키>",
  "grace_hours": 48,
  "check_interval_minutes": 60
}
```

- `license_url`이 없거나 파일이 없으면 → **로컬(소유자) 모드**: 게이트 없음, 지금과 동일하게 동작.
- `license_url`이 있는데 형식이 잘못됐으면(`https://` 아님 · 키 8자 미만) → `license_invalid_config`로 차단(실수로 게이트가 꺼지지 않게).
- `grace_hours` 1~168(기본 48), `check_interval_minutes` 5~1440(기본 60). 설정을 바꾸면 브릿지 재시작.

### 상태 기계

| 서버 마지막 결과 | 마지막 성공 검증으로부터 | 결과 |
|---|---|---|
| `active` | 유예 이내 | 허용 · `/ping` `license_status:"active"` |
| `active` | 유예 초과(오프라인 지속) | 차단 403 `{"ok":false,"error":"license_unverified"}` · `license_status:"unverified"` |
| `expired` | 즉시 | 차단 403 `{"ok":false,"error":"license_expired"}` · `license_status:"expired"` |
| `suspended` | 즉시 | 차단 403 `{"ok":false,"error":"license_suspended"}` · `license_status:"suspended"` |
| 아직 없음 | 브릿지 시작 후 유예 이내 | 허용(부팅 직후 네트워크 지연 대비) · `license_status:"unverified"` |
| 아직 없음 | 유예 초과 | 차단 403 `license_unverified` |
| 설정 없음 | — | 허용 · `license_status:"local"` |

- **갱신 주기**: 인증된 요청이 들어왔을 때 `check_interval_minutes`마다 1회 백엔드에 물어본다(동시에 여러 요청이 와도 1회만).
  검증 실패(네트워크 등) 시 5분 뒤 재시도. 검증 중에도 다른 요청은 캐시 상태로 즉시 응답한다.
- **차단 범위**: 차단 시에도 `GET /ping`은 **HTTP 200**으로 살아 있고 `license_status`·`license_ok`·`license_plan`·`license_expires_at`만 보고한다(키·URL은 절대 내보내지 않음). `/lock`·`/exec`·`/render-*` 등 나머지 경로는 403 최소 JSON.
- **캐시**: `license-cache.json`에는 `key_id`(라이선스 키의 SHA-256 앞 12자 — 원문 아님), `status`, `plan`, `expires_at`, `last_verified_at`만 저장. `key_id`가 현재 키와 다르면 캐시를 쓰지 않는다.
- **기기 ID**: `device-id.txt` — 최초 1회 CSPRNG 16바이트 hex 생성(하드웨어 지문 아님, 개인정보 최소화).
- **로그**: `license: verified status=active plan=monthly expires=...`, `license: verify failed (...)` 만 기록하고 **키는 기록하지 않는다**.

### `/ping` 예시

```json
{"ok":true,"version":"2.1","host":"PC","user":"pc","os":"...","time":"2026-12-30T18:00:00","busy":false,"owner":"",
 "license_status":"active","license_ok":true,"license_plan":"monthly","license_expires_at":"2027-01-31T14:59:59Z"}
```

---

## 6. 수명주기

```
발급 → 사용(주기 검증, last_seen_at 기록) → 만료일 도래(자동 expired)
      → 갱신: 시트에서 expires_at 만 늘리면 끝 (고객 PC는 다음 검증 때 반영)
      → 정지/회수: status = suspended (즉시 다음 검증부터 403) → 필요 시 이유 기록
      → 재활성: status = active + expires_at 연장
```

- **트라이얼**: `plan:"trial"`, `expires_at = 발급 + N일`.
- **월 구독**: `plan:"monthly"`, 결제 시 `expires_at += 1개월`(시트에서 수정).
- **강의 패키지**: `plan:"course_1y"`, `expires_at = 수강 시작 + 1년`.
- **소유자**: `plan:"owner"`, 만료 없음(또는 `license.json` 자체를 두지 않음).

### 변조 방지(선택 · 2단계)

- 현 단계의 진실은 **서버의 주기 검증**이다. 로컬 `license-cache.json`은 유예용 참고값일 뿐이라
  캐시를 고쳐도 `check_interval_minutes`마다 서버 결과가 덮어쓴다. 다만 유예 시간(최대 7일) 동안의
  오프라인 사용은 허용된다.
- 더 강하게 하려면(별도 작업): 백엔드가 응답을 **HMAC 또는 Ed25519(비대칭) 서명**해 `sig` 필드를 내려보내고,
  클라이언트는 **공개키만** 내장해 서명을 검증. 비대칭키(Ed25519)는 공개키가 공개돼도 안전하므로 공개 키트에 공개키를 둬도 된다.
  (HMAC의 공유 비밀은 공개 저장소에 둘 수 없으므로 비대칭 서명을 권장. PowerShell 5.1에는 Ed25519 기본 라이브러리가 없어 별도 구현/배포 결정 필요.)

---

## 7. 배포 방향 — PUBLIC 유지 vs PRIVATE + 게이트 설치기 (별도 결정)

- 이 PR에서는 **저장소를 PUBLIC 그대로** 둔다. `irm .../setup.ps1 | iex`, `.bat` 런처, exe 릴리스 링크,
  GitHub Pages `monitor.html`이 그대로 살아 있어야 하기 때문이다.
- 과금을 시작하면 배포 정책을 따로 정한다:
  - **PUBLIC 유지 + 라이선스 게이트**: 설치·업데이트는 누구나 가능하지만, 키 없이는 `/exec` 등이 403. 구현이 가볍고 지금 링크가 유지된다.
  - **PRIVATE 전환 + 비공개 배포(릴리스 exe/초대 링크)**: 소스·설치기 자체를 제한. `irm` 공개 링크·Pages는 새 경로로 대체해야 한다(§docs/SECURITY.md 5절).
- 어느 쪽이든 **비공개 백엔드 코드·시트·키는 이 저장소에 오지 않는다**.

---

## 8. 열어 둔 결정 (사용자 확인 필요 시점에)

- 요금제별 가격·기간, 트라이얼 일수, 기기 수(`max_devices`) 정책
- 결제 수단(계좌이체/카드/플랫폼)과 갱신 알림(만료 7일 전 안내) 방식
- `max_devices` 초과 시 정책(거부 vs 최오래된 기기 해제)
- Ed25519 서명 검증을 넣을지(§6)
