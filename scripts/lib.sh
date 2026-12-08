#!/bin/bash
set -Eeuo pipefail

DEPLOY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_DIR="$DEPLOY_ROOT/config"

if [ -f "$CONFIG_DIR/deploy.env" ]; then
  # shellcheck disable=SC1091
  set -a
  . "$CONFIG_DIR/deploy.env"
  set +a
fi

: "${LIBRETV_INSTALL_DIR:=$HOME/LibreTV}"
: "${LIBRETV_PORT:=1111}"
: "${LIBRETV_PASSWORD:=1234}"
: "${LIBRETV_LAUNCHD_LABEL:=com.jingshuai.libretv}"
: "${LIBRETV_UPSTREAM_REPO:=LibreSpark/LibreTV}"

PLIST="$HOME/Library/LaunchAgents/$LIBRETV_LAUNCHD_LABEL.plist"
BASE_URL="http://127.0.0.1:$LIBRETV_PORT"
UID_NUM="$(id -u)"

say() {
  printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"
}

require_macos() {
  [ "$(uname -s)" = "Darwin" ] || die "当前部署脚本仅支持 macOS LaunchAgent"
}

node_major() {
  node -p "process.versions.node.split('.')[0]"
}

lan_ip() {
  ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true
}

local_hostname() {
  scutil --get LocalHostName 2>/dev/null || true
}

print_urls() {
  local ip host
  ip="$(lan_ip)"
  host="$(local_hostname)"
  echo "本机地址: http://127.0.0.1:$LIBRETV_PORT"
  if [ -n "$ip" ]; then
    echo "局域网地址: http://$ip:$LIBRETV_PORT"
  fi
  if [ -n "$host" ]; then
    echo "稳定地址: http://$host.local:$LIBRETV_PORT"
  fi
}

latest_release_tag() {
  curl -fsS --max-time 25 "https://api.github.com/repos/$LIBRETV_UPSTREAM_REPO/releases/latest" \
    | jq -r '.tag_name // empty'
}

semver_gt() {
  node - "$1" "$2" <<'NODE'
const parse = (v) => v.replace(/^v/, '').split('.').map((n) => parseInt(n, 10) || 0);
const a = parse(process.argv[2]);
const b = parse(process.argv[3]);
for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
  if ((a[i] || 0) > (b[i] || 0)) process.exit(0);
  if ((a[i] || 0) < (b[i] || 0)) process.exit(1);
}
process.exit(1);
NODE
}

service_loaded() {
  launchctl print "gui/$UID_NUM/$LIBRETV_LAUNCHD_LABEL" >/dev/null 2>&1
}

service_stop() {
  launchctl bootout "gui/$UID_NUM/$LIBRETV_LAUNCHD_LABEL" 2>/dev/null || true
  for _ in {1..30}; do
    if ! lsof -nP -iTCP:"$LIBRETV_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

service_start() {
  for _ in 1 2 3; do
    launchctl bootstrap "gui/$UID_NUM" "$PLIST" 2>/dev/null || true
    sleep 1
    if launchctl kickstart -k "gui/$UID_NUM/$LIBRETV_LAUNCHD_LABEL" >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}

wait_for_http() {
  local url="$1"
  for _ in {1..40}; do
    if [ "$(curl -sS --max-time 3 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)" = "200" ]; then
      return 0
    fi
    sleep 1
  done
  return 1
}

read_password() {
  local password
  password="$(grep '^PASSWORD=' "$LIBRETV_INSTALL_DIR/.env.local" 2>/dev/null | head -1 | cut -d= -f2- || true)"
  password="${password%\'}"
  password="${password#\'}"
  printf '%s' "$password"
}
