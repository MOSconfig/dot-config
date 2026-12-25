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

启动器使用易读名称改善 macOS 后台项目归属显示；不会重命名运行中的进程，也不改变任务标签、计划或参数：

| 任务标签 | 启动器名称 |
|---|---|
| `com.d0n9x1n.npm-cache-clean` | Weekly npm Cache Cleanup |

该名称已在后台任务管理（BTM）中验证。用 `sfltool dumpbtm` 验证归属显示，不要仅凭文件名判断，也不要重置 BTM 来刷新名称。启动器链接依赖仓库保持在安装路径；移动仓库后需重新运行安装器。copilot-relay 自己写入它的任务，因此本仓库不决定该任务的名称。

## Relay 服务

copilot-relay 使用自带的后台任务 `copilot-relay-background`。`copilot-relay start --background` 把它写到 `~/Library/LaunchAgents/copilot-relay-background.plist`。该任务在登录时启动 relay，崩溃后再次启动，每分钟最多一次。它使用 `ProcessType: Interactive`，因此 Mac 繁忙时 relay 不会得不到资源。它需要 copilot-relay 1.0.0 或更高版本。不要编辑这个文件；它由 copilot-relay 写入。

```sh
copilot-relay status
copilot-relay restart
copilot-relay stop
copilot-relay start --background
```

`stop` 也会移除该任务，因此下次登录时 relay 不会再启动。用 `start --background` 恢复它。

`uu`（以及 `./install.sh`）总是换上最新的 relay：

1. 从 npm 更新 copilot-relay。
2. 移除本仓库以前使用的 relay 任务和健康检查，以及它们的文件和日志。
3. 后台任务已加载时，运行 `copilot-relay restart`。否则先运行 `copilot-relay stop`，结束你手动启动的 relay，再运行 `copilot-relay start --background`。

这两条命令会等到 relay 连上 Copilot。安装器给每条命令四分钟，然后检查 `copilot-relay status`。其中任何一项失败时，其他安装步骤仍会运行，但安装以错误结束。因此 `uu: done` 表示 relay 正常工作。relay 未登录或版本低于 1.0.0 时，安装同样以错误结束。版本过低时，仍在运行的旧 relay 不会被停止，但它无法再次启动：请更新 copilot-relay，然后再次运行 `uu`。唯一的例外是在没有 copilot-relay 的机器上使用 `SKIP_NPM_GLOBALS=1`。

如果首次启动失败，copilot-relay 会再次移除该任务。解决它打印的原因，然后重新运行 `uu`。如果重启后的 relay 无法连上 Copilot，任务会保留，并每分钟重试一次。如果此时 `copilot-relay status` 没有显示登录任务（login job），请再次运行 `uu`。

正在运行但不应答的 relay 不会自动重启，也没有失败通知。用 `copilot-relay status` 检查，然后运行 `copilot-relay restart`。

只使用一个 relay。后台 relay 已在运行时，在终端中执行 `copilot-relay start` 会立即停止。

日志：

```sh
copilot-relay logs
copilot-relay logs --errors
```

文件是 `~/.copilot-relay/logs/copilot-relay.YYYY-MM-DD.log`。受管设置 `logRetentionDays: 1` 只保留本地当前自然日的 relay 日志。同一设置也控制 `~/.copilot-relay/captures/` 和 `~/.copilot-relay/failures/` 下符合清理条件的捕获。launchd 不为该任务保留单独的日志。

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
launchctl print "gui/$(id -u)/com.d0n9x1n.npm-cache-clean"
scripts/check.sh all
```

清单和安全链接请看[仓库操作](Repository-Operations-zh-CN.md)。
