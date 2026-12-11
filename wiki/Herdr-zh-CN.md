# Herdr

[English](Herdr.md) | 简体中文

本页介绍终端工作区应用的 Apollo 布局。应用是 **Apollo.app**：它是 [Herdr](https://herdr.dev) 的改名副本，已取代 Herdr.app。它读取 Herdr 的设置目录 `~/.config/herdr-app`，所以下面的内容仍然安装到那里。布局放在独立的公开仓库 [herdr-config](https://github.com/MOSconfig/herdr-config) 中。本仓库把它作为 Git 子模块放在 `config/herdr`。子模块跟随 herdr-config 的 `main`：每次安装都会更新到最新提交。

独立的 `herdr` 终端应用（TUI）使用同一个主题；见 [Herdr TUI](#herdr-tui)。

## 安装做什么

`./install.sh`（以及运行它的 `uu`）在 macOS 上执行这些步骤。它从不安装 Herdr 或 Apollo.app；请手动安装 Apollo.app。

1. **更新子模块。** 运行 `git submodule update --init --remote config/herdr`，拉取 herdr-config 并检出最新的 `main`。已有检出时若离线，输出一行 `Herdr config: could not update`，并用当前检出安装，绝不回退到 dot-configs 记录的旧提交。如果 herdr-config 的 `main` 不再有 `user/settings.json` 或 `user/keys.json`，检出保持不变并输出一行，所以你的 live settings 和 keys 链接不会失效。没有检出时若离线，会跳过 Herdr 行，并输出一行 `Herdr config:`。其他内容照常安装。
2. **保留你的当前值。** 读取当前的 `settings.json` 和 `keys.json`，有差异时写入 `config/herdr/user/`。如果你的 `keys.json` 仍是 Herdr 默认值，则使用 Apollo 按键表。如果某个值写回失败，警告会给出仍保存你这些值的临时目录。
3. **安装文件。** 布局、主题、`settings.json`、`keys.json` 和 agent 脚本是链接。mod 是副本；见下文。
4. **恢复程序坞图标。** 重新签名或复制 `Apollo.app` 会去掉它的自定义图标。如果 `config/herdr/scripts/set-app-icon.sh --check --app <Apollo.app>` 没有发现自定义图标，安装器会重新设置 Apollo 图标。它先查找 `~/Applications`，再查找 `/Applications`。失败时输出警告并继续。

不保留任何备份：没有种子文件夹、没有归档、没有 `.bak` 文件。

## 安装路径

| 源 | 家目录目标 | 类型 |
|---|---|---|
| `config/herdr/layouts/*` | `~/.config/herdr-app/layouts/*` | `link` |
| `config/herdr/themes/*` | `~/.config/herdr-app/themes/*` | `link` |
| `config/herdr/user/settings.json` | `~/.config/herdr-app/settings.json` | `link` |
| `config/herdr/user/keys.json` | `~/.config/herdr-app/keys.json` | `link` |
| `config/herdr/mods/**` | `~/.config/herdr-app/mods/**` | `copy` |
| `config/herdr/agent/herdr-context.sh` | `~/.local/bin/herdr-agent-context` | `link` |

## 为什么 mod 是副本

Herdr 不会通过链接加载 mod 的 `svg()` 和 `image()` 文件，这样图标会是空白的。所以每个 mod 文件都是 `copy` 行。副本如何保持同步和被删除，请看 [仓库操作](Repository-Operations-zh-CN.md)。

## Herdr TUI

`herdr` 终端应用（手动安装，例如 `brew install herdr`）只读取一个文件：`~/.config/herdr/config.toml`。它不支持 include，所以 `./install.sh` 用 `config/herdr/themes/apollo.json` 生成整个文件；这正是 Herdr 应用加载的主题。两个应用因此显示相同的颜色，herdr-config 的主题修改会在下次 `uu` 时同时到达两者。

生成的文件位于 `~/.local/state/dot-configs/herdr/config.toml`，`~/.config/herdr/config.toml` 是指向它的链接。生成函数是 `install.sh` 中的 `herdr_tui_generate`。

| Herdr TUI token | 应用主题键 |
|---|---|
| `accent`、`peach` | `colors.accent` |
| `panel_bg`、`sidebar_bg` | `colors.chrome` |
| `active_row_bg`、`surface_dim` | `colors.surface` |
| `selection_bg`、`surface0` | `colors.selected` |
| `surface1` | `colors.hover` |
| `overlay0` | `colors.dim` |
| `overlay1`、`subtext0` | `colors.muted` |
| `text` | `colors.foreground` |
| `green`、`yellow`、`red` | `colors.done`、`colors.working`、`colors.blocked` |
| `blue`、`mauve`、`teal` | `ansi[4]`、`ansi[5]`、`ansi[6]` |

布局跟随 Apollo tmux：标签栏在底部，右侧有缩放标记和 `HH:MM` 时钟，没有外框和窗格间隙。新标签页立即打开，不询问名称。

侧边栏是隐藏的：它不占任何列，`prefix+b` 显示或隐藏它。Herdr 会为每个服务器记住你上一次的 `prefix+b` 选择，并在下次启动时优先使用它。所以如果在以前用过侧边栏的机器上它仍然显示，按一次 `prefix+b`；如果它已经隐藏，就不用管。安装从不修改 Herdr 自己在 `~/.local/state/herdr/` 中的文件。宽度不超过 64 列时，Herdr 使用窄屏布局，顶部有两行标题。

### 按键

按键跟随[原生 tmux](Tmux-zh-CN.md) 和 RMUX。前缀是 `ctrl+q`；按两次会把 `ctrl+q` 发送给窗格。如果 `config/tmux/tmux.conf` 或 `config/rmux/rmux.conf` 不再使用 `C-q`，`scripts/check.sh herdr` 会失败。

| 按 `ctrl+q` 后 | 操作 |
|---|---|
| `\|` / `-` | 向右分屏 / 向下分屏 |
| `c` | 新标签页 |
| `n` 或 `,` | 重命名标签页 |
| `Left` 或 `p` / `Right` | 上一个 / 下一个标签页 |
| `1`–`9` | 跳到标签页 |
| `&` | 关闭标签页 |
| `h` `j` `k` `l` | 切换窗格焦点 |
| `H` `J` `K` `L` | 调整窗格大小（每次前缀一步） |
| `o` | 下一个窗格 |
| `;` 或 `Tab` | 上一个窗格 |
| `x` / `z` | 关闭窗格 / 缩放 |
| `v` 或 `[` | 复制模式 |
| `r` | 重新加载配置 |
| `d` | 分离 |
| `$` | 重命名工作区 |
| `w` 或 `s` | 工作区选择器 |
| `?` | 全部按键 |

Herdr 自己的操作已从 tmux 按键上移开：`R` 调整大小模式，`S` 设置，`O` 通知目标，`alt+h/j/k/l` 交换窗格。工作区（`N` 新建、`D` 关闭）、`g` 跳转、`G` 新建 worktree、`P` 重命名窗格和 `b` 侧边栏保留 Herdr 的按键。

Herdr 0.9.5 无法对应两个 tmux 按键：

- 没有类似 `bind -r` 的重复。每次调整大小或切换标签页都要再按一次前缀。需要多步时，用调整大小模式：`ctrl+q R`，然后按住 `h/j/k/l`，最后按 `Esc`。
- 没有“上一个窗口”。`Tab` 和 `;` 跳到上一个获得焦点的窗格，它可能在另一个标签页中。

### Apollo UX 键

`herdr_tui_generate` 保留 `[apollo.ui]` 表，供读取 Herdr 配置的旧版 Apollo 客户端使用。独立的 [Apollo TUI](https://github.com/ForYouzi/apollo-tui) 0.2.0 使用自己的配置和服务器；见[独立 Apollo TUI](#独立-apollo-tui)。生成的兼容表包含：

- `host_hyperlinks = "always"`：程序输出的链接即使在开启鼠标捕获时也能到达 SonicTerm。
- `host_cwd = "osc7"`：SonicTerm 会知道当前窗格的文件夹，新的 SonicTerm 标签页从那里开始。窗格中运行 `ssh`、`mosh` 或 `et` 时，或使用 `--remote` 时，apollo 不发送。
- `link_detect = "urls_and_paths"`：普通 URL 和文件路径会变成链接。每个相对路径都按它所在窗格的文件夹解析，而 SonicTerm 在复用器中做不到这一点。
- 和 Apollo tmux 一样的标签栏：标签页显示为 `<图标> 名称 #1`（标签页自己的名称，否则为工作区名称或文件夹，再加上位置，与 Apollo 应用相同），带 Powerline 端帽（`tab_label`、`tab_caps`、`tab_separator`），缩放时显示 ` ZOOM`，没有 `+` 按钮，左侧是会话标签（`tab_bar_left`），右侧是 `PREFIX` 和时钟（`tab_bar_right`）。
- `[apollo.ui.tab_icons]`（Claude Code、Copilot CLI，其他为终端；按 agent 名称匹配）和 `[apollo.ui.tab_style.*]`。

| 部分 | 文字 | 背景 |
|---|---|---|
| 会话标签 | `colors.chrome` | `colors.accent` |
| 当前标签页 | `colors.chrome` | `ansi[4]` |
| 其他标签页 | `colors.dim` | `colors.chrome` |
| 有活动 | `colors.blocked` | `colors.chrome` |
| 响铃 | `colors.chrome` | `colors.blocked` |
| `PREFIX` 和时钟 | `colors.muted` | `colors.chrome` |

原版 herdr 会忽略 `[apollo]` 表并保留其他所有设置：`herdr config check` 只报告 `unknown config section [apollo]; ignoring section`。安装把这一条报告视为通过，其他任何问题都视为拒绝。原版服务器也会把这条警告发给每个客户端，所以原版 herdr TUI 会一直显示 `config.toml; herdr config check` 横幅。兼容键始终放在 Herdr 自己的表之外。独立 Apollo 客户端识别 `[apollo.ui]`。它的配套服务器仍会忽略这个仅供客户端使用的表，重载时可能报告相同诊断；见下文。

### 保留设置中的修改

Herdr 的设置界面会通过链接写入这个文件。安装会保留它写入的这些值：`theme.name`、`theme.auto_switch`、`ui.status_indicators`、`ui.sound.enabled` 和 `ui.toast.delivery`。其他内容都来自 `herdr_tui_generate`。安装用 `python3` 3.11 或更新版本（`tomllib`）按 TOML 读取它们。如果文件无法读取，或某个值不在设置界面会写入的范围内，安装会保留当前文件，输出一条警告，并且不调用 `herdr`。如果安装运行期间设置界面保存了修改，安装会保留这次保存，输出警告，并在下次运行时采用它。替换前最后一瞬间的保存不会被发现，因为 Herdr 的设置界面不加锁；如果修改设置时安装正在运行，请再运行一次 `uu`。

安装从不替换你自己的 Herdr TUI 配置：

- 只有 `~/.config/herdr/config.toml` 不存在时才创建链接。那里已有的文件、链接或文件夹都会保留，并输出一条警告。要切换，请先把它移走，再重新运行 `./install.sh`。
- 从不通过链接写入。如果在家目录下通往 `~/.config/herdr` 或 `~/.local/state/dot-configs/herdr` 的路径上有链接，它会警告且不做任何修改。
- 主题中缺少颜色或颜色无效时，会警告并保留当前文件。
- 新内容在替换文件之前先经过 `herdr config check`。如果 herdr 拒绝它，或没有安装 `herdr`，安装会保留当前文件（首次安装时不创建链接），并输出警告。

创建链接或生成的文件有变化时，安装随后运行 `herdr server reload-config`。失败只会警告。如果 `HERDR_CONFIG_PATH` 指向其他文件，则不重新加载。没有变化的重新运行不会调用 `herdr`。

要修改外观，请编辑 herdr-config 中的 `themes/apollo.json`，或 `herdr_tui_generate` 中的 token 映射。要修改按键，请编辑 `herdr_tui_generate` 中的 `[keys]` 块。对生成文件的其他修改会在下次变化时丢失。

## 独立 Apollo TUI

Apollo TUI 0.2.0 与 Herdr TUI、Apollo.app 都分开。请手动安装同一版本的 `apollo` 和 `apollo-server` 发布二进制文件。默认配置为 `~/.config/apollo/config.toml`；会话和套接字与 Herdr 分开。

清单把 `config/apollo/config.toml` 链接到该默认路径。这是受版本管理的静态配置，不是 `herdr_tui_generate` 或 Apollo 主题下载器的输出。它保留 Gruvbox 颜色、底部标签栏、隐藏侧栏和 `ctrl+q` 前缀。侧栏展开时配置为 56 列，最大宽度为 64 列；已保存的手动宽度仍然优先，直到按 `prefix+Ctrl+Home` 重置。Herdr 主题变化不会重新生成它。请编辑仓库源文件，并在各机器上用 `uu` 同步已提交的改动。

| 按 `ctrl+q` 后 | 操作 |
|---|---|
| `p` | 命令面板 |
| `Left` / `Right` | 上一个 / 下一个标签页 |
| `Up` / `Down` | 上一个 / 下一个智能体 |
| `a` | 重命名智能体 |
| `r` | 重新加载配置 |

`prefix+p` 只属于命令面板，不再切换到上一个标签页。其他按键和标签样式见源文件。用 `scripts/check.sh apollo-tui` 检查；此检查不需要安装 Apollo。

`[apollo.ui.tab_icons]` 为每个 Apollo agent 设置自己的图标，与 Apollo 笔记中的标记相同。没有已知 agent 的标签页显示终端图标。Symbols Nerd Font Mono 3.5.1 包含全部所选字形。较旧的补丁字体可能缺少部分字形；请使用包含这些字形的字体，或在终端中配置 Symbols Nerd Font 回退字体。

**首次安装前，请把个人 Apollo 配置备份到受管路径之外**，例如 `~/.config/apollo/backups/`。普通清单链接会替换已有文件或链接，不保留备份，并删除同级 `.bak.<数字>` 文件。它不会合并个人值。要使用私有配置，请设置 `APOLLO_CONFIG_PATH`，例如在 `local/zsh/*.zsh` 中设置。`local/manifest.tsv` 不能替换上游管理的默认目标；见[自定义](Customization-zh-CN.md)。

Apollo 设置界面会通过链接写入受版本管理的 `config/apollo/config.toml`。这些修改会让工作区变脏，可能导致 `uu` 停止。同步前请审查并提交需要保留的修改；不要认为设置界面会自动提交或上传。该文件是公开的：不要放入秘密或私有主机信息。

安装和 `uu` 只更新配置链接和源文件，从不重载运行中的会话。它们唯一调用 Apollo 的地方是写入 Claude 会话 hook；见 [Agent hook](#agent-hook)。验证后，请显式重载指定会话，不需要重启：

```sh
apollo config check
apollo session list --json
apollo --session default server reload-config
```

Apollo 0.2.0 配套服务器可能返回 `status: partial`，且只有 `unknown config section [apollo]; ignoring section`：服务器忽略仅供客户端使用的 UI 键，但仍通知已连接客户端重新读取自己的配置。遇到其他诊断时，请先检查，不能直接认为重载成功。`apollo config check` 也会验证客户端表。

把 `default` 换成所需会话名。应用内的重载按键是 `ctrl+q r`。如果设置了 `APOLLO_CONFIG_PATH`，Apollo 会读取指定文件，而不是这个受管默认配置。

## Agent hook

Claude Code 和 Copilot CLI 在会话开始时运行：

```sh
[ -x ~/.local/bin/herdr-agent-context ] && ~/.local/bin/herdr-agent-context claude || true
```

（Copilot 用 `copilot` 代替 `claude`。）在 Herdr 终端里，它会加入一段简短说明：这是 Herdr、终端地址，以及先运行 `herdr-app --skill` 和 `hc --skill`。在 Herdr 之外、在 Claude 桌面应用中，或者脚本不存在时，它什么也不输出。

Claude Code 还会在旁边运行 Apollo TUI 的会话 hook。两者都保留：

```sh
[ -f ~/.claude/hooks/apollo-agent-state.sh ] && bash ~/.claude/hooks/apollo-agent-state.sh session || true
```

在 Apollo pane 里，它把 Claude 会话 id 告诉 Apollo。Apollo server 停止、崩溃或被 kill 后，`apollo --session NAME` 会恢复该 pane 并运行 `claude --resume <id>`。只有安装 hook 之后开始的会话才能恢复。在 Apollo 之外，或者脚本不存在时，它什么也不输出。

`install.sh` 用已安装的 `apollo integration install claude` 写出这个脚本，所以它和该 Apollo 版本一致。它让 Apollo 安装器写入一个临时目录，所以 Apollo 不会修改受管的 `settings.json`。`PATH` 上没有 `apollo` 时，这一步什么也不做。不要自己运行 `apollo integration install claude`：它会在受管文件里再加一条绝对路径的条目。升级 Apollo 后运行 `./install.sh`（或 `uu`）刷新脚本。之后 `apollo integration status` 会报告 `claude: current`。

## 设置修改

`.gitmodules` 为 `config/herdr` 设置了 `branch = main` 和 `ignore = all`。Herdr 自己对 `settings.json` 和 `keys.json` 的写入不会阻止 `uu`，移动后的检出也不会出现在 `git status` 中。要让某个修改在所有机器上生效，把它提交到 herdr-config 的 `main`；每台机器下次运行 `uu` 时都会取到。

## 跟随 main

不需要手动更新版本。dot-configs 为 `config/herdr` 记录的提交只是新克隆和 CI 的起点；之后每次安装都会更新到最新的 `main`。CI 测试的是记录的提交，而不是 `main`。

`.gitmodules` 中的 `ignore = all` 让 `git add -A` 和 `git commit -a` 不会记录移动后的提交（git 2.54+）。如需有意更新记录的提交，例如让新克隆从更接近 `main` 的位置开始：

```sh
git -C config/herdr fetch
git -C config/herdr checkout origin/main
git add --force config/herdr
```

`scripts/check.sh` 会检查 `.gitmodules` 用 `ignore = all` 跟踪 `main`，以及 `install.sh` 用 `--remote` 更新。它还检查 manifest 行与检出中的文件一致，所以上游新增或删除文件时，检查会失败，直到更新 `config/manifest.tsv`。

