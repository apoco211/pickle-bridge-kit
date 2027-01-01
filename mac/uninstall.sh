#!/usr/bin/env bash
# Pickle PC Bridge — macOS 제거 스크립트
#
#   curl -fsSL https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/mac/uninstall.sh | bash
#
# 하는 일
#   1. launchd 언로드 + ~/Library/LaunchAgents/com.pickle.bridge.plist 제거
#   2. 남아 있는 pc_bridge.py 프로세스가 있으면 정상 종료(SIGTERM) 시도
#   3. 데이터 폴더(~/.pickle-bridge)는 **삭제하지 않고 안내만** 합니다
#      (토큰·로그·파일 보존. 확인 없이 파괴적 삭제 금지)
#
# 옵션
#   --purge   데이터 폴더까지 지우기 — 대화형 터미널에서 DELETE 를 직접 입력해야만 진행
#   -h, --help
#
# 환경변수(선택)
#   PICKLE_BRIDGE_HOME  기본 ~/.pickle-bridge

set -euo pipefail

HOME_DIR="${PICKLE_BRIDGE_HOME:-$HOME/.pickle-bridge}"
LABEL="com.pickle.bridge"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
PURGE=0

usage() {
  sed -n '2,22p' "$0" 2>/dev/null || true
}

for arg in "$@"; do
  case "$arg" in
    --purge) PURGE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "알 수 없는 옵션: $arg (--help 참고)"; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*"; }

TS_BIN=""
if command -v tailscale >/dev/null 2>&1; then
  TS_BIN="$(command -v tailscale)"
elif [ -x "/Applications/Tailscale.app/Contents/MacOS/Tailscale" ]; then
  TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
fi

say "== 1/3 · launchd 언로드"
if [ "$(uname -s)" = "Darwin" ] && command -v launchctl >/dev/null 2>&1; then
  UID_NUM="$(id -u)"
  launchctl bootout "gui/$UID_NUM/$LABEL" >/dev/null 2>&1 || true
  launchctl bootout "gui/$UID_NUM" "$PLIST" >/dev/null 2>&1 || true
  launchctl unload -w "$PLIST" >/dev/null 2>&1 || true
  launchctl disable "gui/$UID_NUM/$LABEL" >/dev/null 2>&1 || true
  say "launchd 언로드 시도 완료: gui/$UID_NUM/$LABEL"
else
  say "launchctl이 없어 launchd 정리를 건너뜁니다."
fi

say "== 2/3 · plist 제거"
if [ -f "$PLIST" ]; then
  rm -f "$PLIST"
  say "삭제: $PLIST"
else
  say "plist 없음: $PLIST"
fi

# plist가 사라졌어도 이미 떠 있는 프로세스가 남아 있으면 정상 종료 요청
if command -v pgrep >/dev/null 2>&1; then
  PIDS="$(pgrep -f "$HOME_DIR/pc_bridge.py" 2>/dev/null || true)"
  if [ -n "$PIDS" ]; then
    say "실행 중인 브릿지 프로세스 종료 요청(SIGTERM): $PIDS"
    # shellcheck disable=SC2086
    kill $PIDS 2>/dev/null || true
  fi
fi

say "== 3/3 · 데이터 폴더"
say "보존됨: $HOME_DIR (토큰·로그·license.json·files 등은 지우지 않았습니다)"
say "  - 완전히 지우려면 내용을 직접 확인한 뒤:  rm -rf \"$HOME_DIR\""
say "  - 또는 이 스크립트에 --purge (대화형 터미널에서 DELETE 입력 필요)"
if [ -n "$TS_BIN" ]; then
  say "  - Tailscale Funnel을 끄려면: \"$TS_BIN\" funnel --bg off  (또는 Tailscale 관리 콘솔에서 비활성화)"
else
  say "  - Tailscale Funnel을 끄려면 Tailscale 관리 콘솔에서 비활성화하세요."
fi

if [ "$PURGE" = "1" ]; then
  case "$HOME_DIR" in
    ""|"/"|"$HOME"|"$HOME/")
      say "안전상 중단: HOME_DIR 값이 위험합니다 ($HOME_DIR)"; exit 1 ;;
  esac
  if [ ! -t 0 ]; then
    say "--purge는 대화형 터미널에서만 동작합니다(파이프 실행에서는 삭제하지 않음)."
    say "직접 실행: bash uninstall.sh --purge"
    exit 0
  fi
  say ""
  say "경고: $HOME_DIR 안의 토큰·라이선스 캐시·작업 파일이 모두 삭제됩니다."
  printf '정말 삭제하려면 DELETE 를 입력하세요: '
  read -r ANSWER
  if [ "$ANSWER" = "DELETE" ]; then
    rm -rf -- "$HOME_DIR"
    say "삭제 완료: $HOME_DIR"
  else
    say "취소 — 삭제하지 않았습니다."
  fi
fi

say "제거 완료"
