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
