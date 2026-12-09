#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

echo "=== LaunchAgent ==="
if service_loaded; then
  launchctl print "gui/$UID_NUM/$LIBRETV_LAUNCHD_LABEL" | grep -E 'state =|pid =|job state =' | sed -n '1,8p'
else
  echo "未加载"
fi

echo "=== 端口监听 ==="
lsof -nP -iTCP:"$LIBRETV_PORT" -sTCP:LISTEN || echo "未监听 $LIBRETV_PORT"

echo "=== Node 运行时 ==="
echo "模式: $(node_mode)（system=沿用本机 node，managed=受管 Node ${LIBRETV_NODE_MANAGED_VERSION}）"
SERVICE_NODE="$(plist_node_bin)"
if [ -n "$SERVICE_NODE" ]; then
  if node_bin_risky "$SERVICE_NODE"; then
    echo "$SERVICE_NODE ($(node_bin_version "$SERVICE_NODE")) 版本较高；若局域网无法访问，执行 ./scripts/node-mode.sh managed"
  else
    echo "$SERVICE_NODE ($(node_bin_version "$SERVICE_NODE"))"
  fi
else
  echo "无法从 LaunchAgent 读取 Node 路径"
fi

echo "=== HTTP ==="
for url in "$BASE_URL/" "http://$(lan_ip):$LIBRETV_PORT/" "http://$(local_hostname).local:$LIBRETV_PORT/"; do
  if [ -n "${url#http://}" ] && [ "$url" != "http://:" ] && [ "$url" != "http://.local:$LIBRETV_PORT/" ]; then
    curl -sS --max-time 5 -o /dev/null -w "$url => HTTP %{http_code}\n" "$url" || true
  fi
done

echo "=== 配置 ==="
if curl -fsS --max-time 5 "$BASE_URL/api/status" >/tmp/libretv-status.json 2>/dev/null; then
  jq '{version,passwordRequired,defaultSources:(.defaultSources|length),defaultLiveSources:(.defaultLiveSources|length)}' /tmp/libretv-status.json
else
  echo "状态接口不可用"
fi

echo "=== 访问地址 ==="
print_urls
