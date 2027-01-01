# Apollo

[English](Apollo.md) | 简体中文

本页介绍终端工作区应用的设置。应用是 **[Apollo.app](https://github.com/apollo-dev-tools/apollo-app)** 1.0.0 或更新版本。它从 `~/.config/apollo-app` 读取设置，下面的内容都安装到那里。使用应用自带的默认布局和 Apollo 主题；用 `apollo-app do layout.switch --name main` 和 `apollo-app do app.theme --name apollo` 选择一次即可。按键表和主题文件放在独立的公开仓库 [apollo-config](https://github.com/MOSconfig/apollo-config) 中。本仓库把它作为 Git 子模块放在 `config/apollo-config`。子模块跟随 apollo-config 的 `main`：每次安装都会更新到最新提交。

终端客户端也在本页：见 [Apollo TUI](#apollo-tui)。两者都运行在 [apollo-core](https://github.com/apollo-dev-tools/apollo-core) 上。

## 安装做什么

`./install.sh`（以及运行它的 `uu`）在 macOS 上执行这些步骤。它从不安装 Apollo.app；请手动安装。

1. **更新子模块。** 运行 `git submodule update --init --remote config/apollo-config`，拉取 apollo-config 并检出最新的 `main`。已有检出时若离线，输出一行 `Apollo config: could not update`，并用当前检出安装，绝不回退到 dot-configs 记录的旧提交。如果 apollo-config 的 `main` 不再有 `user/settings.json` 或 `user/keys.json`，检出保持不变并输出一行，所以你的 live settings 和 keys 链接不会失效。没有检出时若离线，会跳过 Apollo 配置行，并输出一行 `Apollo config:`。其他内容照常安装。
2. **保留你的当前值。** 读取当前的 `settings.json` 和 `keys.json`，有差异时写入 `config/apollo-config/user/`。你从未改过的文件则跟随 apollo-config。如果你的 `keys.json` 仍是应用的默认值，则使用 Apollo 按键表。如果某个值写回失败，警告会给出仍保存你这些值的临时目录。
3. **安装文件。** 主题、`settings.json` 和 `keys.json` 是链接。
4. **恢复程序坞图标。** 重新签名或复制 `Apollo.app` 会去掉它的自定义图标。如果 `config/apollo-config/scripts/set-app-icon.sh --check --app <Apollo.app>` 没有发现自定义图标，安装器会重新设置 Apollo 图标。它先查找 `~/Applications`，再查找 `/Applications`。失败时输出警告并继续。

不保留任何备份：没有种子文件夹、没有归档、没有 `.bak` 文件。

## 安装路径

| 源 | 家目录目标 | 类型 |
|---|---|---|
| `config/apollo-config/themes/*` | `~/.config/apollo-app/themes/*` | `link` |
| `config/apollo-config/user/settings.json` | `~/.config/apollo-app/settings.json` | `link` |
| `config/apollo-config/user/keys.json` | `~/.config/apollo-app/keys.json` | `link` |

## Apollo TUI

[Apollo TUI](https://github.com/apollo-dev-tools/apollo-tui) 1.0.0 或更新版本只有一个程序 `apollo`，它的 pane 运行在 apollo-core 中。不再有 `apollo-server`。两者都请手动安装；安装脚本不会安装它们。默认配置为 `~/.config/apollo/config.toml`。

清单把 `config/apollo/config.toml` 链接到该默认路径。这是受版本管理的静态配置，不是 Apollo 主题下载器的输出。它保留 Gruvbox 颜色、底部标签栏、隐藏侧栏和 `ctrl+q` 前缀。侧栏展开时配置为 56 列，最大宽度为 64 列；已保存的手动宽度仍然优先，直到按 `prefix+Ctrl+Home` 重置。`[apollo.ui]` 下的 `sidebar_side = "right"` 把侧栏放在右侧，这也是 Apollo 自身的默认值；改为 `"left"` 则放到左侧。主题变化不会重新生成它。请编辑仓库源文件，并在各机器上用 `uu` 同步已提交的改动。

| 按 `ctrl+q` 后 | 操作 |
|---|---|
| `p` | 命令面板 |
| `Left` / `Right` | 上一个 / 下一个标签页 |
| `Up` / `Down` | 上一个 / 下一个智能体 |
| `a` | 重命名智能体 |
| `r` | 重新加载配置 |

`prefix+p` 只属于命令面板，不再切换到上一个标签页。其他按键和标签样式见源文件。用 `scripts/check.sh apollo-tui` 检查；此检查不需要安装 Apollo。

`[ui.toast]` 下的 `delivery = "apollo"` 让后台通知以 Apollo 内的弹出提示显示。Apollo 自己的默认值是 `"off"`。

`[apollo.ui.tab_icons]` 为每个 Apollo agent 设置自己的图标，与 Apollo 笔记中的标记相同。没有已知 agent 的标签页显示终端图标。Symbols Nerd Font Mono 3.5.1 包含全部所选字形。较旧的补丁字体可能缺少部分字形；请使用包含这些字形的字体，或在终端中配置 Symbols Nerd Font 回退字体。

**首次安装前，请把个人 Apollo 配置备份到受管路径之外**，例如 `~/.config/apollo/backups/`。普通清单链接会替换已有文件或链接，不保留备份，并删除同级 `.bak.<数字>` 文件。它不会合并个人值。要使用私有配置，请设置 `APOLLO_CONFIG_PATH`，例如在 `local/zsh/*.zsh` 中设置。`local/manifest.tsv` 不能替换上游管理的默认目标；见[自定义](Customization-zh-CN.md)。

Apollo 设置界面会通过链接写入受版本管理的 `config/apollo/config.toml`。这些修改会让工作区变脏，可能导致 `uu` 停止。同步前请审查并提交需要保留的修改；不要认为设置界面会自动提交或上传。该文件是公开的：不要放入秘密或私有主机信息。

安装和 `uu` 只更新配置链接和源文件，从不重载运行中的会话。它们唯一调用 Apollo 的地方是写入 Claude 会话 hook；见 [Agent hook](#agent-hook)。验证后，让所有打开的窗口重新读取它：

```sh
apollo config check
apollo server reload-config
```

应用内的重载按键是 `ctrl+q r`。如果设置了 `APOLLO_CONFIG_PATH`，Apollo 会读取指定文件，而不是这个受管默认配置。

## Agent hook

Claude Code 在会话开始时以及每条消息时运行 Apollo 的会话 hook：

```sh
[ -f ~/.claude/hooks/apollo-agent-state.sh ] && bash ~/.claude/hooks/apollo-agent-state.sh session || true
```

在 Apollo pane 里，它做三件事：

- 把 Claude 会话 id 告诉 Apollo。停止、崩溃或重启电脑后，该 pane 会恢复并运行 `claude --resume <id>`。只有安装 hook 之后开始的会话才能恢复。
- 告诉 Claude 它运行在 Apollo 中、id 和名字是什么，以及对其他 agent 和持续运行的程序优先使用 `apc`。
- 把你在 Apollo 里给该 agent 起的名字设为 Claude 会话的名字，效果与 `/rename` 相同。新名字随下一条消息到达。你没有起名时，Claude 保留自己的标题。

后两项需要 Apollo TUI 1.0.3 或更高版本。在 Apollo 之外，或者脚本不存在时，它什么也不输出。

`install.sh` 用已安装的 `apollo integration install claude` 写出这个脚本，所以它和该 Apollo 版本一致。它让 Apollo 安装器写入一个临时目录，所以 Apollo 不会修改受管的 `settings.json`。`PATH` 上没有 `apollo` 时，这一步什么也不做。不要自己运行 `apollo integration install claude`：它会在受管文件里再加一条绝对路径的条目。升级 Apollo 后运行 `./install.sh`（或 `uu`）刷新脚本：在这里 Apollo 不会自己更新它，因为受管文件里的命令不是 Apollo 写的那一条。出于同样的原因，`apollo integration status` 和 `apollo-app integration status` 会显示 `needs repair`，并在括号里给出版本。只需版本正确。

## 设置修改

`.gitmodules` 为 `config/apollo-config` 设置了 `branch = main` 和 `ignore = all`。应用自己对 `settings.json` 和 `keys.json` 的写入不会阻止 `uu`，移动后的检出也不会出现在 `git status` 中。要让某个修改在所有机器上生效，把它提交到 apollo-config 的 `main`；每台机器下次运行 `uu` 时都会取到。

## 跟随 main

不需要手动更新版本。dot-configs 为 `config/apollo-config` 记录的提交只是新克隆和 CI 的起点；之后每次安装都会更新到最新的 `main`。CI 测试的是记录的提交，而不是 `main`。

`.gitmodules` 中的 `ignore = all` 让 `git add -A` 和 `git commit -a` 不会记录移动后的提交（git 2.54+）。如需有意更新记录的提交，例如让新克隆从更接近 `main` 的位置开始：

```sh
git -C config/apollo-config fetch
git -C config/apollo-config checkout origin/main
git add --force config/apollo-config
```

`scripts/check.sh` 会检查 `.gitmodules` 用 `ignore = all` 跟踪 `main`，以及 `install.sh` 用 `--remote` 更新。它还检查 manifest 行与检出中的文件一致，所以上游新增或删除文件时，检查会失败，直到更新 `config/manifest.tsv`。

