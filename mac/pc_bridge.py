#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Pickle PC Bridge — macOS edition (kit v1.0.7 · API 계약 v2.3.1-sec 계열).

Windows 키트의 `pc-bridge.ps1`(v2.1 보안 강화 / 사무실 PC v2.3.1-sec)과 같은
HTTP 계약을 Python 3 표준 라이브러리만으로 구현한 macOS용 브릿지 서버입니다.

같은 계약
  - `GET  /ping`   인증된 상태 확인. 라이선스 게이트가 막혀 있어도 200 + 상태만 보고
  - `GET  /lock`   현재 직렬 잠금 점유자/시작 시각/명령 미리보기
  - `POST /exec`   셸 명령 실행 (타임아웃 · 직렬 잠금 · owner/nolock/waitSec)
  - 인증: `Authorization: Bearer <token>` (상수 시간 비교, 401 거부)
  - 선택적 렌더 키: `/render-*` 경로에서 `X-Render-Key` 또는 Bearer 렌더 키 허용
  - IP별 인증 실패 잠금(5회 → 10분, 429 + Retry-After) · 분당 요청 제한(일반 60 · 비인증 30)
  - 보안 응답 헤더 · CORS · 비밀값 마스킹 로그 · 최소 오류 응답
  - 선택적 라이선스 게이트(license.json 없으면 소유자 로컬 모드, 게이트 없음)

macOS에서 추가한 것
  - `GET /file?path=<상대경로>` · `POST /file {path, content}` — 파일 읽기/쓰기
    (기본 루트 `~/.pickle-bridge/files` 안으로만 허용, 경로 탈출·심볼릭 링크 탈출 차단)
  - `/render-shorts` · `/render-status` · `/render-result` · `/render-bgm` —
    실제 렌더 파이프라인은 아직 macOS에서 검증되지 않았으므로 **스텁**으로,
    ffmpeg / Chrome / node 존재 여부만 감지해 안내 JSON을 돌려줍니다(HTTP 501).

환경변수(선택)
  PICKLE_BRIDGE_HOME        기본 ~/.pickle-bridge (token.txt · bridge.log · license.json 등)
  PICKLE_BRIDGE_HOST        기본 127.0.0.1 (Tailscale Funnel이 로컬로 프록시)
  PICKLE_BRIDGE_PORT        기본 8787
  PICKLE_BRIDGE_FILES_ROOT  기본 <HOME>/files
  PICKLE_BRIDGE_SHELL       기본 /bin/zsh (없으면 /bin/bash)
  PICKLE_BRIDGE_MAX_READ_BYTES   기본 2 MiB
  PICKLE_BRIDGE_MAX_WRITE_BYTES  기본 8 MiB
  PICKLE_BRIDGE_MAX_BODY_BYTES   기본 16 MiB

비밀값 규칙
  - 토큰·렌더 키·라이선스 키는 이 파일에 절대 하드코딩하지 않습니다.
  - 토큰은 `mac/install.sh`가 `~/.pickle-bridge/token.txt`(chmod 600)에 무작위로 만듭니다.
  - 로그에는 토큰·키·Authorization 헤더 값을 `***`로 가려 기록합니다.
"""

from __future__ import annotations

import argparse
import base64
import collections
import datetime
import getpass
import hashlib
import hmac
import ipaddress
import json
import math
import os
import platform
import re
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# ---------------------------------------------------------------------------
# 버전 · 설정
# ---------------------------------------------------------------------------

BRIDGE_VERSION = "2.3.1-sec-mac"


def _env_int(name: str, default: int) -> int:
    try:
        raw = str(os.environ.get(name, "") or "").strip()
        return int(raw) if raw else int(default)
    except (TypeError, ValueError):
        return int(default)


HOME_DIR = os.path.abspath(os.path.expanduser(
    os.environ.get("PICKLE_BRIDGE_HOME") or "~/.pickle-bridge"
))
HOST = os.environ.get("PICKLE_BRIDGE_HOST") or "127.0.0.1"
PORT = _env_int("PICKLE_BRIDGE_PORT", 8787)

LOG_FILE = os.path.join(HOME_DIR, "bridge.log")
TOKEN_FILE = os.path.join(HOME_DIR, "token.txt")
RENDER_KEY_FILE = os.path.join(HOME_DIR, "render-key.txt")
LICENSE_FILE = os.path.join(HOME_DIR, "license.json")
LICENSE_CACHE_FILE = os.path.join(HOME_DIR, "license-cache.json")
DEVICE_ID_FILE = os.path.join(HOME_DIR, "device-id.txt")

FILES_ROOT = os.path.abspath(os.path.expanduser(
    os.environ.get("PICKLE_BRIDGE_FILES_ROOT") or os.path.join(HOME_DIR, "files")
))

MAX_READ_BYTES = _env_int("PICKLE_BRIDGE_MAX_READ_BYTES", 2 * 1024 * 1024)
MAX_WRITE_BYTES = _env_int("PICKLE_BRIDGE_MAX_WRITE_BYTES", 8 * 1024 * 1024)
MAX_BODY_BYTES = _env_int("PICKLE_BRIDGE_MAX_BODY_BYTES", 16 * 1024 * 1024)

DEF_TIMEOUT = 180
MAX_TIMEOUT = 900
MIN_TIMEOUT = 5

EXEC_SHELL = os.environ.get("PICKLE_BRIDGE_SHELL") or (
    "/bin/zsh" if os.path.exists("/bin/zsh") else "/bin/bash"
)

AUTH_FAIL_WINDOW_SEC = 300
AUTH_FAIL_MAX = 5
LOCKOUT_SEC = 600
RATE_GENERAL_PER_MIN = 60
RATE_UNAUTH_PER_MIN = 30
RATE_WINDOW_SEC = 60

RENDER_ROUTES = ("/render-shorts", "/render-status", "/render-result", "/render-bgm")

_TS_NETS = (
    ipaddress.ip_network("100.64.0.0/10"),          # Tailscale IPv4 CGNAT
    ipaddress.ip_network("fd7a:115c:a1e0::/48"),    # Tailscale IPv6
)

_BEARER_AUTH_RE = re.compile(r"^\s*Bearer\s+(\S+)\s*$", re.IGNORECASE)
_BEARER_MASK_RE = re.compile(r"(?i)(Bearer\s+)[A-Za-z0-9\-\._~\+/]+=*")
_RENDER_HDR_MASK_RE = re.compile(r"(?i)(X-Render-Key\s*[:=]\s*)\S+")
_KV_MASK_RE = re.compile(
    r'(?i)("?[A-Za-z_]*(?:license_key|token|render_key|passcode|password)"?\s*[:=]\s*"?)[^"\s,}]+'
)

# 런타임에 채워지는 값 (파일에서만 읽음 · 하드코딩 없음)
TOKEN = ""
RENDER_KEY = ""
HOST_NAME = ""
USER_NAME = ""
OS_NAME = ""
SECRETS = {"token": "", "render_key": "", "license_key": ""}

LICENSE_CFG = {
    "enabled": False,
    "valid": False,
    "url": "",
    "key": "",
    "key_id": "",
    "interval_sec": 60 * 60,
    "grace_sec": 48 * 3600,
    "device_id": "",
}

# 직렬 잠금 (/exec)
EXEC_LOCK = threading.Lock()
STATE_LOCK = threading.Lock()
LOCK_STATE = {"busy": False, "owner": "", "since": "", "cmd": ""}

# 보안 상태(IP별 실패/속도)
SEC_LOCK = threading.Lock()
SEC_IPS = {}
_REQ_COUNTER = [0]

# 라이선스 상태
LICENSE_STATE = {
    "checking": False,
    "status": "",
    "plan": "",
    "expires_at": "",
    "last_ok_wall": 0.0,      # 마지막 성공 검증 시각 (epoch sec)
    "last_attempt_wall": 0.0,
    "next_check_wall": 0.0,
    "anchor_wall": time.time(),  # 브릿지 시작 시각
}

RENDER_ENV = {
    "ffmpeg": "",
    "ffmpegVersion": "",
    "ffprobe": "",
    "chrome": "",
    "node": "",
    "python3": "",
}

_LOG_LOCK = threading.Lock()


# ---------------------------------------------------------------------------
# 로그 · 마스킹 · 비밀값 비교
# ---------------------------------------------------------------------------

def mask_secrets(text) -> str:
    t = str(text)
    for k in (SECRETS.get("token"), SECRETS.get("render_key"), SECRETS.get("license_key")):
        if k and len(k) >= 4:
            t = t.replace(k, "***")
    t = _BEARER_MASK_RE.sub(lambda m: m.group(1) + "***", t)
    t = _RENDER_HDR_MASK_RE.sub(lambda m: m.group(1) + "***", t)
    t = _KV_MASK_RE.sub(lambda m: m.group(1) + "***", t)
    return t


def log_line(tag: str, message) -> None:
    try:
        os.makedirs(HOME_DIR, exist_ok=True)
        line = time.strftime("%Y-%m-%d %H:%M:%S") + "  [" + tag + "] " + mask_secrets(message) + "\n"
        with _LOG_LOCK:
            with open(LOG_FILE, "a", encoding="utf-8", errors="replace") as fh:
                fh.write(line)
    except Exception:
        pass


def secure_equal(a, b) -> bool:
    """상수 시간 비밀값 비교 — 양쪽을 SHA-256 고정 길이로 만든 뒤 compare_digest."""
    if not a or not b:
        return False
    da = hashlib.sha256(str(a).encode("utf-8")).digest()
    db = hashlib.sha256(str(b).encode("utf-8")).digest()
    return hmac.compare_digest(da, db)


def read_secret_file(path: str) -> str:
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read().strip()
    except OSError:
        return ""


# ---------------------------------------------------------------------------
# IP 식별 · 속도 제한 · 인증 실패 잠금
# ---------------------------------------------------------------------------

def _new_ip_entry() -> dict:
    return {
        "fails": 0,
        "fail_first": 0.0,
        "locked_until": 0.0,
        "gen": collections.deque(),
        "unauth": collections.deque(),
        "last_seen": 0.0,
    }


def _get_ip_entry(ip: str) -> dict:
    # 호출자가 SEC_LOCK을 잡은 상태
    e = SEC_IPS.get(ip)
    if e is None:
        e = _new_ip_entry()
        SEC_IPS[ip] = e
    return e


def _prune(dq: collections.deque, cutoff: float) -> None:
    while dq and dq[0] <= cutoff:
        dq.popleft()


def _normalize_ip(text: str):
    try:
        ip = ipaddress.ip_address(str(text).split("%")[0].strip())
        if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
            ip = ip.ipv4_mapped
        return ip
    except ValueError:
        return None


def get_client_ip(handler) -> str:
    remote = ""
    try:
        remote = str(handler.client_address[0]) if handler.client_address else ""
    except Exception:
        remote = ""
    ip = _normalize_ip(remote)
    is_local = False
    if ip is not None:
        try:
            is_local = ip.is_loopback or any(ip in net for net in _TS_NETS)
        except TypeError:
            is_local = ip.is_loopback
        remote = str(ip)
    if is_local:
        xff = handler.headers.get("X-Forwarded-For") or ""
        first = xff.split(",")[0].strip() if xff else ""
        parsed = _normalize_ip(first) if first else None
        if parsed is not None:
            return str(parsed)
    return remote or "unknown"


def rate_gate(client_ip: str):
    """잠금 확인 + 일반 요청 속도 제한. 반환: ('ok'|'locked'|'rate', retry_after_sec)."""
    now = time.monotonic()
    with SEC_LOCK:
        e = _get_ip_entry(client_ip)
        e["last_seen"] = now
        if e["locked_until"] and now >= e["locked_until"]:
            e["locked_until"] = 0.0
            e["fails"] = 0
            e["fail_first"] = 0.0
        if e["locked_until"] > now:
            return ("locked", max(1, int(math.ceil(e["locked_until"] - now))))
        cutoff = now - RATE_WINDOW_SEC
        _prune(e["gen"], cutoff)
        if len(e["gen"]) >= RATE_GENERAL_PER_MIN:
            oldest = e["gen"][0]
            return ("rate", max(1, int(math.ceil((oldest + RATE_WINDOW_SEC) - now))))
        e["gen"].append(now)
        _REQ_COUNTER[0] += 1
        if _REQ_COUNTER[0] % 200 == 0 and len(SEC_IPS) > 64:
            stale_age = LOCKOUT_SEC + RATE_WINDOW_SEC
            stale = [k for k, v in SEC_IPS.items() if now - v["last_seen"] > stale_age]
            for k in stale:
                SEC_IPS.pop(k, None)
        return ("ok", 0)


def register_auth_failure(client_ip: str):
    """인증 실패 기록. 반환: ('deny'|'locked'|'rate', retry_after_sec)."""
    now = time.monotonic()
    with SEC_LOCK:
        e = _get_ip_entry(client_ip)
        _prune(e["unauth"], now - RATE_WINDOW_SEC)
        e["unauth"].append(now)
        if e["fail_first"] <= 0.0 or (now - e["fail_first"]) > AUTH_FAIL_WINDOW_SEC:
            e["fails"] = 0
            e["fail_first"] = now
        if e["fails"] <= 0:
            e["fail_first"] = now
        e["fails"] += 1
        if e["fails"] >= AUTH_FAIL_MAX:
            e["locked_until"] = now + LOCKOUT_SEC
            return ("locked", LOCKOUT_SEC)
        if len(e["unauth"]) >= RATE_UNAUTH_PER_MIN:
            oldest = e["unauth"][0]
            return ("rate", max(1, int(math.ceil((oldest + RATE_WINDOW_SEC) - now))))
        return ("deny", 0)


def clear_auth_failures(client_ip: str) -> None:
    with SEC_LOCK:
        e = SEC_IPS.get(client_ip)
        if e is None:
            return
        if e["fails"] or e["fail_first"]:
            e["fails"] = 0
            e["fail_first"] = 0.0
        if e["unauth"]:
            e["unauth"].clear()


# ---------------------------------------------------------------------------
# 라이선스 게이트 (LICENSE-BILLING-DESIGN.md · Windows v2.1 클라이언트와 동일 상태 기계)
# ---------------------------------------------------------------------------

def _init_license() -> None:
    cfg = LICENSE_CFG
    if not os.path.isfile(LICENSE_FILE):
        return  # license.json 없음 = 소유자 로컬 모드 (게이트 없음)
    try:
        with open(LICENSE_FILE, "r", encoding="utf-8") as fh:
            lj = json.load(fh)
    except Exception:
        return
    if not isinstance(lj, dict):
        return
    url = str(lj.get("license_url") or "").strip()
    key = str(lj.get("license_key") or "").strip()
    if not url:
        return

    interval_min = 60
    grace_hours = 48
    try:
        v = int(lj.get("check_interval_minutes"))
        if v >= 5:
            interval_min = min(v, 1440)
    except (TypeError, ValueError):
        pass
    try:
        v = int(lj.get("grace_hours"))
        if v >= 1:
            grace_hours = min(v, 168)
    except (TypeError, ValueError):
        pass

    key_id = hashlib.sha256(key.encode("utf-8")).hexdigest()[:12] if key else ""
    valid = url.startswith("https://") and len(key) >= 8

    cfg.update({
        "enabled": True,
        "valid": valid,
        "url": url,
        "key": key,
        "key_id": key_id,
        "interval_sec": interval_min * 60,
        "grace_sec": grace_hours * 3600,
        "device_id": "",
    })
    if key:
        SECRETS["license_key"] = key

    # 익명 기기 ID (랜덤 16바이트 hex · 하드웨어 지문 아님)
    dev = read_secret_file(DEVICE_ID_FILE)
    if len(dev) < 8:
        dev = secrets.token_hex(16)
        try:
            os.makedirs(HOME_DIR, exist_ok=True)
            with open(DEVICE_ID_FILE, "w", encoding="utf-8") as fh:
                fh.write(dev)
            try:
                os.chmod(DEVICE_ID_FILE, 0o600)
            except OSError:
                pass
        except OSError:
            pass
    cfg["device_id"] = dev

    # 마지막 성공 검증 캐시 읽기 (같은 키일 때만)
    try:
        if os.path.isfile(LICENSE_CACHE_FILE):
            with open(LICENSE_CACHE_FILE, "r", encoding="utf-8") as fh:
                cj = json.load(fh)
            if isinstance(cj, dict) and str(cj.get("key_id") or "") == key_id:
                LICENSE_STATE["status"] = str(cj.get("status") or "").strip().lower()
                LICENSE_STATE["plan"] = str(cj.get("plan") or "")
                LICENSE_STATE["expires_at"] = str(cj.get("expires_at") or "")
                lv = str(cj.get("last_verified_at") or "")
                if lv:
                    try:
                        dt = datetime.datetime.strptime(lv, "%Y-%m-%dT%H:%M:%SZ").replace(
                            tzinfo=datetime.timezone.utc)
                        LICENSE_STATE["last_ok_wall"] = dt.timestamp()
                    except ValueError:
                        pass
    except Exception:
        pass


def invoke_license_verify() -> dict:
    out = {"ok": False, "status": "", "plan": "", "expires_at": "", "error": ""}
    cfg = LICENSE_CFG
    try:
        payload = json.dumps({
            "action": "verify",
            "license_key": cfg["key"],
            "device_id": cfg["device_id"],
            "device_name": HOST_NAME,
            "bridge_version": BRIDGE_VERSION,
        }, separators=(",", ":")).encode("utf-8")
        req = urllib.request.Request(
            cfg["url"],
            data=payload,
            method="POST",
            headers={
                "Content-Type": "application/json; charset=utf-8",
                "Cache-Control": "no-cache",
                "Pragma": "no-cache",
                "User-Agent": "pc-bridge-mac/" + BRIDGE_VERSION,
            },
        )
        with urllib.request.urlopen(req, timeout=6) as resp:
            raw = resp.read(256 * 1024)
        try:
            data = json.loads(raw.decode("utf-8", "replace"))
        except Exception:
            data = None
        st = ""
        if isinstance(data, dict):
            st = str(data.get("status") or "").strip().lower()
        if st in ("active", "expired", "suspended"):
            out["ok"] = True
            out["status"] = st
            out["plan"] = str(data.get("plan") or "")
            out["expires_at"] = str(data.get("expires_at") or "")
        else:
            out["error"] = "invalid_response"
    except Exception as exc:  # 네트워크 오류 등 — 원문은 로그에서 마스킹됨
        out["error"] = str(exc)
    return out


def save_license_cache(status: str, plan: str, expires_at: str, verified_wall: float) -> None:
    try:
        obj = {
            "key_id": LICENSE_CFG["key_id"],
            "status": status,
            "plan": plan,
            "expires_at": expires_at,
            "last_verified_at": datetime.datetime.fromtimestamp(
                verified_wall, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        }
        tmp = LICENSE_CACHE_FILE + ".tmp-" + secrets.token_hex(4)
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(obj, fh, ensure_ascii=False, indent=2)
        try:
            os.chmod(tmp, 0o600)
        except OSError:
            pass
        os.replace(tmp, LICENSE_CACHE_FILE)
    except Exception:
        pass


def evaluate_license():
    """반환: (allowed, error_code, status, plan, expires_at)."""
    cfg = LICENSE_CFG
    if not cfg["enabled"]:
        return (True, "", "local", "", "")

    if not cfg["valid"]:
        return (False, "license_invalid_config", "unverified", "", "")

    now_wall = time.time()
    need_check = False
    with SEC_LOCK:
        if not LICENSE_STATE["checking"] and now_wall >= LICENSE_STATE["next_check_wall"]:
            LICENSE_STATE["checking"] = True
            need_check = True

    if need_check:
        vr = invoke_license_verify()
        after_wall = time.time()
        with SEC_LOCK:
            LICENSE_STATE["last_attempt_wall"] = after_wall
            LICENSE_STATE["checking"] = False
            if vr["ok"]:
                LICENSE_STATE["status"] = vr["status"]
                LICENSE_STATE["plan"] = vr["plan"]
                LICENSE_STATE["expires_at"] = vr["expires_at"]
                LICENSE_STATE["last_ok_wall"] = after_wall
                LICENSE_STATE["next_check_wall"] = after_wall + cfg["interval_sec"]
            else:
                LICENSE_STATE["next_check_wall"] = after_wall + 300
        if vr["ok"]:
            save_license_cache(vr["status"], vr["plan"], vr["expires_at"], after_wall)
            log_line("exec", "license: verified status=%s plan=%s expires=%s"
                     % (vr["status"], vr["plan"], vr["expires_at"]))
        else:
            log_line("exec", "license: verify failed (%s)" % mask_secrets(vr["error"]))

    with SEC_LOCK:
        st = LICENSE_STATE["status"]
        plan = LICENSE_STATE["plan"]
        expires = LICENSE_STATE["expires_at"]
        last_ok = LICENSE_STATE["last_ok_wall"]
        anchor = LICENSE_STATE["anchor_wall"]

    base = last_ok if last_ok > 0 else anchor
    age = now_wall - base
    grace = float(cfg["grace_sec"])
    within_grace = (-300.0 <= age <= grace)

    if st == "suspended":
        return (False, "license_suspended", "suspended", plan, expires)
    if st == "expired":
        return (False, "license_expired", "expired", plan, expires)
    if st == "active":
        if within_grace:
            return (True, "", "active", plan, expires)
        return (False, "license_unverified", "unverified", plan, expires)
    if within_grace:
        return (True, "", "unverified", plan, expires)
    return (False, "license_unverified", "unverified", plan, expires)


# ---------------------------------------------------------------------------
# 렌더 환경 감지 (스텁 안내용)
# ---------------------------------------------------------------------------

def _first_existing(paths):
    for p in paths:
        if p and os.path.isfile(p):
            return p
    return ""


def detect_render_env() -> None:
    RENDER_ENV["ffmpeg"] = shutil.which("ffmpeg") or ""
    if not RENDER_ENV["ffmpeg"]:
        RENDER_ENV["ffmpeg"] = _first_existing(["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"])
    RENDER_ENV["ffprobe"] = shutil.which("ffprobe") or _first_existing(
        ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"])
    RENDER_ENV["node"] = shutil.which("node") or _first_existing(
        ["/opt/homebrew/bin/node", "/usr/local/bin/node"])
    RENDER_ENV["python3"] = shutil.which("python3") or sys.executable or ""
    RENDER_ENV["chrome"] = _first_existing([
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        os.path.expanduser("~/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
        "/Applications/Chromium.app/Contents/MacOS/Chromium",
        "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
    ])
    if RENDER_ENV["ffmpeg"]:
        try:
            p = subprocess.run([RENDER_ENV["ffmpeg"], "-version"], stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                               text=True, encoding="utf-8", errors="replace", timeout=4)
            first = (p.stdout or "").splitlines()
            if first:
                RENDER_ENV["ffmpegVersion"] = first[0].strip()[:120]
        except Exception:
            pass


def render_stub_payload(route: str) -> dict:
    ev = dict(RENDER_ENV)
    missing = []
    if not ev.get("ffmpeg"):
        missing.append("ffmpeg (설치: brew install ffmpeg)")
    if not ev.get("chrome"):
        missing.append("Google Chrome (선택 · CDP 9222 사용 시)")
    hints = []
    if route == "/render-shorts":
        hints.append("POST /render-shorts 렌더 파이프라인(edge-tts · faster-whisper · ffmpeg 덕킹)은 macOS 실기 검증 전입니다.")
    elif route == "/render-bgm":
        hints.append("BGM 카테고리 목록(manifest.json)은 macOS 렌더 파이프라인이 붙을 때 제공됩니다.")
    elif route in ("/render-status", "/render-result"):
        hints.append("렌더 작업이 없습니다 — macOS는 아직 렌더 작업을 만들지 않습니다.")
    if missing:
        hints.append("감지되지 않은 도구: " + ", ".join(missing))
    else:
        hints.append("필수 도구(ffmpeg)는 감지되었습니다. 렌더 스크립트 이식은 별도 작업입니다.")
    return {
        "ok": False,
        "error": "render_not_implemented",
        "route": route,
        "platform": "macos",
        "version": BRIDGE_VERSION,
        "message": "macOS 브릿지는 렌더 라우트 스텁만 제공합니다. 실제 영상 렌더는 아직 지원되지 않습니다.",
        "detected": ev,
        "missing": missing,
        "hint": " ".join(hints),
    }


# ---------------------------------------------------------------------------
# 파일 읽기/쓰기 — 경로 안전 검사
# ---------------------------------------------------------------------------

class BadPath(Exception):
    pass


def resolve_in_root(root: str, rel) -> str:
    """상대경로 rel을 root 안으로 정규화. 탈출(.. · 절대경로 · 심볼릭 링크)은 BadPath."""
    if not isinstance(rel, str):
        raise BadPath("invalid_path")
    rel = rel.strip()
    if not rel or "\x00" in rel:
        raise BadPath("invalid_path")
    if rel.startswith(("/", "~")) or os.path.isabs(rel):
        raise BadPath("invalid_path")
    parts = [p for p in rel.replace("\\", "/").split("/") if p not in ("", ".")]
    if not parts:
        raise BadPath("invalid_path")
    if any(p == ".." for p in parts):
        raise BadPath("invalid_path")
    root_real = os.path.realpath(root)
    candidate = os.path.realpath(os.path.join(root_real, *parts))
    if candidate != root_real and not candidate.startswith(root_real + os.sep):
        raise BadPath("invalid_path")
    return candidate


def _rel_display(root: str, candidate: str) -> str:
    try:
        return os.path.relpath(candidate, os.path.realpath(root)).replace(os.sep, "/")
    except ValueError:
        return os.path.basename(candidate)


def _write_atomic(candidate: str, data: bytes) -> None:
    parent = os.path.dirname(candidate)
    os.makedirs(parent, mode=0o700, exist_ok=True)
    tmp = candidate + ".tmp-" + secrets.token_hex(4)
    try:
        with open(tmp, "wb") as fh:
            fh.write(data)
            try:
                fh.flush()
                os.fsync(fh.fileno())
            except OSError:
                pass
        try:
            os.chmod(tmp, 0o600)
        except OSError:
            pass
        os.replace(tmp, candidate)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


# ---------------------------------------------------------------------------
# HTTP 핸들러
# ---------------------------------------------------------------------------

class BodyTooLarge(Exception):
    pass


class BridgeHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "PCBridge-mac/" + BRIDGE_VERSION
    sys_version = ""

    def log_message(self, fmt, *args):  # 기본 stderr 로그 끄기 (bridge.log만 사용)
        return

    # ---- 응답 헬퍼 ---------------------------------------------------------

    def _send(self, status: int, body: bytes, content_type: str, extra_headers=None) -> None:
        try:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Render-Key")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Max-Age", "600")
            self.send_header("Access-Control-Expose-Headers", "Retry-After")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("Connection", "close")
            if extra_headers:
                for k, v in extra_headers.items():
                    self.send_header(k, str(v))
            self.end_headers()
            if body and self.command != "HEAD":
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            self.close_connection = True

    def _json(self, status: int, obj: dict, extra_headers=None) -> None:
        body = json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self._send(status, body, "application/json; charset=utf-8", extra_headers)

    def _empty(self, status: int) -> None:
        self._send(status, b"", "text/plain; charset=utf-8")

    def _read_body(self) -> bytes:
        cl = self.headers.get("Content-Length")
        if not cl:
            return b""
        try:
            n = int(cl)
        except ValueError:
            return b""
        if n <= 0:
            return b""
        if n > MAX_BODY_BYTES:
            raise BodyTooLarge()
        chunks = []
        remaining = n
        while remaining > 0:
            chunk = self.rfile.read(min(65536, remaining))
            if not chunk:
                break
            chunks.append(chunk)
            remaining -= len(chunk)
        return b"".join(chunks)

    # ---- HTTP 메서드 -------------------------------------------------------

    def do_OPTIONS(self):
        # CORS preflight: 인증 없이 즉시 204
        self._empty(204)

    def do_GET(self):
        self._handle()

    def do_POST(self):
        self._handle()

    # ---- 공통 요청 처리 -----------------------------------------------------

    def _handle(self):
        try:
            parsed = urllib.parse.urlsplit(self.path)
            path = parsed.path or "/"
            query = urllib.parse.parse_qs(parsed.query, keep_blank_values=True)

            client_ip = get_client_ip(self)
            gate, retry = rate_gate(client_ip)
            if gate == "locked":
                self._json(429, {"ok": False, "error": "too_many_attempts"},
                           {"Retry-After": str(retry)})
                return
            if gate == "rate":
                self._json(429, {"ok": False, "error": "rate_limited"},
                           {"Retry-After": str(retry)})
                return

            # ---- 인증 (상수 시간 비교) ----
            auth_header = self.headers.get("Authorization") or ""
            bearer = ""
            m = _BEARER_AUTH_RE.match(auth_header)
            if m:
                bearer = m.group(1)
            render_hdr = (self.headers.get("X-Render-Key") or "").strip()
            is_render = path.startswith("/render-")

            authed = False
            if TOKEN and bearer and secure_equal(bearer, TOKEN):
                authed = True
            if (not authed) and is_render and RENDER_KEY:
                # 렌더 전용 키: X-Render-Key 헤더 또는 Authorization: Bearer (shorts-bench 클라이언트)
                if render_hdr and secure_equal(render_hdr, RENDER_KEY):
                    authed = True
                elif bearer and secure_equal(bearer, RENDER_KEY):
                    authed = True

            if not authed:
                kind, retry = register_auth_failure(client_ip)
                if kind == "locked":
                    log_line("server", "auth lockout ip=%s (10m)" % client_ip)
                    self._json(429, {"ok": False, "error": "too_many_attempts"},
                               {"Retry-After": str(retry)})
                    return
                if kind == "rate":
                    self._json(429, {"ok": False, "error": "rate_limited"},
                               {"Retry-After": str(retry)})
                    return
                self._json(401, {"ok": False, "error": "unauthorized"})
                return

            clear_auth_failures(client_ip)

            # ---- 선택적 라이선스 게이트 ----
            lic_allowed, lic_error, lic_status, lic_plan, lic_expires = evaluate_license()

            # /ping 은 게이트와 무관하게 200 + 상태만 보고
            if self.command == "GET" and path == "/ping":
                with STATE_LOCK:
                    busy = bool(LOCK_STATE["busy"])
                    owner = str(LOCK_STATE["owner"])
                ping = {
                    "ok": True,
                    "version": BRIDGE_VERSION,
                    "host": HOST_NAME,
                    "user": USER_NAME,
                    "os": OS_NAME,
                    "time": datetime.datetime.now().isoformat(timespec="seconds"),
                    "busy": busy,
                    "owner": owner,
                    "license_status": lic_status,
                }
                if LICENSE_CFG["enabled"]:
                    ping["license_ok"] = bool(lic_allowed)
                    if lic_plan:
                        ping["license_plan"] = lic_plan
                    if lic_expires:
                        ping["license_expires_at"] = lic_expires
                self._json(200, ping)
                return

            if not lic_allowed:
                self._json(403, {"ok": False, "error": lic_error})
                return

            # ---- 라우트 ----
            if path == "/lock" and self.command == "GET":
                with STATE_LOCK:
                    payload = {
                        "ok": True,
                        "busy": bool(LOCK_STATE["busy"]),
                        "owner": str(LOCK_STATE["owner"]),
                        "since": str(LOCK_STATE["since"]),
                        "cmd": str(LOCK_STATE["cmd"]),
                    }
                self._json(200, payload)
                return

            if path == "/exec" and self.command == "POST":
                self._handle_exec()
                return

            if path == "/file":
                if self.command == "GET":
                    self._handle_file_get(query)
                    return
                if self.command == "POST":
                    self._handle_file_post()
                    return

            if path in RENDER_ROUTES:
                self._json(501, render_stub_payload(path))
                return

            self._json(404, {"ok": False, "error": "not found"})

        except BodyTooLarge:
            self._json(413, {"ok": False, "error": "payload_too_large"})
        except Exception as exc:
            log_line("exec", "ERROR " + str(exc))
            try:
                self._json(500, {"ok": False, "error": "internal_error"})
            except Exception:
                pass

    # ---- /exec -------------------------------------------------------------

    def _handle_exec(self):
        raw = self._read_body()
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            self._json(400, {"ok": False, "error": "invalid json"})
            return
        if not isinstance(body, dict):
            self._json(400, {"ok": False, "error": "invalid json"})
            return

        cmd = body.get("cmd")
        if not isinstance(cmd, str) or not cmd.strip():
            self._json(400, {"ok": False, "error": "empty cmd"})
            return

        tmo = DEF_TIMEOUT
        try:
            v = body.get("timeout")
            if v is not None:
                iv = int(v)
                if iv >= MIN_TIMEOUT:
                    tmo = min(iv, MAX_TIMEOUT)
        except (TypeError, ValueError):
            pass

        owner = "unknown"
        ov = body.get("owner")
        if isinstance(ov, str) and ov.strip():
            owner = ov.strip()

        nl = body.get("nolock")
        if isinstance(nl, str):
            nolock = nl.strip().lower() in ("1", "true", "yes")
        else:
            nolock = bool(nl)

        wait_sec = tmo
        try:
            wv = body.get("waitSec")
            if wv is not None:
                iw = int(wv)
                if iw >= 0:
                    wait_sec = min(iw, MAX_TIMEOUT)
        except (TypeError, ValueError):
            pass

        acquired = False
        if not nolock:
            if wait_sec > 0:
                acquired = EXEC_LOCK.acquire(timeout=wait_sec)
            else:
                acquired = EXEC_LOCK.acquire(blocking=False)
            if not acquired:
                with STATE_LOCK:
                    held_by = str(LOCK_STATE["owner"])
                    since = str(LOCK_STATE["since"])
                log_line("exec", "BUSY owner=%s heldBy=%s since=%s" % (owner, held_by, since))
                self._json(503, {
                    "ok": False,
                    "busy": True,
                    "heldBy": held_by,
                    "since": since,
                    "error": "bridge busy (another task is running)",
                })
                return

        started = time.monotonic()
        try:
            if acquired:
                with STATE_LOCK:
                    LOCK_STATE["busy"] = True
                    LOCK_STATE["owner"] = owner
                    LOCK_STATE["since"] = datetime.datetime.now().isoformat(timespec="seconds")
                    LOCK_STATE["cmd"] = mask_secrets(cmd[:80])

            try:
                proc = subprocess.Popen(
                    [EXEC_SHELL, "-lc", cmd],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    start_new_session=True,
                    cwd=os.path.expanduser("~"),
                )
            except Exception as exc:
                log_line("exec", "spawn failed: " + str(exc))
                self._json(500, {"ok": False, "error": "internal_error"})
                return

            try:
                so, se = proc.communicate(timeout=tmo)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
                except Exception:
                    try:
                        proc.kill()
                    except Exception:
                        pass
                try:
                    so, se = proc.communicate(timeout=5)
                except Exception:
                    so, se = "", ""
                log_line("exec", "TIMEOUT %ds owner=%s pid=%s cmd=%s"
                         % (tmo, owner, proc.pid, cmd[:160]))
                self._json(504, {
                    "ok": False,
                    "timeout": True,
                    "timeoutSec": tmo,
                    "exitCode": -1,
                    "stdout": so or "",
                    "stderr": (se or "") + ("\n[killed by bridge: exec exceeded %ds]" % tmo),
                })
                return

            rc = proc.returncode
            elapsed = round(time.monotonic() - started, 1)
            if rc != 0:
                log_line("exec", "exit=%s owner=%s sec=%s cmd=%s" % (rc, owner, elapsed, cmd[:120]))
            self._json(200, {
                "ok": True,
                "exitCode": rc,
                "stdout": so or "",
                "stderr": se or "",
                "elapsedSec": elapsed,
            })
        finally:
            if acquired:
                with STATE_LOCK:
                    LOCK_STATE["busy"] = False
                    LOCK_STATE["owner"] = ""
                    LOCK_STATE["since"] = ""
                    LOCK_STATE["cmd"] = ""
                try:
                    EXEC_LOCK.release()
                except RuntimeError:
                    pass

    # ---- /file -------------------------------------------------------------

    def _handle_file_get(self, query: dict):
        rel = (query.get("path") or [""])[0]
        try:
            candidate = resolve_in_root(FILES_ROOT, rel)
        except BadPath:
            self._json(400, {"ok": False, "error": "invalid_path"})
            return
        if not os.path.exists(candidate):
            self._json(404, {"ok": False, "error": "not_found"})
            return
        if not os.path.isfile(candidate):
            self._json(400, {"ok": False, "error": "not_a_file"})
            return
        try:
            size = os.path.getsize(candidate)
        except OSError:
            self._json(500, {"ok": False, "error": "internal_error"})
            return
        if size > MAX_READ_BYTES:
            self._json(413, {"ok": False, "error": "too_large", "size": size,
                             "max": MAX_READ_BYTES})
            return
        try:
            with open(candidate, "rb") as fh:
                raw = fh.read(MAX_READ_BYTES + 1)
        except OSError:
            self._json(500, {"ok": False, "error": "internal_error"})
            return
        if len(raw) > MAX_READ_BYTES:
            self._json(413, {"ok": False, "error": "too_large", "max": MAX_READ_BYTES})
            return
        try:
            content = raw.decode("utf-8")
            encoding = "utf-8"
        except UnicodeDecodeError:
            content = base64.b64encode(raw).decode("ascii")
            encoding = "base64"
        self._json(200, {
            "ok": True,
            "path": _rel_display(FILES_ROOT, candidate),
            "size": len(raw),
            "encoding": encoding,
            "content": content,
        })

    def _handle_file_post(self):
        raw = self._read_body()
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            self._json(400, {"ok": False, "error": "invalid json"})
            return
        if not isinstance(body, dict):
            self._json(400, {"ok": False, "error": "invalid json"})
            return

        rel = body.get("path")
        content = body.get("content")
        if not isinstance(rel, str) or not rel.strip():
            self._json(400, {"ok": False, "error": "invalid_path"})
            return
        if content is None:
            content = ""
        if not isinstance(content, str):
            self._json(400, {"ok": False, "error": "invalid_content"})
            return

        enc = str(body.get("encoding") or "utf-8").strip().lower()
        if enc in ("base64", "b64"):
            try:
                data = base64.b64decode(content.encode("ascii"), validate=True)
            except Exception:
                self._json(400, {"ok": False, "error": "invalid_base64"})
                return
        elif enc in ("utf-8", "utf8", "text"):
            data = content.encode("utf-8")
        else:
            self._json(400, {"ok": False, "error": "invalid_encoding"})
            return

        if len(data) > MAX_WRITE_BYTES:
            self._json(413, {"ok": False, "error": "too_large", "max": MAX_WRITE_BYTES})
            return

        try:
            candidate = resolve_in_root(FILES_ROOT, rel)
        except BadPath:
            self._json(400, {"ok": False, "error": "invalid_path"})
            return

        append = body.get("append")
        if isinstance(append, str):
            append = append.strip().lower() in ("1", "true", "yes")
        else:
            append = bool(append)

        try:
            os.makedirs(FILES_ROOT, mode=0o700, exist_ok=True)
            if append:
                parent = os.path.dirname(candidate)
                os.makedirs(parent, mode=0o700, exist_ok=True)
                # mkdir 뒤 경로를 한 번 더 확인 (심볼릭 링크 교체 방지)
                candidate = resolve_in_root(FILES_ROOT, rel)
                with open(candidate, "ab") as fh:
                    fh.write(data)
            else:
                _write_atomic(candidate, data)
            final_size = os.path.getsize(candidate)
        except BadPath:
            self._json(400, {"ok": False, "error": "invalid_path"})
            return
        except OSError:
            log_line("exec", "file write error: " + _rel_display(FILES_ROOT, candidate))
            self._json(500, {"ok": False, "error": "internal_error"})
            return

        self._json(200, {
            "ok": True,
            "path": _rel_display(FILES_ROOT, candidate),
            "bytes": len(data),
            "size": final_size,
        })


class BridgeServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


# ---------------------------------------------------------------------------
# 진입점
# ---------------------------------------------------------------------------

def _detect_host_name() -> str:
    try:
        p = subprocess.run(["/usr/sbin/scutil", "--get", "ComputerName"], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=2)
        name = (p.stdout or "").strip()
        if name:
            return name
    except Exception:
        pass
    return platform.node() or socket.gethostname() or "mac"


def main(argv=None) -> int:
    global TOKEN, RENDER_KEY, HOST_NAME, USER_NAME, OS_NAME
    ap = argparse.ArgumentParser(description="Pickle PC Bridge — macOS edition")
    ap.add_argument("--host", default=HOST)
    ap.add_argument("--port", type=int, default=PORT)
    args = ap.parse_args(argv)

    os.makedirs(HOME_DIR, mode=0o700, exist_ok=True)
    os.makedirs(FILES_ROOT, mode=0o700, exist_ok=True)

    TOKEN = read_secret_file(TOKEN_FILE)
    if not TOKEN:
        print("[오류] 토큰 파일이 없습니다: " + TOKEN_FILE, file=sys.stderr)
        print("       mac/install.sh 로 설치하거나, 이 폴더에 32자리 무작위 토큰 파일을 먼저 만드세요.",
              file=sys.stderr)
        return 2
    SECRETS["token"] = TOKEN

    RENDER_KEY = read_secret_file(RENDER_KEY_FILE)
    if RENDER_KEY:
        SECRETS["render_key"] = RENDER_KEY

    HOST_NAME = _detect_host_name()
    try:
        USER_NAME = getpass.getuser()
    except Exception:
        USER_NAME = os.environ.get("USER", "")
    OS_NAME = platform.platform() if not sys.platform.startswith("darwin") else (
        "macOS " + platform.mac_ver()[0] + " (" + platform.machine() + ")")

    _init_license()
    detect_render_env()

    try:
        server = BridgeServer((args.host, args.port), BridgeHandler)
    except OSError as exc:
        print("[오류] 포트 %d 를 열 수 없습니다: %s" % (args.port, exc), file=sys.stderr)
        return 1

    def _stop(signum, frame):
        threading.Thread(target=server.shutdown, daemon=True).start()

    try:
        signal.signal(signal.SIGTERM, _stop)
        signal.signal(signal.SIGINT, _stop)
    except Exception:
        pass

    log_line("server", "start v%s pid=%d port=%d license=%s"
             % (BRIDGE_VERSION, os.getpid(), args.port, bool(LICENSE_CFG["enabled"])))
    print("Pickle PC Bridge (macOS) %s — listening on http://%s:%d (token file: %s)"
          % (BRIDGE_VERSION, args.host, args.port, TOKEN_FILE), flush=True)

    try:
        server.serve_forever(poll_interval=0.5)
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
