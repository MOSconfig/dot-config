# Copilot CLI

[English](Copilot-CLI.md) | 简体中文

Copilot CLI 文件在 `config/copilot/`。它们安装到 `~/.copilot/`。

## 默认值

`config/copilot/settings.json` 使用：

```text
model:       gpt-6-astra
context:     long_context
effort:      xhigh
permissions: allow-all
theme:       default（终端 Base-16）
keep alive:  busy
streaming:   on
```

运行 `copilot`，然后在其交互会话中输入 `/model`，即可查看账号可用模型及其 effort 选项。Astra 公布的档位为 `low`、`medium`、`high`、`xhigh`、`max`；可用性取决于账号和组织策略。CLI 使用规范 ID `gpt-6-astra`，不带 Claude Code 的 `[1m]` 后缀。

修改受管模型时编辑 `config/copilot/settings.json`；`gg` 不添加模型 flag。修改 context 或 effort 时，还要同步 `config/zsh/gg.zsh` 中对应的 `--context` 或 `--effort` flag。之后运行 `scripts/check.sh all`。非受管安装可通过 `/config model` 修改 Copilot 用户默认值；本仓库应修改受版本控制的源文件，避免下次安装覆盖选择。

自定义 footer 隐藏内置字段，并运行 `~/.copilot/statusline.sh`。

Copilot 可能在运行时添加或删除 `staff` 字段。不要把它留在受管文件中。在 `statusLine` 中，`padding` 是唯一有效的间距字段。每个方向的间距应由 shell 脚本处理。`refreshInterval` 为 `2` 秒，因此状态栏会跟随窗口大小的变化。

## 全局指令

`config/copilot/copilot-instructions.md` 安装为 `~/.copilot/copilot-instructions.md`。Copilot 会自动加载这个原生用户级全局文件。

它让对话文字默认直接、简短。明确要求更多细节时仍按要求回答；代码、命令、检查结果、证据、必要说明、安全信息和技术准确性必须保持完整。它也保留工作规则：直接运行工具和命令，不再询问；直接开始任务。

文件保留可复用行为和指向 `~/Public/dot-configs` 的条件指针。修改这些受管设置前，先读该目录的 `.github/copilot-instructions.md`。仓库专属规则留在那里，不会在无关项目中加载。

不再需要重复的全局 `AGENTS.md` 或 shell 注入的指令目录。用户自行设置的 `COPILOT_CUSTOM_INSTRUCTIONS_DIRS` 值保持不变。

浏览器自动化只使用受管 Playwright MCP 的 Lightpanda，不回退到其他引擎。全局规则要求浏览器工作结束时调用 `browser_close`，需要保留的输出使用明确文件名。`agentStop` 和 `sessionEnd` hook 请求客户端范围内的清理；subagent-stop hook 不关闭浏览器。生命周期见 [服务与自动化](Services-and-Automation-zh-CN.md)，截图限制见 [仓库操作](Repository-Operations-zh-CN.md)。

目标或任务结束时，即使没有 PR，全局规则也要求清理本次工作创建的所有构建文件和临时文件，包括 repo 外的文件，并停止不再需要的任务专属后台进程。保留受跟踪文件、用户文件、共享缓存和归属不明的内容；agent 需要说明删除和保留了什么。

PR 合并后，全局规则要求先完成本机清理，再宣布任务完成：确认合并，移除该 PR 干净且闲置的 worktree 和本地分支，清理失效引用，移除任务创建的临时文件，并停止不再需要的任务专属进程。保留未提交或未合并的工作、stash、活跃会话和锁、无关文件及共享进程。检查最终状态，并说明保留项。这是 agent 指令，不是无人值守的合并 hook。

Issue 和 PR 遵循同一套流程，Claude Code 与 Copilot CLI 完全一致。两个文件在这部分不一致时，`scripts/check.sh instructions` 会失败：

- 每次构建或修复都先有一个 issue，并放进它发布所在的里程碑。没有打开的里程碑时，agent 会创建下一个版本的里程碑。仓库使用标签时会加上标签。
- 在功能分支或 worktree 上工作，从不直接提交到默认分支。
- 每个改动都通过关联 issue 的 PR 提交。
- agent 在里程碑节点和遇到阻碍时更新 issue。
- 只有被要求时才合并，并且必须在被审核的确切 head 提交上所有必需检查都通过。从不绕过检查。
- 合并后，先检查合并后的任务，再做清理。

agent 根据 `origin` remote 判断托管平台。在 Azure DevOps 上，同样的规则改用工作项、迭代、标签（tags）、分支策略和 `az repos pr create --work-items`。由 Azure Boards 跟踪的 GitHub 仓库用 `AB#<id>` 关联。

文档规则参照 SonicTerm。仓库有 `wiki/` 时，Wiki 是唯一的文档来源。每个页面有英文文件和 `-zh-CN` 文件，两者一起修改。侧边栏在每种语言中列出每个页面一次；Azure DevOps 代码 Wiki 使用 `.order`。文档描述当前行为，先对照代码核实，流程图用 Mermaid，不用 ASCII 图。

## GitHub 访问

Copilot 内置的 `github-mcp-server` 使用已有 GitHub 登录。本设置不需要单独的 GitHub MCP 条目或 PAT。Claude 使用已认证的 `gh`；其他 MCP server 的设置见[仓库操作](Repository-Operations-zh-CN.md)。

## 终端身份

SonicTerm 和 RMUX 使用真实终端名称。Copilot 还不能识别所有 RMUX 或 SonicTerm 能力路径。

`copilot` wrapper 和 `gg` 只为 Copilot 子进程设置：

```text
TERM_PROGRAM=WezTerm
COLORTERM=truecolor
FORCE_COLOR=3
```

这样会启用 Copilot 支持的终端路径。受管 `default` 主题使用终端 Base-16 颜色，因此会继承 SonicTerm 的 Apollo ANSI palette。它不会安装或运行 WezTerm。其他程序仍看到 `SonicTerm` 或 `rmux`。

## 启动命令

```sh
copilot          # allow-all / YOLO Copilot alias
gg my-project    # 带标题、不限制工具、路径和 URL 的 Copilot session
```

受管 `copilot` alias 会调用 helper，自动添加 `--yolo`，并原样转发你的参数。`gg` 也会传入 `--yolo`。它等同于 `--allow-all`，也就是 `--allow-all-tools --allow-all-paths --allow-all-urls`：工具、路径和 URL 都不会请求允许。不需要手动输入默认 flags。明确的拒绝规则和组织策略仍然有效。

`settings.json` 也设置了 `defaultPermissionMode: "allow-all"`，用于不经过 alias 启动的新交互会话。Alias 还覆盖恢复会话和 `-p` 调用。这只改变权限，不会启用 autopilot。GPT-6 Astra 是保存的模型默认值；`gg` 让设置决定模型，但仍传入长 context 和 xhigh effort。这些设置与 [Claude Code](Claude-Code-zh-CN.md) 独立；后者默认保存 `claude-opus-5.6[1m]`，并使用 `high` 启动 effort。单次覆盖请用 `copilot --effort <level>`；`gg` 的参数是标题，不是 CLI flags。

安装后打开新 shell，或在当前 shell 中重新加载两个启动器：

```sh
source ~/.oh-my-zsh/custom/copilot.zsh
source ~/.oh-my-zsh/custom/gg.zsh
```

请移除 `~/.zshrc` 中在 oh-my-zsh 加载后设置的 `alias copilot=...`，否则它会覆盖受管 alias。尤其是旧的仅允许工具和路径的 alias，它缺少 URL 权限，还会绕过终端 wrapper 和更新清理。安装器不会编辑 `~/.zshrc`。

`gg` 会向 SonicTerm 发送 OSC 标题。它在 RMUX 中也会运行 `rmux rename-window`；在原生 tmux 中通过 `tmux-store` 重命名窗口。`gg` 总是在当前终端中运行 Copilot CLI，从不打开 tmux 或 RMUX。`gg [词语]` 只用于设置标题。见 [SonicTerm 与 Shell](SonicTerm-and-Shell-zh-CN.md)。

## 状态栏

Copilot 状态栏与 Claude 共享两行设计和终端的 ANSI 颜色。最上面是一行留白，然后是：

1. 模型、effort、请求、tasks（没有 subagent 运行时隐藏）、venv、Cache（`cache_pct` 段：本会话的输入中从提示缓存读取的比例，例如 `88%`：60% 起为绿色，30% 起为黄色，更低为红色），最后是 context（十格进度条、百分比和容量）
2. 先是 branch 及其标记（✓ 干净或 ● 有修改、领先/落后，有 stash 时显示 stash 图标和数量），然后是 Worktrees（仓库中除主 worktree 之外的数量，不论由谁创建；为 0 时隐藏），然后是 Diff（本会话绿色的 `+新增` 和红色的 `-删除`，只显示非零部分，两者都为 0 时隐藏），然后是 btw（mermaid-tty 的 `/btw` 项，与 Claude 状态栏共用；由于 mermaid-tty 只在 Claude Code 中运行，这里始终隐藏），文件夹路径在行的最右端

每一项都是带强调色的 Nerd Font 图标、弱化的标签和值；项之间用细竖线分隔，没有数据的项会隐藏。已知 `COLUMNS` 时，路径右对齐，并从左侧缩短（`…/`）以适应宽度；否则路径跟在其他项后面。live-subagent rows 仍显示在两行下面。

布局跟随窗口或 pane 的大小。少于 80 列或 30 行时，两个状态栏都使用紧凑布局：只有一行，依次为合为一项且不带标签的模型和 effort（`Opus 5.6 · high`）、context、branch 和 Diff，没有留白行。此时 context 只显示百分比，不显示进度条和容量。其他项和 live-subagent rows 在紧凑布局中不显示。调整大小后，布局在下一次刷新时改变，约两秒之内。Copilot 不提供大小，因此脚本向终端查询（对 `/dev/tty` 运行 `stty size`）。大小未知时显示两行。设置 `COPILOT_STATUSLINE_SEGMENTS` 会关闭紧凑布局。

它用一次 `jq` 读取 session JSON。两个 provider 状态脚本只使用终端的 16 种 ANSI 颜色，因此会跟随终端主题。Git 数据按工作目录缓存五秒。GitHub auth 数据缓存五分钟。

`waka`（WakaTime）、`wall`（会话时间）、`skills` 和 `agent` 段不在默认列表中；可用 `COPILOT_STATUSLINE_SEGMENTS` 加回。`skills` 和 `agent` 统计 user 和 project 文件，也统计每个已启用 plugin 的 skills 和 agents。脚本从 `~/.copilot/config.json` 读取 `installedPlugins[]`（`cache_path`、`enabled`），跳过其中的 `//` 注释行，并统计其中的 `skills/*/SKILL.md` 和 `agents/*.md`。plugin 数量会缓存到该文件变化为止。

Copilot 使用一种 Claude 状态栏不用的颜色：亮白色。Model、Effort、Path 和 Branch 的值使用亮前景角色，让会话身份从普通值中突出。标签使用暗前景角色；标签前的图标带强调色：Model 和 Path 为青色，Branch 为橙色（ANSI 黄色），Context 为蓝色。普通分隔符、空的 context 格和 context 容量后缀也使用暗前景角色，而不是纯 dim 属性。实时 subagent 行及其分隔线保持不变。标签为亮黑色，即 ANSI 灰色。

有用的环境变量：

| 变量 | 作用 |
|---|---|
| `COPILOT_STATUSLINE_NO_ICONS=1` | 隐藏图标 |
| `COPILOT_STATUSLINE_NO_COLOR=1` | 隐藏颜色 |
| `COPILOT_STATUSLINE_MIN_COLS=N` | 设置两行布局所需的列数（默认 80；`0` 关闭该界限） |
| `COPILOT_STATUSLINE_MIN_ROWS=N` | 设置两行布局所需的行数（默认 30；`0` 关闭该界限） |
| `COPILOT_STATUSLINE_PAD_TOP=N` | 设置留白行数（默认 1，紧凑布局中为 0） |
| `COPILOT_STATUSLINE_PAD_LEFT=N` | 添加左侧空白 |
| `COPILOT_STATUSLINE_PAD_RIGHT=N` | 添加右侧空白 |
| `COPILOT_STATUSLINE_SEGMENTS="..."` | 设置 segment 顺序；会关闭紧凑布局 |
| `COPILOT_STATUSLINE_GIT_TTL=N` | 设置 Git cache 秒数 |
| `COPILOT_STATUSLINE_MAX_SUBAGENTS=N` | 限制 live rows |

运行字符测试：

```sh
~/.copilot/statusline.sh --test
```

## Live subagents

Copilot 保留自定义 live-subagent UI。Hooks 调用 `~/.copilot/subagent-state.sh`：

- session 开始或结束时重置 rows；
- subagent 开始时添加一行；
- subagent 停止时删除匹配行。

状态栏先读 hook rows。Rows 缺失时，它可以读取 session event log。

Claude 的同类状态栏不复制这部分，因为 Claude Code 已有原生 agent UI。

## 清理

`scripts/copilot/cleanup-legacy.sh` 安装为 `~/.copilot/cleanup-legacy.sh`。

它保留当前 Copilot package payload，删除旧 payload、旧备份文件，并只保留最新 process log。`install.sh` 在链接后运行它。成功的 `copilot update` 也会运行它。

## WakaTime

`install.sh` 安装或更新官方 plugin：

```text
wakatime/copilot-cli-wakatime
```

它使用 `~/.wakatime.cfg` 中的 API key。Plugin 会管理自己的 WakaTime CLI。

安装器发现旧 WakaTime MCP、旧 Homebrew `wakatime-cli` 或旧第三方 npm plugin 时，会删除它们。

## Feature-Crew

`install.sh` 添加 Feature-Crew marketplace，并安装或更新它的 plugin：

```text
feature-crew@feature-crew  (marketplace D0n9X1n/feature-crew)
```

`config/copilot/settings.json` 在 `extraKnownMarketplaces` 中声明这个 marketplace，因此之后的运行会更新它，而不是重新添加；重新添加会把设置链接替换成普通文件。Claude Code 也执行同一步骤。技能保留 `/fc-*` 名称；代理注册为 `feature-crew:fc-*`。

## 检查

```sh
copilot --version
copilot plugin list
~/.copilot/statusline.sh --test
scripts/check.sh instructions
scripts/check.sh all
```

Wrapper 和标题细节请看 [SonicTerm 与 Shell](SonicTerm-and-Shell-zh-CN.md)。
