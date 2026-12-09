#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

MODE="${1:-update}"
[ "$MODE" = "update" ] || [ "$MODE" = "--check" ] || die "用法: update.sh [--check]"

require_macos
require_cmd git
require_cmd curl
require_cmd jq

NODE_BIN="$(resolve_node_bin)"
[ -x "$(dirname "$NODE_BIN")/npm" ] || die "未找到 npm（应与 Node 同目录）: $(dirname "$NODE_BIN")/npm"

[ -d "$LIBRETV_INSTALL_DIR/.git" ] || die "未找到 LibreTV 仓库: $LIBRETV_INSTALL_DIR"
[ -f "$LIBRETV_INSTALL_DIR/.env.local" ] || die "缺少配置文件: $LIBRETV_INSTALL_DIR/.env.local"
[ -f "$PLIST" ] || die "缺少 LaunchAgent: $PLIST"

OLD_COMMIT="$(git -C "$LIBRETV_INSTALL_DIR" rev-parse HEAD)"
OLD_VERSION="$("$NODE_BIN" -p "require('$LIBRETV_INSTALL_DIR/package.json').version")"

say "查询 GitHub 最新正式版本"
LATEST_TAG="$(latest_release_tag)"
[ -n "$LATEST_TAG" ] || die "无法读取 GitHub 最新 Release"
LATEST_VERSION="${LATEST_TAG#v}"

echo "当前版本：$OLD_VERSION"
echo "GitHub 最新：$LATEST_VERSION ($LATEST_TAG)"

if ! semver_gt "$LATEST_VERSION" "$OLD_VERSION"; then
  say "已是最新版本，不执行更新"
  STATUS_JSON="$(curl -fsS --max-time 10 "$BASE_URL/api/status")"
  "$ROOT/scripts/health-check.sh" \
    --expect-sources "$(printf '%s' "$STATUS_JSON" | jq -r '.defaultSources | length')" \
    --expect-live "$(printf '%s' "$STATUS_JSON" | jq -r '.defaultLiveSources | length')" \
    --expect-version "$OLD_VERSION"
  echo "RESULT=NO_UPDATE CURRENT=$OLD_VERSION LATEST=$LATEST_VERSION"
  exit 0
fi

if [ "$MODE" = "--check" ]; then
  echo "RESULT=UPDATE_AVAILABLE CURRENT=$OLD_VERSION LATEST=$LATEST_VERSION"
  exit 0
fi

say "更新前预检"
[ -z "$(git -C "$LIBRETV_INSTALL_DIR" status --porcelain --untracked-files=no)" ] \
  || die "仓库存在未提交改动，拒绝自动更新"
[ -n "$(lan_ip)" ] || die "未获取到局域网 IP，拒绝自动更新"

BASELINE_STATUS="$(curl -fsS --max-time 10 "$BASE_URL/api/status")"
BASELINE_SOURCES="$(printf '%s' "$BASELINE_STATUS" | jq -r '.defaultSources | length')"
BASELINE_LIVE="$(printf '%s' "$BASELINE_STATUS" | jq -r '.defaultLiveSources | length')"
BASELINE_VERSION="$(printf '%s' "$BASELINE_STATUS" | jq -r '.version')"

[ "$BASELINE_SOURCES" -gt 0 ] || die "当前点播源为空，拒绝自动更新"
[ "$BASELINE_LIVE" -gt 0 ] || die "当前直播源为空，拒绝自动更新"
[ "$BASELINE_VERSION" = "$OLD_VERSION" ] || die "运行版本与代码版本不一致，拒绝自动更新"

"$ROOT/scripts/health-check.sh" \
  --expect-sources "$BASELINE_SOURCES" \
  --expect-live "$BASELINE_LIVE" \
  --expect-version "$BASELINE_VERSION" \
  || die "更新前健康检查失败，拒绝自动更新"

rollback() {
  say "更新失败，开始回滚到 $OLD_VERSION ($OLD_COMMIT)"
  service_stop || true
  git -C "$LIBRETV_INSTALL_DIR" checkout --detach "$OLD_COMMIT"
  (cd "$LIBRETV_INSTALL_DIR" && run_npm "$NODE_BIN" ci --no-audit --no-fund)
  (cd "$LIBRETV_INSTALL_DIR" && run_npm "$NODE_BIN" run build)
  service_start || return 1
  "$ROOT/scripts/health-check.sh" \
    --expect-sources "$BASELINE_SOURCES" \
    --expect-live "$BASELINE_LIVE" \
    --expect-version "$BASELINE_VERSION"
}

say "拉取上游代码并切换到 $LATEST_TAG"
git -C "$LIBRETV_INSTALL_DIR" fetch origin --tags --prune
git -C "$LIBRETV_INSTALL_DIR" checkout --detach "$LATEST_TAG"

say "停止服务并安装依赖"
service_stop || die "无法停止旧服务"

if ! (cd "$LIBRETV_INSTALL_DIR" && run_npm "$NODE_BIN" ci --no-audit --no-fund); then
  rollback || true
  die "依赖安装失败，已尝试回滚"
fi

if ! (cd "$LIBRETV_INSTALL_DIR" && run_npm "$NODE_BIN" run build); then
  rollback || true
  die "构建失败，已尝试回滚"
fi

if ! service_start; then
  rollback || true
  die "新版本启动失败，已尝试回滚"
fi

if ! "$ROOT/scripts/health-check.sh" \
  --expect-sources "$BASELINE_SOURCES" \
  --expect-live "$BASELINE_LIVE" \
  --expect-version "$LATEST_VERSION"; then
  rollback || true
  die "新版本健康检查失败，已尝试回滚"
fi

NEW_COMMIT="$(git -C "$LIBRETV_INSTALL_DIR" rev-parse HEAD)"
mkdir -p "$ROOT/state"
jq -n \
  --arg at "$(date '+%Y-%m-%dT%H:%M:%S%z')" \
  --arg fromVersion "$OLD_VERSION" \
  --arg toVersion "$LATEST_VERSION" \
  --arg fromCommit "$OLD_COMMIT" \
  --arg toCommit "$NEW_COMMIT" \
  --arg status "success" \
  '{at:$at,status:$status,fromVersion:$fromVersion,toVersion:$toVersion,fromCommit:$fromCommit,toCommit:$toCommit}' \
  > "$ROOT/state/last-update.json"

say "更新成功"
echo "RESULT=UPDATED FROM=$OLD_VERSION TO=$LATEST_VERSION FROM_COMMIT=$OLD_COMMIT TO_COMMIT=$NEW_COMMIT"
print_urls
