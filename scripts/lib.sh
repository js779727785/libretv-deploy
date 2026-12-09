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

# ---------------------------------------------------------------------------
# Node 运行时选择（两种模式，按机器切换）
#
# 方式1 system（默认）：沿用本机 PATH 里的 node，行为与最初版本一致，
#        适合本机 Node 可正常提供局域网访问的电脑。
# 方式2 managed：固定使用受管安装的 Node LTS（默认 22.20.0），仅在出现
#        "127.0.0.1 能访问、<局域网IP> 不能访问" 时启用。
#        该症状来自 Node 25+ 在 macOS 上接受连接后立即断开。
#
# 切换：./scripts/node-mode.sh system|managed（写入 config/deploy.env，仅影响本机）
# ---------------------------------------------------------------------------
: "${LIBRETV_NODE_MODE:=system}"
: "${LIBRETV_NODE_MIN_MAJOR:=18}"
: "${LIBRETV_NODE_SAFE_MAX_MAJOR:=24}"
: "${LIBRETV_NODE_MANAGED_VERSION:=22.20.0}"
: "${LIBRETV_NODE_MANAGED_DIR:=$HOME/.local/libretv-node}"
: "${LIBRETV_NODE_MIRROR:=}"

NODE_BIN_CACHE="$DEPLOY_ROOT/state/node-bin"

node_bin_version() {
  [ -x "$1" ] || return 1
  "$1" -p 'process.versions.node' 2>/dev/null || true
}

node_bin_major() {
  local version
  version="$(node_bin_version "$1")"
  [ -n "$version" ] || return 1
  printf '%s' "${version%%.*}"
}

node_bin_ok() {
  local major
  major="$(node_bin_major "$1")" || return 1
  [ -n "$major" ] || return 1
  [ "$major" -ge "$LIBRETV_NODE_MIN_MAJOR" ]
}

# Node 25+ 在 macOS 上会丢弃来自局域网 IP 的连接
node_bin_risky() {
  local major
  major="$(node_bin_major "$1")" || return 1
  [ -n "$major" ] || return 1
  [ "$major" -gt "$LIBRETV_NODE_SAFE_MAX_MAJOR" ]
}

node_dist_arch() {
  case "$(uname -m)" in
    x86_64) echo x64 ;;
    arm64 | aarch64) echo arm64 ;;
    *) die "不支持的 CPU 架构: $(uname -m)" ;;
  esac
}

node_dist_mirrors() {
  [ -n "$LIBRETV_NODE_MIRROR" ] && printf '%s\n' "${LIBRETV_NODE_MIRROR%/}"
  printf '%s\n' \
    'https://nodejs.org/dist' \
    'https://mirrors.tuna.tsinghua.edu.cn/nodejs-release' \
    'https://npmmirror.com/mirrors/node'
}

node_managed_dir() {
  printf '%s/node-v%s-darwin-%s' "$LIBRETV_NODE_MANAGED_DIR" "$LIBRETV_NODE_MANAGED_VERSION" "$(node_dist_arch)"
}

node_managed_bin() {
  printf '%s/bin/node' "$(node_managed_dir)"
}

node_install_managed() {
  local arch archive tmp base downloaded=0 managed_bin
  arch="$(node_dist_arch)"
  archive="node-v${LIBRETV_NODE_MANAGED_VERSION}-darwin-${arch}.tar.gz"
  tmp="$(mktemp -d)"

  while IFS= read -r base; do
    [ -n "$base" ] || continue
    say "下载 Node ${LIBRETV_NODE_MANAGED_VERSION} (${arch}) <- ${base}" >&2
    if ! curl -fsSL --max-time 600 -o "$tmp/$archive" "$base/v${LIBRETV_NODE_MANAGED_VERSION}/$archive"; then
      echo "  下载失败，换下一个镜像" >&2
      continue
    fi
    if curl -fsSL --max-time 60 -o "$tmp/SHASUMS256.txt" \
      "$base/v${LIBRETV_NODE_MANAGED_VERSION}/SHASUMS256.txt"; then
      if ! (cd "$tmp" && grep -F " $archive" SHASUMS256.txt | shasum -a 256 -c - >/dev/null 2>&1); then
        echo "  校验和不匹配，换下一个镜像" >&2
        rm -f "$tmp/$archive"
        continue
      fi
    else
      echo "  无校验文件，跳过校验" >&2
    fi
    downloaded=1
    break
  done <<EOF
$(node_dist_mirrors)
EOF

  [ "$downloaded" = 1 ] \
    || die "无法下载 Node ${LIBRETV_NODE_MANAGED_VERSION}；可执行 brew install node@22，或设置 LIBRETV_NODE_BIN 指向本机可用的 node"

  mkdir -p "$LIBRETV_NODE_MANAGED_DIR"
  rm -rf "$(node_managed_dir)"
  tar -xzf "$tmp/$archive" -C "$LIBRETV_NODE_MANAGED_DIR"
  rm -rf "$tmp"

  managed_bin="$(node_managed_bin)"
  [ "$(node_bin_version "$managed_bin")" = "$LIBRETV_NODE_MANAGED_VERSION" ] \
    || die "Node ${LIBRETV_NODE_MANAGED_VERSION} 安装后自检失败: $managed_bin"
  printf '%s' "$managed_bin"
}

# 方式1：沿用本机 node
resolve_system_node() {
  local bin
  if [ -n "${LIBRETV_NODE_BIN:-}" ]; then
    [ -x "$LIBRETV_NODE_BIN" ] || die "LIBRETV_NODE_BIN 不可执行: $LIBRETV_NODE_BIN"
    printf '%s' "$LIBRETV_NODE_BIN"
    return 0
  fi
  bin="$(command -v node 2>/dev/null || true)"
  [ -n "$bin" ] \
    || die "未找到 node；请安装 Node.js，或执行 ./scripts/node-mode.sh managed 使用受管 Node ${LIBRETV_NODE_MANAGED_VERSION}"
  node_bin_ok "$bin" \
    || die "Node 版本过低（需要 >= ${LIBRETV_NODE_MIN_MAJOR}）: $bin ($(node_bin_version "$bin"))"
  if node_bin_risky "$bin"; then
    echo "提示：本机 Node $(node_bin_version "$bin") 在 macOS 上可能导致局域网无法访问；如出现该问题请执行 ./scripts/node-mode.sh managed" >&2
  fi
  printf '%s' "$bin"
}

# 方式2：使用受管 Node LTS
resolve_managed_node() {
  local bin
  bin="$(node_managed_bin)"
  if [ -x "$bin" ]; then
    printf '%s' "$bin"
    return 0
  fi
  say "未检测到受管 Node ${LIBRETV_NODE_MANAGED_VERSION}，开始安装" >&2
  node_install_managed
}

# 输出当前模式下的 node 路径；说明信息走 stderr，便于 $(resolve_node_bin) 捕获
resolve_node_bin() {
  case "${LIBRETV_NODE_MODE:-system}" in
    system) resolve_system_node ;;
    managed) resolve_managed_node ;;
    *) die "LIBRETV_NODE_MODE 只能是 system 或 managed，当前值: ${LIBRETV_NODE_MODE:-}" ;;
  esac
}

node_mode() {
  printf '%s' "${LIBRETV_NODE_MODE:-system}"
}

cache_node_bin() {
  local bin="${1:?}"
  mkdir -p "$DEPLOY_ROOT/state"
  printf 'mode=%s\nnode=%s\n' "${LIBRETV_NODE_MODE:-system}" "$bin" >"$NODE_BIN_CACHE"
}

plist_node_bin() {
  [ -f "$PLIST" ] || return 1
  /usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$PLIST" 2>/dev/null || true
}

run_npm() {
  local node_bin="${1:?}"
  shift
  PATH="$(dirname "$node_bin"):$PATH" npm "$@"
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
  local node_bin
  node_bin="$(plist_node_bin)"
  node_bin_supported "$node_bin" || node_bin="$(resolve_node_bin)"
  "$node_bin" - "$1" "$2" <<'NODE'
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
