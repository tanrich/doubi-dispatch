# 官方 CLI 登录与会话恢复

## 安装与登录

- 官方 npm 包是 `@bytedance/doubao-cli`。如果解析不到可执行文件且本次需要安装，使用[官方安装指南](https://www.doubao.com/work/docs/zh-cn/articles/247733152152-install-cli-agent.md)。与第三方同名命令并用时，优先解析已有官方安装或使用独立位置，明确可执行文件绝对路径。局部 npm 前缀本身未必隔离原生安装目录。
- `auth status --verify` 报未登录且用户要继续官方派活时，用同一个明确的可执行文件启动 `login --qr=png`。保持终端会话运行，把 `QR_IMAGE` 指向的本地临时 PNG 以内嵌图片展示给用户，由用户用手机豆包扫码确认。登录进程结束后再执行 `auth status --verify`，以实际验证结果为准。过期就等用户准备好再生成新码。
- 模型不可用时读 `model list --json` 的实际目录。用户指定模型时，替换模型或改变授权需按用户要求处理。审批、权限或文档访问失败时把真实阻塞返回给用户。

## 跟踪与回读

- 运行中优先继续读取已有终端会话。日志太多时可以用 `jq -c --unbuffered` 过滤 stdout 上的 `system/init`、`result` 事件，保留 stderr 和命令退出码用于诊断。在 Bash 或 Zsh 管道中启用 `pipefail`，避免解析器成功掩盖 CLI 失败。
- 如果终端已断开且拿到 `session_id`，用同一官方可执行文件和账户执行 `"$work_cli" --export "$session_id"`。输出本身是 `[{query,response}]` JSON，不加输出格式参数。按原提示词或可靠的任务标记唯一定位对应轮，有必要可以在任务时限内间隔回读。若同一提示词出现多次，用可靠的轮次证据消歧。
- 实测在收到会话 ID 后结束一个测试 CLI 进程，约 13 秒后通过 `--export` 取回同一轮结果，历史仍只有一轮。导出是只读历史，空回复意味着暂时没有可回读结果，非空回复也可能不完整。用本轮预期的完整答复、产物或其他明确证据确认完成。
- 拿不到会话 ID 或无法把历史回复和原轮可靠对应时，报告受理或完成状态不明。已有工具可能执行过，先核对状态和产物，再决定是否需要重发。
- `--resume "$session_id" -C "$workspace" -p "$new_prompt" --output-format stream-json` 是在原会话发新一轮。再次传入当前任务目录。恢复同一轮优先走 `--export`，避免用新消息代替回读。`--service-stop` 停的是后台服务，不能作为单轮取消命令。

其他选项以当前可执行文件的 `--help` 和[官方命令参考](https://www.doubao.com/work/docs/zh-cn/articles/376493082444-cli-commands)为准。
