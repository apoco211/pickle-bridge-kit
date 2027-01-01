#!/usr/bin/env bash
# Pickle PC Bridge — macOS 원클릭 설치 스크립트
#
#   curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/install.sh | bash
#
# 하는 일
#   1. ~/.pickle-bridge 폴더 준비 + pc_bridge.py 배치(로컬 실행이면 옆 파일 복사, 파이프 실행이면 GitHub raw에서 받음)
#   2. 고정 토큰 자동 생성 → ~/.pickle-bridge/token.txt (chmod 600 · 화면/로그에 출력하지 않음)
#   3. Tailscale 설치 확인 안내(brew install --cask tailscale) → tailscale funnel --bg <port> 안내/시도
#   4. launchd 자동 실행 plist 생성·로드 → ~/Library/LaunchAgents/com.pickle.bridge.plist
#      (--caffeinate 옵션: caffeinate -i 로 덮어 절전 방지)
#   5. 로컬 /ping 자가 확인(토큰은 표준입력으로만 curl에 전달)
#
# 옵션
#   --caffeinate   launchd 실행을 `caffeinate -i`로 감싸 유휴 절전 방지
#   --no-start     plist만 만들고 launchctl 로드는 하지 않음
#   --port=<N>     포트 지정 (기본 8787)
#   -h, --help     도움말
#
# 환경변수(선택)
#   PICKLE_BRIDGE_HOME       기본 ~/.pickle-bridge
#   PICKLE_BRIDGE_PORT       기본 8787
#   PICKLE_BRIDGE_CAFFEINATE 1 이면 --caffeinate 와 같음
#   PICKLE_BRIDGE_SKIP_FUNNEL 1 이면 tailscale funnel 실행을 건너뜀(안내만)
#   PICKLE_BRIDGE_RAW_BASE   pc_bridge.py를 받을 base URL (기본 main/mac)

set -euo pipefail

REPO_RAW="${PICKLE_BRIDGE_RAW_BASE:-https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac}"
HOME_DIR="${PICKLE_BRIDGE_HOME:-$HOME/.pickle-bridge}"
PORT="${PICKLE_BRIDGE_PORT:-8787}"
LABEL="com.pickle.bridge"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CAFFEINATE="${PICKLE_BRIDGE_CAFFEINATE:-0}"
NO_START=0

usage() {
  sed -n '2,28p' "$0" 2>/dev/null || true
}

for arg in "$@"; do
  case "$arg" in
    --caffeinate) CAFFEINATE=1 ;;
    --no-start) NO_START=1 ;;
    --port=*) PORT="${arg#*=}" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "알 수 없는 옵션: $arg (--help 참고)"; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }

step "1/6 · 환경 확인"
if [ "$(uname -s)" != "Darwin" ]; then
  say "이 스크립트는 macOS(Darwin) 전용입니다. 현재: $(uname -s)"
  say "Windows는 루트 README.md의 PickleBridgeSetup.exe / setup.ps1 안내를 사용하세요."
  exit 1
fi
say "macOS $(sw_vers -productVersion 2>/dev/null || echo '?') · $(uname -m)"

if ! command -v python3 >/dev/null 2>&1; then
  say "python3가 필요합니다."
  say "  - Xcode Command Line Tools: xcode-select --install"
  say "  - 또는 Homebrew: brew install python"
  say "설치 후 이 스크립트를 다시 실행하세요."
  exit 1
fi
PYBIN="$(command -v python3)"
if ! "$PYBIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)'; then
  say "python3 3.8 이상이 필요합니다: $("$PYBIN" --version 2>&1)"
  exit 1
fi
say "python3: $PYBIN ($("$PYBIN" --version 2>&1))"

if [ "$PORT" != "8787" ] || [ "$HOME_DIR" != "$HOME/.pickle-bridge" ]; then
  say "사용자 지정: PORT=$PORT · HOME_DIR=$HOME_DIR"
fi

step "2/6 · 프로그램 배치"
umask 077
mkdir -p "$HOME_DIR/files"
chmod 700 "$HOME_DIR" "$HOME_DIR/files"

# 파이프(curl | bash) 실행이면 BASH_SOURCE가 비어 있어 로컬 복사를 건너뛴다.
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
LOCAL_DIR=""
if [ -n "$SCRIPT_PATH" ] && [ -f "$SCRIPT_PATH" ]; then
  LOCAL_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
fi

TMP_SCRIPT="$HOME_DIR/pc_bridge.py.tmp-$$"
if [ -n "$LOCAL_DIR" ] && [ -f "$LOCAL_DIR/pc_bridge.py" ]; then
  cp "$LOCAL_DIR/pc_bridge.py" "$TMP_SCRIPT"
  say "로컬 파일 복사: $LOCAL_DIR/pc_bridge.py"
else
  if ! command -v curl >/dev/null 2>&1; then
    say "curl이 없어 pc_bridge.py를 내려받을 수 없습니다."; exit 1
  fi
  curl -fsSL "$REPO_RAW/pc_bridge.py" -o "$TMP_SCRIPT"
  say "내려받음: $REPO_RAW/pc_bridge.py"
fi
mv "$TMP_SCRIPT" "$HOME_DIR/pc_bridge.py"
chmod 700 "$HOME_DIR/pc_bridge.py"
say "설치 위치: $HOME_DIR/pc_bridge.py"

step "3/6 · 고정 토큰"
TOKEN_FILE="$HOME_DIR/token.txt"
if [ ! -s "$TOKEN_FILE" ]; then
  ( umask 077; "$PYBIN" -c 'import secrets; print(secrets.token_hex(16))' > "$TOKEN_FILE" )
  chmod 600 "$TOKEN_FILE"
  say "새 토큰을 생성했습니다: $TOKEN_FILE (32자리 · chmod 600)"
else
  chmod 600 "$TOKEN_FILE" 2>/dev/null || true
  say "기존 토큰을 유지합니다: $TOKEN_FILE"
fi
say "토큰 원문은 화면·로그에 출력하지 않습니다. 직접 확인: cat \"$TOKEN_FILE\""
say "  ※ 토큰을 채팅·GitHub·스크린샷에 남기지 마세요. 샌 것 같으면 이 파일을 지우고 재설치하세요."

step "4/6 · Tailscale 확인"
TS_BIN=""
if command -v tailscale >/dev/null 2>&1; then
  TS_BIN="$(command -v tailscale)"
elif [ -x "/Applications/Tailscale.app/Contents/MacOS/Tailscale" ]; then
  TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
fi
if [ -z "$TS_BIN" ]; then
  say "Tailscale이 설치되어 있지 않습니다(외부 접속에 필요 · 없어도 로컬 127.0.0.1 접속은 동작)."
  say "  - Homebrew:  brew install --cask tailscale"
  say "  - 수동 설치: https://tailscale.com/download/mac  → 앱 설치 후 같은 계정으로 로그인"
  say "  - 로그인 후:  tailscale funnel --bg $PORT   (처음 1회는 안내되는 관리 콘솔 링크에서 Funnel 활성화)"
else
  say "Tailscale 발견: $TS_BIN"
fi

step "5/6 · launchd 자동 실행 등록"
mkdir -p "$HOME/Library/LaunchAgents"

PROG_ARGS=("$PYBIN" "-u" "$HOME_DIR/pc_bridge.py")
if [ "$CAFFEINATE" = "1" ]; then
  PROG_ARGS=("/usr/bin/caffeinate" "-i" "$PYBIN" "-u" "$HOME_DIR/pc_bridge.py")
  say "caffeinate 절전 방지 옵션: 켜짐 (caffeinate -i)"
else
  say "caffeinate 절전 방지 옵션: 꺼짐 (원하면 --caffeinate 로 재실행)"
fi

"$PYBIN" - "$PLIST" "$LABEL" "$HOME_DIR" "$PORT" "${PROG_ARGS[@]}" <<'PY'
import plistlib
import sys

plist_path, label, home_dir, port = sys.argv[1:5]
prog_args = sys.argv[5:]
pl = {
    "Label": label,
    "ProgramArguments": prog_args,
    "EnvironmentVariables": {
        "PICKLE_BRIDGE_PORT": port,
        "PICKLE_BRIDGE_HOME": home_dir,
        "PYTHONUNBUFFERED": "1",
        "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    },
    "RunAtLoad": True,
    "KeepAlive": True,
    "ThrottleInterval": 10,
    "StandardOutPath": home_dir + "/bridge.stdout.log",
    "StandardErrorPath": home_dir + "/bridge.stderr.log",
}
with open(plist_path, "wb") as fh:
    plistlib.dump(pl, fh)
PY
chmod 600 "$PLIST"
say "plist 생성: $PLIST"

if [ "$NO_START" = "1" ]; then
  say "--no-start: launchctl 로드는 건너뜁니다. 나중에: launchctl bootstrap gui/\$(id -u) \"$PLIST\""
else
  UID_NUM="$(id -u)"
  launchctl bootout "gui/$UID_NUM/$LABEL" >/dev/null 2>&1 || true
  launchctl bootout "gui/$UID_NUM" "$PLIST" >/dev/null 2>&1 || true
  if ! launchctl bootstrap "gui/$UID_NUM" "$PLIST" >/dev/null 2>&1; then
    launchctl unload -w "$PLIST" >/dev/null 2>&1 || true
    launchctl load -w "$PLIST" >/dev/null 2>&1 || true
  fi
  launchctl enable "gui/$UID_NUM/$LABEL" >/dev/null 2>&1 || true
  say "launchd 등록: gui/$UID_NUM/$LABEL"
fi

# 토큰을 프로세스 인자에 노출하지 않고 stdin 설정으로만 curl에 전달
ping_once() {
  curl -sS --max-time 3 -o /dev/null -w '%{http_code}' -K - "http://127.0.0.1:$PORT/ping" <<EOF
header = "Authorization: Bearer $(cat "$TOKEN_FILE")"
EOF
}

if [ "$NO_START" = "1" ]; then
  step "6/6 · 자가 확인"
  say "--no-start 모드라 /ping 확인은 생략합니다."
  exit 0
fi

step "6/6 · 로컬 /ping 자가 확인"
PING_OK=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 1
  CODE="$(ping_once || true)"
  if [ "$CODE" = "200" ]; then
    PING_OK=1
    break
  fi
done

if [ "$PING_OK" = "1" ]; then
  say "로컬 /ping 200 OK — 브릿지가 실행 중입니다 (http://127.0.0.1:$PORT/ping)"
else
  say "로컬 /ping 응답을 아직 받지 못했습니다. 로그를 확인하세요:"
  say "  - $HOME_DIR/bridge.log"
  say "  - $HOME_DIR/bridge.stderr.log"
  say "  - launchctl print gui/$(id -u)/$LABEL | head -20"
fi

if [ -n "$TS_BIN" ] && [ "${PICKLE_BRIDGE_SKIP_FUNNEL:-0}" != "1" ]; then
  if "$TS_BIN" status >/dev/null 2>&1; then
    say ""
    say "Tailscale Funnel 설정 시도: tailscale funnel --bg $PORT"
    if "$TS_BIN" funnel --bg "$PORT" 2>&1 | sed 's/^/    /'; then
      say "Funnel 설정 완료(또는 이미 켜짐). 공개 주소 확인: tailscale funnel status"
    else
      say "Funnel 설정이 바로 안 되면: tailscale status 로그인 확인 → 관리 콘솔에서 Funnel 활성화 → 다시 실행"
    fi
  else
    say ""
    say "Tailscale 로그인 후: tailscale funnel --bg $PORT"
  fi
else
  say ""
  say "외부 접속(선택): Tailscale 로그인 → tailscale funnel --bg $PORT"
fi

say ""
say "설치 완료"
say "  - 상태 확인(로컬): http://127.0.0.1:$PORT/ping  (Authorization: Bearer <토큰>)"
say "  - 토큰 파일: $TOKEN_FILE  (직접 터미널에서만 확인 · 공유 금지)"
say "  - 로그: $HOME_DIR/bridge.log · $HOME_DIR/bridge.stderr.log"
say "  - 절전 방지 옵션: bash install.sh --caffeinate"
say "  - 제거: curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/uninstall.sh | bash"
