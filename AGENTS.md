# LibreTV 部署仓库说明

当用户要求“按这个部署”时：

1. 先阅读 `README.md`。
2. 检查前置依赖，然后执行 `./deploy.sh`。
3. 部署后必须运行 `./scripts/health-check.sh`，确认本机、局域网、登录、点播搜索和直播源都正常。
4. 向用户报告版本、访问地址、源数量和健康检查结果。

当用户要求“更新 LibreTV”时：

1. 先运行 `./scripts/update.sh --check`。
2. 没有新版本则直接报告当前版本。
3. 有新版本则运行 `./scripts/update.sh`。
4. 成功后报告 `旧版本 → 新版本`、提交和访问地址。
5. 如果更新失败或健康检查失败，确认已回滚到旧版本并报告具体失败原因。

不要修改 `config/default-sources.json` 或 `config/default-live-sources.json`，除非用户明确要求。

## 硬约束

- **Node 运行模式分两种，默认 `system`**：`system` 沿用本机 `PATH` 里的 `node`（>=18），与原版行为一致；`managed` 固定受管 Node `22.20.0`，只用于"127.0.0.1 能访问、`<IP>:1111` 不能访问"的机器（Node 25+ 在 macOS 上接受连接后立即断开）。模式写在 `config/deploy.env`（不入库），按机器独立，不要在代码里写死成 managed。
- **不要用裸 `node` / `npm` 调用 LibreTV**：脚本一律通过 `scripts/lib.sh` 的 `resolve_node_bin` 取 `$NODE_BIN`，npm 用 `run_npm "$NODE_BIN" ...`，读 package.json 等用 `"$NODE_BIN" -p ...`，避免部署与重启用不同的 Node。
- 排查"本机能访问、IP 不能访问"时，顺序是：`./scripts/status.sh` 的 `=== Node 运行时 ===` → 若为 Node 25+ 执行 `./scripts/node-mode.sh managed` → 再查防火墙/AP 隔离。不要先怀疑端口绑定或 `0.0.0.0`。
- 健康检查必须覆盖局域网 IP（`http://<LAN_IP>:<端口>/`），只测 `127.0.0.1` 不算通过。
