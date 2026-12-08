#!/bin/bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib.sh"

EXPECT_SOURCES=""
EXPECT_LIVE=""
EXPECT_VERSION=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --expect-sources) EXPECT_SOURCES="$2"; shift 2 ;;
    --expect-live) EXPECT_LIVE="$2"; shift 2 ;;
    --expect-version) EXPECT_VERSION="$2"; shift 2 ;;
    *) die "未知参数: $1" ;;
  esac
done

[ -f "$LIBRETV_INSTALL_DIR/.env.local" ] || die "缺少配置文件: $LIBRETV_INSTALL_DIR/.env.local"

LAN_IP="$(lan_ip)"
[ -n "$LAN_IP" ] || die "未获取到局域网 IP"

wait_for_http "$BASE_URL/" || die "本机地址无法访问"
wait_for_http "http://$LAN_IP:$LIBRETV_PORT/" || die "局域网地址无法访问"

STATUS_JSON="$(curl -fsS --max-time 10 "$BASE_URL/api/status")"
SOURCES="$(printf '%s' "$STATUS_JSON" | jq -r '.defaultSources | length')"
LIVE="$(printf '%s' "$STATUS_JSON" | jq -r '.defaultLiveSources | length')"
VERSION="$(printf '%s' "$STATUS_JSON" | jq -r '.version')"

if [ -z "$EXPECT_SOURCES" ]; then EXPECT_SOURCES="$SOURCES"; fi
if [ -z "$EXPECT_LIVE" ]; then EXPECT_LIVE="$LIVE"; fi

[ "$SOURCES" = "$EXPECT_SOURCES" ] || die "点播源数量变化: 期望 $EXPECT_SOURCES，实际 $SOURCES"
[ "$LIVE" = "$EXPECT_LIVE" ] || die "直播源数量变化: 期望 $EXPECT_LIVE，实际 $LIVE"
if [ -n "$EXPECT_VERSION" ] && [ "$VERSION" != "$EXPECT_VERSION" ]; then
  die "版本不符: 期望 $EXPECT_VERSION，实际 $VERSION"
fi

PASSWORD="$(read_password)"
[ -n "$PASSWORD" ] || die "无法从 .env.local 读取 PASSWORD"

COOKIES="$(mktemp /tmp/libretv-health-cookies.XXXXXX)"
SEARCH_BODY="$(mktemp /tmp/libretv-health-search.XXXXXX)"

AUTH_JSON="$(curl -fsS --max-time 10 -c "$COOKIES" -H 'Content-Type: application/json' \
  -d "$(jq -cn --arg password "$PASSWORD" '{password:$password}')" \
  "$BASE_URL/api/auth")"
[ "$(printf '%s' "$AUTH_JSON" | jq -r '.success')" = "true" ] || die "登录验证失败"

printf '%s' "$STATUS_JSON" \
  | jq -c '{wd:"流浪地球",filterAdult:true,sources:(.defaultSources[0:7])}' > "$SEARCH_BODY"
SEARCH_JSON="$(curl -fsS --max-time 35 -b "$COOKIES" -H 'Content-Type: application/json' \
  --data-binary @"$SEARCH_BODY" "$BASE_URL/api/search")"
SEARCH_TOTAL="$(printf '%s' "$SEARCH_JSON" | jq -r '.list | length')"
[ "$SEARCH_TOTAL" -gt 0 ] || die "点播搜索无结果"

LIVE_URL="$(printf '%s' "$STATUS_JSON" | jq -r '.defaultLiveSources[0].url')"
LIVE_JSON="$(curl -fsS --max-time 25 -b "$COOKIES" --get \
  --data-urlencode "url=$LIVE_URL" "$BASE_URL/api/live/playlist")"
CHANNELS="$(printf '%s' "$LIVE_JSON" | jq -r '.channels | length')"
[ "$CHANNELS" -gt 0 ] || die "直播列表无频道"

echo "健康检查通过：版本=${VERSION}，点播源=${SOURCES}，直播源=${LIVE}，搜索结果=${SEARCH_TOTAL}，直播频道=${CHANNELS}"
