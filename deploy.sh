#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

require_macos
require_cmd git
require_cmd curl
require_cmd jq
require_cmd lsof
require_cmd shasum

NODE_BIN="$(resolve_node_bin)"
NPM_BIN="$(dirname "$NODE_BIN")/npm"
[ -x "$NPM_BIN" ] || die "未找到 npm（应与 Node 同目录）: $NPM_BIN"
say "使用 Node $(node_bin_version "$NODE_BIN") ($NODE_BIN)"
[ -f "$CONFIG_DIR/default-sources.json" ] || die "缺少 config/default-sources.json"
[ -f "$CONFIG_DIR/default-live-sources.json" ] || die "缺少 config/default-live-sources.json"
[ -f "$ROOT/launchd/com.jingshuai.libretv.plist.template" ] || die "缺少 LaunchAgent 模板"

if lsof -nP -iTCP:"$LIBRETV_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  if ! service_loaded; then
    die "端口 $LIBRETV_PORT 已被其他进程占用"
  fi
  say "检测到现有 LibreTV 服务，部署结束后会重启"
fi

say "准备上游代码到 $LIBRETV_INSTALL_DIR"
if [ ! -d "$LIBRETV_INSTALL_DIR/.git" ]; then
  if [ -e "$LIBRETV_INSTALL_DIR" ] && [ -n "$(ls -A "$LIBRETV_INSTALL_DIR" 2>/dev/null || true)" ]; then
    die "$LIBRETV_INSTALL_DIR 已存在且不是 LibreTV Git 仓库"
  fi
  git clone "https://github.com/$LIBRETV_UPSTREAM_REPO.git" "$LIBRETV_INSTALL_DIR"
else
  REMOTE_URL="$(git -C "$LIBRETV_INSTALL_DIR" remote get-url origin)"
  printf '%s' "$REMOTE_URL" | grep -q "$LIBRETV_UPSTREAM_REPO" \
    || die "现有仓库 origin 不是 $LIBRETV_UPSTREAM_REPO: $REMOTE_URL"
  [ -z "$(git -C "$LIBRETV_INSTALL_DIR" status --porcelain --untracked-files=no)" ] \
    || die "现有仓库存在未提交改动，拒绝覆盖。请先处理本地改动。"
fi

say "获取最新正式版本"
git -C "$LIBRETV_INSTALL_DIR" fetch origin --tags --prune
LATEST_TAG="$(latest_release_tag)"
[ -n "$LATEST_TAG" ] || die "无法读取 GitHub 最新 Release"
git -C "$LIBRETV_INSTALL_DIR" checkout --detach "$LATEST_TAG"
APP_VERSION="$("$NODE_BIN" -p "require('$LIBRETV_INSTALL_DIR/package.json').version")"
echo "部署版本: $APP_VERSION ($LATEST_TAG)"

say "写入服务端配置"
if [ ! -f "$LIBRETV_INSTALL_DIR/.env.local" ] || [ "${LIBRETV_FORCE_CONFIG:-0}" = "1" ]; then
  SOURCES_JSON="$(jq -c . "$CONFIG_DIR/default-sources.json")"
  LIVE_JSON="$(jq -c . "$CONFIG_DIR/default-live-sources.json")"
  printf '%s' "$SOURCES_JSON$LIVE_JSON" | grep -q "'" && die "源配置不能包含单引号"
  umask 077
  cat > "$LIBRETV_INSTALL_DIR/.env.local" <<EOF
PASSWORD=$LIBRETV_PASSWORD
COOKIE_SECURE=false
LIVE_ALLOW_PRIVATE=1
DEFAULT_SOURCES='$SOURCES_JSON'
DEFAULT_LIVE_SOURCES='$LIVE_JSON'
EOF
  chmod 600 "$LIBRETV_INSTALL_DIR/.env.local"
else
  echo "保留现有配置: $LIBRETV_INSTALL_DIR/.env.local"
fi

say "安装依赖"
(cd "$LIBRETV_INSTALL_DIR" && run_npm "$NODE_BIN" ci --no-audit --no-fund)

say "构建生产版本"
(cd "$LIBRETV_INSTALL_DIR" && run_npm "$NODE_BIN" run build)

say "写入 LaunchAgent"
mkdir -p "$(dirname "$PLIST")"
cache_node_bin "$NODE_BIN"
NEXT_BIN="$LIBRETV_INSTALL_DIR/node_modules/next/dist/bin/next"
[ -x "$NEXT_BIN" ] || die "未找到 Next.js 启动文件: $NEXT_BIN"

escape_sed() {
  printf '%s' "$1" | sed 's/[&|]/\\&/g'
}

sed \
  -e "s|__LABEL__|$(escape_sed "$LIBRETV_LAUNCHD_LABEL")|g" \
  -e "s|__NODE_BIN__|$(escape_sed "$NODE_BIN")|g" \
  -e "s|__NEXT_BIN__|$(escape_sed "$NEXT_BIN")|g" \
  -e "s|__INSTALL_DIR__|$(escape_sed "$LIBRETV_INSTALL_DIR")|g" \
  -e "s|__PORT__|$(escape_sed "$LIBRETV_PORT")|g" \
  "$ROOT/launchd/com.jingshuai.libretv.plist.template" > "$PLIST"
plutil -lint "$PLIST" >/dev/null || die "LaunchAgent plist 校验失败"

say "启动服务"
launchctl bootout "gui/$UID_NUM/$LIBRETV_LAUNCHD_LABEL" 2>/dev/null || true
service_start || die "LaunchAgent 启动失败"

EXPECT_SOURCES="$(jq 'length' "$CONFIG_DIR/default-sources.json")"
EXPECT_LIVE="$(jq 'length' "$CONFIG_DIR/default-live-sources.json")"

say "验证服务、访问、登录、搜索和直播源"
if ! "$ROOT/scripts/health-check.sh" --expect-sources "$EXPECT_SOURCES" --expect-live "$EXPECT_LIVE" --expect-version "$APP_VERSION"; then
  echo '--- libretv.log ---'
  tail -30 "$LIBRETV_INSTALL_DIR/libretv.log" 2>/dev/null || true
  echo '--- libretv.err.log ---'
  tail -30 "$LIBRETV_INSTALL_DIR/libretv.err.log" 2>/dev/null || true
  die "部署健康检查失败"
fi

say "部署完成"
echo "版本: $APP_VERSION"
print_urls
echo "密码: 见 $LIBRETV_INSTALL_DIR/.env.local"
