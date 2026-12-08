#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

[ -f "$PLIST" ] || die "缺少 LaunchAgent: $PLIST"
service_start || die "启动失败"
wait_for_http "$BASE_URL/" || die "服务已启动但 HTTP 检查失败"
echo "LibreTV 已启动"
print_urls
