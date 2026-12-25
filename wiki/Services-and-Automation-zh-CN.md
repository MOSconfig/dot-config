# 服务与自动化

[English](Services-and-Automation.md) | 简体中文

`install.sh` 会设置工具、本机服务、共享 MCP 数据、WakaTime 和清理任务。

Copilot 使用内置 GitHub 集成；Claude 使用已认证的 `gh`。不需要额外的 GitHub MCP 条目或 PAT。共享 MCP 数据和本机秘密边界请看[仓库操作](Repository-Operations-zh-CN.md)。

## 新 Mac 设置

在 macOS 上，安装器可以添加：

- Homebrew
- 原生 tmux 和 RMUX
- Homebrew cask 中的 Claude Code
- npm 中的 Copilot CLI 和 copilot-relay
- oh-my-zsh
- `eza`、`jq`、`neovim` 和 autojump 等 shell 工具
- Nerd Font 符号与 Noto Color Emoji
- [Rec Mountain Fonts](https://github.com/D0n9X1n/rec-mountain-fonts) release 中的 Rec Mono St.Helens、Rec Sans Mt.Baker 与 Rec Serif Mt.Adams；安装器会移除已停用的 `font-recursive` cask 与 `RecMonoBaker-*` 字体
- SonicTerm、RMUX、原生 tmux 和 eza 的固定 Apollo theme releases
- Claude、两个状态栏和 shell prompt 的本机 Apollo adapters

Claude Code 需要 v2.1.217 或更高版本。`theme.yml` 需要 eza v0.23.5 或更高版本。

使用这些开关跳过慢的设置工作：

```sh
SKIP_BREW=1 ./install.sh
SKIP_NPM_GLOBALS=1 ./install.sh
SKIP_OH_MY_ZSH=1 ./install.sh
```

安装日志在 `~/Library/Logs/dot-configs-install.log`。

## Apollo release bundle

`scripts/apollo-releases.tsv` 固定精确的上游 release tag。安装器按仓库、tag 和 artifact 缓存每次下载，并记录下载时的 SHA-256；只在文件仍与记录一致时复用，在一个由 release lock 和 adapter code 派生的 bundle hash 下构建全部文件，并且只在完整 set 通过检查后切换 `current` symlink。第二次安装会直接使用已有 bundle，不下载或重写。每次安装只保留生效的 set 和 lock 中的已缓存 release；旧 set 和旧下载会被删除。

第一次安装需要网络。只要固定 blobs 仍位于 `~/.local/share/dot-configs/apollo/`，以后就能离线安装。下载失败，或本机缓存文件被改动且无法重新下载时，旧 bundle 保持生效。请看 [Apollo 主题](Apollo-Theme-zh-CN.md)。

## 复用器生命周期

原生 tmux 和 RMUX 使用独立的服务器、助手和状态。两者共享 Apollo 主题及状态栏样式，不共享运行中的会话。

`tt`/`tr` 通过分离的引导进程创建原生 tmux 服务器，并在连接前验证父 PID 为 1。已有服务器直接复用，不重启，也不强制更换父进程。SonicTerm 只拥有连接客户端。关闭标签页或退出 SonicTerm 后，服务器和窗格继续运行，不需要先执行 `ts`。`td` 用于主动删除会话。服务器崩溃或系统重启仍会丢失运行中的进程。

原生 tmux 使用 `~/.local/state/tmux-store/<socket-hash>/`。助手在 tmux 外使用默认 socket，在原生 tmux 内使用当前 socket。RMUX 保留已有状态和配套客户端/守护进程。原生 `tmux-store` 引用兼容的 Homebrew 可执行文件，不搬移二进制，也不能保证任意 Homebrew 清理操作都会保留全部依赖。

`ts` 保存所选原生 socket 的全部会话，包括已分离会话。遇到未知或不匹配的二进制、不稳定或无效快照、预检失败时会拒绝继续。停止服务器前必须交互式输入 `yes`。恢复仅用新 shell 重建保存的名称、目录、布局、尺寸和活动选择，不重放进程，不恢复历史，也不自动保存。

安装不会重载或停止运行中的 tmux 或 RMUX 服务器。永远不要自动运行 `ts` 或 `rs`。手动升级和重载步骤见 [Tmux](Tmux-zh-CN.md) 和 [RMUX](RMUX-zh-CN.md)。

## copilot-relay

Relay 监听：

```text
http://127.0.0.1:4142
```

受管配置是 `config/copilot-relay/config.yaml`。它安装为 `~/.copilot-relay/config.yaml`。

重要值：

```yaml
models:
  - claude-opus-5.6
  - gpt-6.3-astra
  - gemini-4-neon
  - mai-code-2.1
logRetentionDays: 1
thinkEffort: high
upstreamTimeoutSeconds: 900
claudeUpstreamApi: auto
captureFailures: true
```

`models:` 是 copilot-relay 的有序允许列表。上游 ID 不带 `[1m]`。请求未列出的 ID 会返回 HTTP 400。设置、预检、Claude 启动和 Opus 默认使用 Claude Opus 5.6。Fable 使用 GPT-6.3 Astra，Sonnet 使用 Gemini 4 Neon，Haiku 和 small-fast 使用 MAI Code 2.1（`mai-code-2.1`，抢先体验）。WebSearch 后端为空时使用第一个兼容的模型。完整 ID 见 [Claude Code](Claude-Code-zh-CN.md)。

`captureFailures: true` 将失败和结果未定的原始正文私下保存在 `~/.copilot-relay/failures`。成功正文也会临时写入，然后删除，不做安全擦除。正文可能含有秘密，切勿提交。设为 `false` 可停用这些捕获，但不会停用 debug 捕获。

`youngGenerationMiB: 4` 设置 V8 两个新生代半空间各自的大小（MiB）。值越小，内存占用越少，垃圾回收略多；`0` 保留 Node 自己的大小。这是 relay 自己的默认值，由 copilot-relay 写入，重启后生效。

`claudeUpstreamApi: auto` 是 relay 自带的默认值。模型目录列出 Copilot 原生 Messages API（`/v1/messages`）时，Claude 请求走这条路由；Claude Opus 5.6 目前就是这样。如果目录不再列出它，relay 改用目录仍列出的转换路由（`/chat/completions` 或 `/responses`）；两者都没有时，请求失败。`messages` 会固定使用原生路由，`chat-completions` 会固定使用转换后的 Chat 路由。

原生路由的缓存效果更好。2026-12-18，同一组 Claude Code 工作在 Claude Opus 5.5 上：Messages 有 88.88% 的提示 token 来自缓存（warm 为 92.71%），Chat 为 85.49%（warm 为 89.37%）。同一会话内的后续调用，两条路由都命中 97–99%。差别在于新会话：在另一个文件夹中，它的第一次调用在 Messages 上复用了 69%，在 Chat 上为 0%。Messages 还会保留思考内容的签名。

在 Chat 路由上开始的 Opus 对话带有未签名的思考内容。恢复这类对话时，Copilot 会以 `Invalid signature in thinking block` 拒绝这些思考内容。随后 Claude Code 丢弃旧的思考内容，重试并继续。每次恢复会有两个失败的请求。使用过 WebSearch 的 Chat 时期对话则完全无法继续：原生路由会以 HTTP 400 拒绝其中的搜索历史，重试也无济于事。请开始新对话，或暂时改回 `chat-completions` 来完成它。新对话不受影响。

查看路由和命中率：

```sh
copilot-relay cache --model opus
copilot-relay cache --model opus --since 2h
copilot-relay cache --model opus --hourly
```

报告会为时间窗口内出现过的每条路由各列一行，默认窗口为 24 小时。切换前的调用会留在原来的行里，直到过期；因此请用 `--since` 指定切换之后的时间，只看新的调用。新的 Opus 调用应落在 `/v1/messages` 这一行。Relay 在启动时读取模型目录，因此如果新调用落在 `/chat/completions`，请重启 relay 一次。如果在 20 次或更多调用中，`/v1/messages` 这一行的 WARM 一直低于约 89%（同一测试中 Chat 的命中率），请把 `claudeUpstreamApi` 改回 `chat-completions`。该键会热重载。

在 zsh 中，Tab 可补全 copilot-relay 的命令、参数和已配置模型；请看 [SonicTerm 与 Shell](SonicTerm-and-Shell-zh-CN.md)。`install.sh`（以及 `uu`）会把 relay 保持在 npm 最新版本。

不再使用 Codex；它的 provider 块标记为由 `copilot-relay setup` 写入。`setup` 也会写入链接的 Claude 选择器行和 `COPILOT_RELAY_MANAGED_DESCRIPTIONS`，请提交它写入的内容。Relay 的 `thinkEffort` 回退值为 `high`；Claude 的启动器（默认；`DOT_CONFIGS_CLAUDE_EFFORT` 可覆盖）和状态栏回退值使用 `high`，保存的 `modelSettings` 使用 `high`；客户端显式指定的 effort 仍优先。Copilot CLI 和 `gg` 保留独立的 Astra/`xhigh` 默认值。模型路由和 relay effort 会热重载，无需重启；已有 shell 需要重新加载 Claude 启动器或打开新 shell。`upstreamTimeoutSeconds: 900` 允许单个 Claude 请求的上游 Copilot 调用最多等待十五分钟。

登录一次：

```sh
npx copilot-relay auth
./install.sh
```

认证和日志保留在本机 `~/.copilot-relay/` 中。

### Claude app

Claude app（第三方模式，`~/Library/Application Support/Claude-3p/`）把 relay 用作网关，关闭模型发现，并按 ID 列出 `models:` 中兼容的模型。copilot-relay 0.9.1 已停用旧的 `claude-sonnet-relay` 和 `claude-opus-relay` 路由：请求它们会失败，并提示重新运行 setup。修改 `models:` 后请重新执行下面的步骤。

这份配置不在本仓库中跟踪：它包含网关密钥和按机器生成的文件名。请改用 relay 的设置来恢复：

```sh
copilot-relay setup claude-code-app
```

这条命令只会写出一个私有导入文件并打印其路径。在 Claude app 中选择 **Import configuration**，选中该文件，然后点 **Apply Changes** 和 **Relaunch now**。导入后删除该文件：它包含网关密钥。

## launchd 文件

`config/launchd/` 下的文件是模板。它们不是符号链接。

安装器会替换：

```text
__HOME__      为用户目录路径
__REPO_ROOT__ 为仓库路径
```

它把结果写到 `~/Library/LaunchAgents/`，然后为 `gui/<uid>` 运行 `bootout` 和 `bootstrap`。

不要编辑渲染文件。下一次安装会替换它们。

### 易读启动名称

启动器使用易读名称改善 macOS 后台项目归属显示；不会重命名运行中的进程，也不改变任务标签、计划、参数或恢复行为：

| 任务标签 | 启动器名称 |
|---|---|
| `com.d0n9x1n.copilot-relay` | Copilot Relay |
| `com.d0n9x1n.copilot-relay-healthcheck` | Copilot Relay Health Check |
| `com.d0n9x1n.npm-cache-clean` | Weekly npm Cache Cleanup |

三个名称均已在后台任务管理（BTM）中验证。BTM 可以根据文件变更刷新名称，而 launchd 仍保留运行中任务的旧定义；这是两个独立状态。Relay 已加载的定义会在后续重新注册时更新，无需为了改名立即重启。用 `sfltool dumpbtm` 验证归属显示，不要仅凭文件名判断，也不要重置 BTM 来刷新名称。启动器链接依赖仓库保持在安装路径；移动仓库后需重新运行安装器。

## Relay 服务

`com.d0n9x1n.copilot-relay` 在登录时启动 relay。Crash 后会再次启动，间隔至少十秒。

它使用 `ProcessType: Interactive`，这是用户 agent 能请求的最高优先级。它的 CPU 和 I/O 限制与应用相同。使用 `Background` 时，macOS 以最低优先级运行 relay，Mac 繁忙时 relay 可能停顿数秒。

检查它：

```sh
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay"
launchctl kickstart -k "gui/$(id -u)/com.d0n9x1n.copilot-relay"
```

使用这些 launchd 命令，不要再启动一个 `copilot-relay start` 或 `copilot-relay restart` 进程。两个实例会争用 4142 端口，导致 `EADDRINUSE`。

`uu`（以及 `./install.sh`）总是重启 relay。也可以用它清理手动启动的 relay：

1. 写入维护标记，让 watchdog 不做任何操作。
2. 卸载 launchd 任务。如果五秒后任务仍在加载状态，就停止并报告 `failed (unload)`。
3. 运行 `copilot-relay stop`。它会停止所有 relay 实例，无论是受管的还是手动启动的。
4. 如果 4142 端口仍被占用，就停止并报告 `failed (port occupied)`。它绝不终止非 relay 进程。
5. 加载一次任务，并最多等待 20 秒让 `/healthz` 就绪。只有 launchd 进程持有该端口时才报告 `healthy`。
6. 删除维护标记。标记也会在 120 秒后过期，所以中断的运行不会让 watchdog 一直暂停。

如果 `copilot-relay stop` 失败，只要端口空闲，安装器仍会启动受管 relay，并报告 `failed (stop)`。缺少 `~/.copilot-relay/github_token` 时，它会卸载任务并提示你运行认证。这种情况下它不会停止手动启动的 relay。

检查端口：

```sh
lsof -nP -iTCP:4142 -sTCP:LISTEN
```

日志：

```text
~/Library/Logs/copilot-relay.out.log
~/Library/Logs/copilot-relay.err.log
~/.copilot-relay/logs/copilot-relay.YYYY-MM-DD.log
```

受管设置 `logRetentionDays: 1` 只保留本地当前自然日的 relay 日志。Relay 在应用配置和日常清理时删除更早的日志。同一设置也控制 `~/.copilot-relay/captures/` 和 `~/.copilot-relay/failures/` 下符合清理条件的捕获。它不会轮转 `~/Library/Logs/` 下的 launchd 日志。

## Relay 健康检查

`com.d0n9x1n.copilot-relay-healthcheck` 在加载时运行，以后每 15 秒运行一次。

它使用 `ProcessType: Standard`。延后执行的 `Background` 优先级可能使原生检查超过其短期限。

可执行入口是 `~/.local/libexec/Copilot Relay Health Check`，它链接到 `scripts/launchd/` 中受版本控制的启动器。启动器用 `/bin/bash` 执行健康检查脚本并替换自身进程。易读文件名用于 macOS 后台项目归属显示，不改变运行中的进程名称，后者仍是 Bash。安装后用 `sfltool dumpbtm` 验证当前 macOS 版本显示的名称；不要通过重置后台项目数据库来刷新名称。

它有两个检查：

1. 每次运行都执行 `GET /healthz`，超时为五秒。只有完整收到响应时，200 才算健康。确认监听进程属于准确的 launchd 任务。受管进程连续三次运行都失败时，按 PID 停止它：先发 TERM，五秒后如果仍是同一进程再发 KILL。launchd `KeepAlive` 会启动下一个进程。每次发信号前，watchdog 都会重新检查 PID、启动时间和端口归属，因此绝不会向替代进程发信号。
2. 每 900 秒执行 `copilot-relay status --deep --json`，超时为 45 秒。这会通过 Copilot 发送真实请求。诊断期间，每十秒继续检查本地健康状态。每次诊断结束，包括成功结束，都会再次检查本地状态。

`/healthz` 返回 200 只表示有 socket 在监听，不证明它属于 launchd。其他进程或归属未知的监听进程会保持运行；watchdog 不会启动与它竞争的 relay。Deep check 还会检查认证和上游访问。

relay 变慢不等于挂起。一次失败的运行只记录 `slow: local health 000 (1/3); waiting`，不做其他操作。同一进程连续第三次运行失败，并且再探测一次也失败时，才开始恢复。收到 200 会清零计数。新进程重新计数。某次运行开始时，距离上次记录失败超过 60 秒（例如睡眠后），也会重新计数。无法完成检查的运行，或被 `uu` 暂停的运行，保持计数不变。`COPILOT_RELAY_HEALTH_FAILURES` 设置次数；不是最多四位的正整数时按 3 处理。

使用受管默认值、Mac 保持唤醒且系统正常调度时，挂起的受管 relay 大约在一分钟内开始恢复。原生状态检查的期限为五秒。Watchdog 恢复后不等待启动完成。睡眠、系统调度延迟、其他监听进程或上游不可用，可能使该时限或就绪目标无法达到；这不是硬实时保证。进程崩溃继续使用 launchd 原有的十秒重试节流。

受管进程已持有 4142 端口，但 `/healthz` 一直失败时，就是挂起，因为端口打开后 `/healthz` 是静态处理。它会在同样连续三次运行失败后，以同样方式恢复。

尚未打开端口的进程仍在执行上游 preflight。它可以使用 relay 自己的 preflight 预算再加 120 秒：`~/.copilot-relay/config.yaml` 中的 `upstreamTimeoutSeconds`（受管配置为 900），即 1020 秒。超过该期限后，每次失败的运行都计入同样的三次限制。`upstreamTimeoutSeconds: 0` 会关闭此期限。进程年龄来自 `ps` 启动时间，因此睡眠时间也计入。观察到启动未就绪满 30 秒后，watchdog 只警告一次。宽限时间不会随每次重试重置。存活进程保留的上次退出状态，不会被当作新的失败。

`uu` 重启 relay 期间，维护标记会让 watchdog 不做任何操作。Watchdog 在启动 relay 或发信号之前，会再次检查该标记。

### 失败通知

Watchdog 会在启动失败、启动缓慢、监听冲突、检查失败或已请求恢复时发送原生 **Copilot Relay** 通知。消息使用固定文本，绝不包含原始日志、token、提示词或上游响应体。

检查失败是指 `launchctl`、`lsof` 或 `ps` 出错，或超过五秒期限。日志会写明是哪个命令。如果 `/healthz` 仍返回 200，watchdog 只记录日志；连续 20 次运行都失败（至少五分钟）后才发送一次通知。一次成功的检查，或超过 60 秒的间隔，会清零计数。如果 `/healthz` 也失败，则立即通知。

私有事件标记会在崩溃循环中抑制重复横幅。只有验证过的受管 HTTP 200 才会清除标记。通知投递的期限为两秒，并且在恢复决定之后进行，因此不会延迟重启。投递错误写入健康日志。macOS 可能将这些横幅归属到 **脚本编辑器**；如果没有出现横幅，在 **系统设置 > 通知** 中允许它发送通知。

Deep 结果：

| 退出码 | 含义 | 操作 |
|---|---|---|
| `0` | Relay 正常 | 不做事 |
| `1` | 探针报告 Relay 没有运行 | 重新检查本地健康状态；HTTP 200 时保持运行 |
| `2` | 健康探针或上游探针失败 | 重新检查本地健康状态；HTTP 200 时保持运行 |
| `124` | 诊断超时 | 只停止诊断进程；重新检查本地健康状态 |
| 其他非零值 | 诊断失败 | 重新检查本地健康状态；HTTP 200 时保持运行 |

即使连续失败，deep check 也不会重启本地健康的 relay。恢复必须同时满足新的本地检查失败和受管归属验证通过。探针运行前会写入时间戳，因此失败不会导致每个 watchdog 周期都发送付费请求。Deep probe 期间本地健康状态失败时，只停止该诊断进程；恢复仍执行相同的安全检查。下次 deep probe 等待正常间隔。

失败日志只记录退出码、新的本地状态，以及同一次 JSON 探针中白名单允许的布尔值、有界耗时和 HTTP 状态码。原始详情、凭证、路径、提示词和 stderr 不会复制到 watchdog 日志。JSON 缺失或无效时记录 `diagnostic=unavailable`，不改变恢复决定。不把退出码 `2` 直接当作认证过期；应检查上游可用性，仅在需要时重新认证。

可以用下面的变量调整 deep check：

```text
COPILOT_RELAY_DEEP_INTERVAL
COPILOT_RELAY_DEEP_MAX_TIME
```

把 interval 设为 0 可关闭 deep check。

健康日志和状态：

```text
~/Library/Logs/copilot-relay-healthcheck.log
~/Library/Caches/copilot-relay-healthcheck.deep
~/Library/Caches/copilot-relay-healthcheck.ready
~/Library/Caches/copilot-relay-healthcheck.starting
~/Library/Caches/copilot-relay-healthcheck.failed
~/Library/Caches/copilot-relay-healthcheck.blind
~/Library/Caches/copilot-relay-healthcheck.maintenance
```

## npm cache 清理

`com.d0n9x1n.npm-cache-clean` 每周日 03:17 运行。安装时不会运行。

它会：

- 运行 `npm cache clean --force`；
- 按文件夹修改时间删除超过 14 天的 `~/.npm/_npx` 副本；
- 保留 `~/Library/Caches/ms-playwright` 中的 Playwright 浏览器。

现在运行：

```sh
launchctl kickstart -k "gui/$(id -u)/com.d0n9x1n.npm-cache-clean"
```

主日志是 `~/Library/Logs/npm-cache-clean.log`。脚本最多保留 500 行。

## 第三方启动项目名称

`startup-item-names` 是一次性审查工具，不是服务。默认只读预览；只有显式指定用户范围的应用或回滚才会写入覆盖层：

```sh
startup-item-names
startup-item-names --apply
startup-item-names --rollback
```

应用和回滚仅限用户范围；工具拒绝以 root 身份执行这两种操作。经审查的 V2rayU 映射为：

| 任务标签 | 易读名称 |
|---|---|
| `yanue.v2rayu.v2ray-core` | V2rayU V2Ray Proxy Core (Legacy) |
| `yanue.v2rayu.xray-core` | V2rayU Xray Proxy Core |
| `yanue.v2rayu.sing-box` | V2rayU sing-box Proxy Core |
| `yanue.v2rayu.tun-helper`（系统） | V2rayU TUN Network Helper — 单独管理员设置 |

三个用户核心保留 `~/.V2rayU` 工作目录。系统 TUN 名称已在单独授权后验证：固定目标启动器安装在 `/Library/PrivilegedHelperTools/` 下并归 root 所有，用户覆盖工具不管理它。验证只执行二进制的 `version` 命令，没有启动 TUN。配置仍缺失，完整 TUN 功能未测试；不得为了调整名称而启用或启动它。已加载的定义可能在重新注册前仍保留旧可执行路径，V2rayU 更新也可能恢复旧设置。

只有合法应用与辅助程序的 TeamID 匹配时，才关联 Adobe、Charles、AutoUpdate、iStat 安装器和 Steam 等已签名应用。系统范围的更改需单独由管理员审查，并使用 macOS 内置工具应用；不要提权运行此用户管理工具。

应用和回滚保留原有的阻止/允许状态。工具不会重新加载服务、重置后台项目数据库或编辑已签名的应用包。备份仅保存在本机 `~/.local/state/dot-configs/startup-names/`，永远不进入仓库。第三方更新可能恢复旧名称，重新应用前必须再次审查；遇到冲突会拒绝操作，而不是静默覆盖。用 `sfltool dumpbtm` 验证实际归属显示；覆盖层不保证显示立即改变。

并非所有详细名称都应修改：iStat daemon 和 TeamViewer 辅助程序已经有清晰的应用分组归属。Teams agent、CleanerOne 的 `TCLoginItemHelper` 以及 Quick Look/Spotlight 扩展使用第三方内部的已签名名称。应解释这些名称的用途，而不是覆盖它们。

## MCP 合并

`config/mcp/mcp-shared.json` 只包含安全共享项目。

安装器把它们合并到本机 Copilot MCP 数据，然后把 server map 导入 `~/.claude.json`。server map 已一致时，它不修改 `~/.claude.json`。它从不创建备份，并会删除旧的 `~/.claude.json.bak.<数字>` 副本。

可选 MCP server 的 key 和 token 保留在本机 `~/.config/github-copilot/mcp.json`。永远不要放进共享文件。

## 浏览器生命周期

`scripts/browser/lightpanda-mcp.py` 安装为 `~/.local/bin/lightpanda-mcp`。它监管 `~/.local/share/dot-configs/lightpanda/current` 下固定版本的 MCP 和 Lightpanda。安装需要 Node.js、npm、Python 3 和 curl。第二次安装复用已校验的组合，不再下载。安装锁防止并发启用；已有锁会留给其所有者，不会自动删除。安装失败不会启用新组合；旧版本和共享浏览器缓存会保留，因为其他客户端可能仍在使用。

监管程序只在浏览器调用时启动 Lightpanda。`browser_close` 在返回前停止自己拥有的浏览器并清理自动输出文件。Claude 的 `Stop`、`StopFailure`、`SessionEnd`，以及 Copilot 的 `agentStop`、`sessionEnd`，通过私有本机控制 socket 请求相同清理。这些是主 agent hook，不是 subagent-stop hook。回合结束是清理边界，不代表整个任务成功。后续浏览器调用会重新启动，不保留 cookie 或页面状态。

Hook 按 PID 和启动时间匹配最近的客户端进程。归属未知时不做操作；嵌套客户端不会清理父客户端的浏览器。它把清理放入队列后立即返回，不等待耗时浏览器调用。已排队调用先完成；清理屏障后的调用使用新浏览器。不同 MCP 客户端不会清理彼此的状态。共享同一 MCP 客户端的 agent 仍共享它的浏览器。

空闲五分钟也会触发清理。单次工具调用的监管超时为 90 秒；空闲清理不会打断正在运行的调用。取消和超时会清空浏览器状态。EOF、终止信号、客户端退出或上游 MCP 崩溃会停止所属子进程并删除临时文件。SIGKILL 和断电可能绕过清理；这不保证安全擦除或崩溃后一定清理。不会全局终止进程或扫描删除共享缓存。

自动命名的快照和日志可丢弃。明确命名的输出按工作区解析，保留上游覆盖行为，并在清理后保留。临时输出链接在清理后失效。关闭浏览器前，把需要的下载或报告保存到临时输出目录之外。

安装后启动新的 Claude Code 或 Copilot 会话。已有 MCP 进程仍使用旧配置。安装器不会停止它们或其他浏览器。

## WakaTime

Copilot 使用官方 `wakatime/copilot-cli-wakatime` plugin。Claude 使用官方 `wakatime/claude-code-wakatime` plugin。

安装器从 `~/.wakatime.cfg` 读取 key。没有 key 且安装为交互模式时，它会要求输入两次，并且不会打印 key。

安装器也会删除旧 WakaTime 路径：

- 旧本机 WakaTime MCP runtime 和 entries；
- Homebrew `wakatime-cli`；
- 旧 `@geeknees/copilot-cli-wakatime` npm package。

## 验证

```sh
curl -fsS http://127.0.0.1:4142/healthz
copilot-relay status --deep; echo "exit=$?"
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay"
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay-healthcheck"
launchctl print "gui/$(id -u)/com.d0n9x1n.npm-cache-clean"
scripts/check.sh all
```

清单和安全链接请看[仓库操作](Repository-Operations-zh-CN.md)。
