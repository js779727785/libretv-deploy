# LibreTV 本地部署与自动更新

这是一套可移植的 macOS 部署仓库，用于把 [LibreSpark/LibreTV](https://github.com/LibreSpark/LibreTV) 部署到本机，并带有固定端口、局域网访问、LaunchAgent 常驻、点播/直播源配置、健康检查和自动回滚更新能力。

## 当前部署目标

- 程序目录：`$HOME/LibreTV`
- 访问端口：`1111`
- 监听地址：`0.0.0.0:1111`
- LaunchAgent：`$HOME/Library/LaunchAgents/com.jingshuai.libretv.plist`
- 默认密码：`1234`
- 点播源：`44` 个
- 直播源：`9` 个

实际地址以本机网络为准：

```bash
./scripts/url.sh
```

通常会得到：

```text
本机地址: http://127.0.0.1:1111
局域网地址: http://<当前IP>:1111
稳定地址: http://<当前主机名>.local:1111
```

## 新电脑一键部署

### 1. 安装前置依赖

macOS 需要 Git、Node.js 18+、npm、jq、curl。推荐使用 Homebrew：

```bash
brew install node jq git
```

Node 怎么选取决于运行模式：默认沿用本机 Node（方式1），只有出现"本机能打开、`<IP>:1111` 打不开"的机器才切到方式2（固定 Node 22.20.0）。详见下文"Node 运行模式"。

### 2. 拉取本部署仓库

```bash
git clone git@github.com:js779727785/libretv-deploy.git
cd libretv-deploy
```

### 3. 执行部署

```bash
./deploy.sh
```

部署脚本会自动：

1. 克隆或校验收到的 LibreTV 上游仓库；
2. 切换到 GitHub 最新正式 Release；
3. 选择受支持的 Node 运行时（20-24，缺失时自动安装）；
4. 写入点播源和直播源配置；
5. 安装依赖并构建；
6. 生成 LaunchAgent 并监听 `0.0.0.0:1111`；
7. 验证本机访问、局域网访问、登录、真实搜索和直播列表；
8. 任何一项失败都会输出日志并停止。

如需修改目录、端口或密码：

```bash
cp config/deploy.env.example config/deploy.env
# 编辑 config/deploy.env 后重新执行
./deploy.sh
```

如果已经存在 `$HOME/LibreTV/.env.local`，部署脚本默认保留它。需要强制用本仓库配置覆盖：

```bash
LIBRETV_FORCE_CONFIG=1 ./deploy.sh
```

## 常用命令

在部署仓库目录执行：

```bash
# 启动
./scripts/start.sh

# 停止
./scripts/stop.sh

# 重启
./scripts/restart.sh

# 查看状态、端口、HTTP 和源数量
./scripts/status.sh

# 只打印当前访问地址
./scripts/url.sh

# 完整健康检查
./scripts/health-check.sh --expect-sources 44 --expect-live 9

# 检查是否有新版本，不更新
./scripts/update.sh --check

# 更新到最新正式 Release；失败自动回滚
./scripts/update.sh

# 删除 LaunchAgent（保留程序和配置）
./scripts/uninstall.sh
```

### 直接使用 launchctl

如果不想通过脚本，也可以直接执行：

```bash
# 启动
launchctl bootstrap gui/$(id -u) "$HOME/Library/LaunchAgents/com.jingshuai.libretv.plist"
launchctl kickstart -k gui/$(id -u)/com.jingshuai.libretv

# 停止
launchctl bootout gui/$(id -u)/com.jingshuai.libretv

# 重启
launchctl kickstart -k gui/$(id -u)/com.jingshuai.libretv

# 查看进程
launchctl print gui/$(id -u)/com.jingshuai.libretv | grep -E 'state =|pid ='

# 查看端口
lsof -nP -iTCP:1111 -sTCP:LISTEN

# 查看日志
tail -f "$HOME/LibreTV/libretv.log"
tail -f "$HOME/LibreTV/libretv.err.log"
```

## 更新规则

`./scripts/update.sh` 只跟随 GitHub 的正式 Release，不跟随未发布的 `main` 提交。

更新前会检查：

- 当前服务可访问；
- 点播源和直播源数量正常；
- 登录、真实搜索、直播列表解析正常；
- 代码仓库没有未提交改动。

更新后会再次执行相同检查，并额外校验版本号和源数量没有变化。任何一步失败都会：

1. 切回更新前的提交；
2. 重新安装依赖和构建；
3. 重新启动旧版本；
4. 再跑一遍健康检查。

成功时输出类似：

```text
RESULT=UPDATED FROM=2.24.3 TO=2.25.0 ...
```

最近一次成功更新记录在：

```text
state/last-update.json
```

## Node 运行模式（按机器区分）

两台电脑各自的 Node 情况可能不同，所以模式写在 `config/deploy.env`（不入库，互不影响）：

| 模式 | 使用的 Node | 适用场景 |
| --- | --- | --- |
| `system`（默认） | 本机 `PATH` 里的 `node`（要求 >= 18） | 部署后 `localhost` 和 `<IP>:1111` 都能访问的电脑 |
| `managed` | 受管 Node `22.20.0`，缺失时自动下载到 `~/.local/libretv-node` | 只有 `localhost` 能开、`<IP>:1111` 打不开的电脑 |

`system` 模式保持和最初版本完全一致的取 Node 方式；`managed` 模式是排查手段，不是默认。

切换命令：

```bash
./scripts/node-mode.sh managed   # 方式2：切到 Node 22.20.0
./scripts/node-mode.sh system    # 方式1：回到本机 Node
```

脚本会写入 `config/deploy.env`、重写 LaunchAgent 的 Node 路径、重启服务，并现场验证局域网地址。

查看当前模式和服务实际用的 Node：

```bash
./scripts/status.sh     # 看 "=== Node 运行时 ===" 一段
```

为什么需要方式2：Node 25 及以上在 macOS 上会接受局域网连接后立即断开，TCP 能握手但没有任何 HTTP 响应，表现就是 `127.0.0.1:1111` 正常、`192.168.x.x:1111` 空响应。方式1 若检测到本机 Node > 24，部署时会打印一行提示，但不会阻止部署，行为与以前一致。

## 配置文件

- 点播源：`config/default-sources.json`
- 直播源：`config/default-live-sources.json`
- 本机覆盖配置：`config/deploy.env`（不提交）
- 运行时配置：`$HOME/LibreTV/.env.local`（不提交）

更新 LibreTV 不会覆盖 `$HOME/LibreTV/.env.local`，因此点播/直播源和密码会保留。

## WiFi / IP 变化

服务绑定 `0.0.0.0:1111`，换 WiFi 或 IP 变化后不需要重启服务。使用新的 `IP:1111` 即可访问。

推荐使用稳定地址：

```text
http://<本机 LocalHostName>.local:1111
```

运行 `./scripts/url.sh` 可以查看当前地址。

如果希望 IP 永远不变，在路由器中为这台 Mac 做 DHCP 地址保留。若路由器开启访客网络或 AP 隔离，同一 WiFi 下的设备也可能互相访问不了。

如果只是 `127.0.0.1` 能开、`<IP>:1111` 打不开，先看 `./scripts/status.sh` 里的 Node 版本；确认是 Node 25+ 就执行 `./scripts/node-mode.sh managed`，其余情况再查防火墙和 AP 隔离。

## 休眠注意事项

- 锁屏或显示器黑屏：服务继续运行。
- 系统睡眠：网络和服务暂停。
- 长期使用建议接电源并保持盖子打开；当前机器插电时系统睡眠已关闭。

## 安全说明

- 默认密码 `1234` 仅适合可信局域网。
- 不要把 `$HOME/LibreTV/.env.local`、`config/deploy.env` 或 GitHub Token 提交到仓库。
- 如需公网访问，建议使用 Tailscale、ZeroTier 或带认证的反向代理，不建议直接做端口转发。
