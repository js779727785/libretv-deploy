#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

service_stop || die "停止失败，端口 $LIBRETV_PORT 仍被占用"
echo "LibreTV 已停止"
