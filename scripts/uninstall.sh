#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

service_stop || true
if [ -f "$PLIST" ]; then
  rm -f "$PLIST"
  echo "已删除 LaunchAgent: $PLIST"
fi
echo "LibreTV 已停止，程序目录和配置仍保留在: $LIBRETV_INSTALL_DIR"
