#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

[ -f "$PLIST" ] || die "缺少 LaunchAgent: $PLIST"
service_stop || die "旧服务无法停止"
service_start || die "重启失败"
wait_for_http "$BASE_URL/" || die "服务已重启但 HTTP 检查失败"
echo "LibreTV 已重启"
print_urls
