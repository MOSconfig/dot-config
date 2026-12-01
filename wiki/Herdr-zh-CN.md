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

### 保留设置中的修改

Herdr 的设置界面会通过链接写入这个文件。安装会保留它写入的这些值：`theme.name`、`theme.auto_switch`、`ui.status_indicators`、`ui.sound.enabled` 和 `ui.toast.delivery`。其他内容都来自 `herdr_tui_generate`。安装用 `python3` 3.11 或更新版本（`tomllib`）按 TOML 读取它们。如果文件无法读取，或某个值不在设置界面会写入的范围内，安装会保留当前文件，输出一条警告，并且不调用 `herdr`。如果安装运行期间设置界面保存了修改，安装会保留这次保存，输出警告，并在下次运行时采用它。替换前最后一瞬间的保存不会被发现，因为 Herdr 的设置界面不加锁；如果修改设置时安装正在运行，请再运行一次 `uu`。

安装从不替换你自己的 Herdr TUI 配置：

- 只有 `~/.config/herdr/config.toml` 不存在时才创建链接。那里已有的文件、链接或文件夹都会保留，并输出一条警告。要切换，请先把它移走，再重新运行 `./install.sh`。
- 从不通过链接写入。如果在家目录下通往 `~/.config/herdr` 或 `~/.local/state/dot-configs/herdr` 的路径上有链接，它会警告且不做任何修改。
- 主题中缺少颜色或颜色无效时，会警告并保留当前文件。
- 新内容在替换文件之前先经过 `herdr config check`。如果 herdr 拒绝它，或没有安装 `herdr`，安装会保留当前文件（首次安装时不创建链接），并输出警告。

创建链接或生成的文件有变化时，安装随后运行 `herdr server reload-config`。失败只会警告。如果 `HERDR_CONFIG_PATH` 指向其他文件，则不重新加载。没有变化的重新运行不会调用 `herdr`。

要修改外观，请编辑 herdr-config 中的 `themes/apollo.json`，或 `herdr_tui_generate` 中的 token 映射。要修改按键，请编辑 `herdr_tui_generate` 中的 `[keys]` 块。对生成文件的其他修改会在下次变化时丢失。

## Apollo TUI

`apollo` 是 [Apollo TUI](https://github.com/ForYouzi/apollo-tui)，一个 herdr 分支：标签栏和 Apollo tmux 一样，开启鼠标捕获时 OSC 8 链接也能到达 SonicTerm。请从它的 release 手动安装；`./install.sh` 从不安装它。apollo 的会话在 `~/.config/apollo/` 下，所以它从不停止或修改你的 herdr 会话。

apollo 先读取 `~/.config/herdr/config.toml`（上面的按键、侧边栏、主题和布局），再在其上读取 `~/.config/apollo/config.toml`。表按键合并；数组整体替换。当 `apollo` 在 PATH 中时，`./install.sh` 用 `apollo_tui_generate` 把第二个文件生成到 `~/.local/state/dot-configs/apollo/config.toml`，并把 `~/.config/apollo/config.toml` 链接到它。没有 apollo 时，它什么也不做，也不输出任何内容。

它只包含 apollo 增加的内容：

- `host_hyperlinks = "always"`：来自 `ls` 和其他程序的链接能到达 SonicTerm。
- 标签页显示为 `1:<图标> 名称`，带 Powerline 端帽，缩放时显示 ` ZOOM`，没有 `+` 按钮。图标跟随程序：Claude Code、Copilot CLI、Neovim，其他为终端。
- 左侧是会话标签，右侧是 `PREFIX` 和时钟。

| 部分 | 文字 | 背景 |
|---|---|---|
| 会话标签 | `colors.chrome` | `colors.accent` |
| 当前标签页 | `colors.chrome` | `ansi[4]` |
| 其他标签页 | `colors.dim` | `colors.chrome` |
| 有活动 | `colors.blocked` | `colors.chrome` |
| 响铃 | `colors.chrome` | `colors.blocked` |
| `PREFIX` 和时钟 | `colors.muted` | `colors.chrome` |

上面 Herdr TUI 的规则在这里同样适用：保留相同的设置值（apollo 把它们保存到这个文件），新内容在替换文件之前先经过 `APOLLO_CONFIG_PATH=<file> apollo config check`，`~/.config/apollo/config.toml` 已有的内容会保留并输出一条警告。这个文件绝不是 herdr 读取的文件。为了确保这一点，安装只在它管理的 herdr 设置上配置 apollo：`HERDR_CONFIG_PATH` 和 `XDG_CONFIG_HOME` 都未设置，`~/.config/herdr/config.toml` 是它自己指向生成的 herdr 文件的链接，这些文件夹中没有链接，并且 `HOME` 是只含普通 ASCII 字符的绝对路径。其他任何情况（设置了覆盖、使用其他 XDG 文件夹、你自己的 herdr 配置，或根本没有 herdr）都不会处理 apollo，并输出一条警告；这时请使用你自己的 `~/.config/apollo/config.toml`。当这个文件或 herdr 的配置变化时，安装运行 `apollo server reload-config`，除非 `APOLLO_CONFIG_PATH` 指向其他文件。

## Agent hook

Claude Code 和 Copilot CLI 在会话开始时运行：

```sh
[ -x ~/.local/bin/herdr-agent-context ] && ~/.local/bin/herdr-agent-context claude || true
```

（Copilot 用 `copilot` 代替 `claude`。）在 Herdr 终端里，它会加入一段简短说明：这是 Herdr、终端地址，以及先运行 `herdr-app --skill` 和 `hc --skill`。在 Herdr 之外、在 Claude 桌面应用中，或者脚本不存在时，它什么也不输出。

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

