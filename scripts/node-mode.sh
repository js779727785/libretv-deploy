#!/bin/bash
set -Eeuo pipefail

# 切换本机 LibreTV 使用的 Node 运行时
#   system  — 方式1（默认）：沿用本机 PATH 里的 node
#   managed — 方式2：使用受管 Node LTS（默认 22.20.0），用于排查
#             "127.0.0.1 能访问、<局域网IP> 不能访问" 的情况
#
# 只写入本机 config/deploy.env（不入库），不会影响其他电脑。

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

MODE="${1:-}"
case "$MODE" in
  system | managed) ;;
  *) die "用法: node-mode.sh system|managed" ;;
esac

require_macos
[ "$MODE" = "managed" ] && require_cmd shasum

say "切换 Node 运行模式为 $MODE"
mkdir -p "$CONFIG_DIR"
touch "$CONFIG_DIR/deploy.env"
if grep -q '^LIBRETV_NODE_MODE=' "$CONFIG_DIR/deploy.env"; then
  sed -i '' "s|^LIBRETV_NODE_MODE=.*|LIBRETV_NODE_MODE=$MODE|" "$CONFIG_DIR/deploy.env"
else
  printf '\nLIBRETV_NODE_MODE=%s\n' "$MODE" >>"$CONFIG_DIR/deploy.env"
fi
echo "已更新 $CONFIG_DIR/deploy.env"

LIBRETV_NODE_MODE="$MODE"
NODE_BIN="$(resolve_node_bin)"
[ -x "$NODE_BIN" ] || die "解析到的 Node 不可执行: $NODE_BIN"
cache_node_bin "$NODE_BIN"
echo "使用 Node $(node_bin_version "$NODE_BIN"): $NODE_BIN"

[ -f "$PLIST" ] || die "缺少 LaunchAgent: ${PLIST}，请先执行 ./deploy.sh"
/usr/libexec/PlistBuddy -c "Set :ProgramArguments:0 $NODE_BIN" "$PLIST"
plutil -lint "$PLIST" >/dev/null || die "LaunchAgent plist 校验失败"

say "重启服务"
service_stop || die "旧服务无法停止"
service_start || die "服务启动失败"
wait_for_http "$BASE_URL/" || die "本机地址访问失败"

LAN_IP="$(lan_ip)"
if [ -n "$LAN_IP" ]; then
  if wait_for_http "http://$LAN_IP:$LIBRETV_PORT/"; then
    echo "局域网访问正常: http://$LAN_IP:$LIBRETV_PORT/"
  else
    echo "局域网仍无法访问: http://$LAN_IP:$LIBRETV_PORT/" >&2
    echo "若 Node 版本已降到 ${LIBRETV_NODE_MANAGED_VERSION}，请检查防火墙是否允许 node 接收入站连接。" >&2
    exit 1
  fi
fi

print_urls