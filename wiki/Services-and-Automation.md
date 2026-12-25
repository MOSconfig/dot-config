# Services and automation

English | [简体中文](Services-and-Automation-zh-CN.md)

`install.sh` sets up tools, local services, shared MCP data, WakaTime, and cleanup jobs.

Copilot uses its built-in GitHub integration; Claude uses authenticated `gh`. No extra GitHub MCP entry or PAT is needed. See [Repository operations](Repository-Operations.md) for shared MCP data and local-secret boundaries.

## New Mac setup

On macOS, the installer can add:

- Homebrew
- native tmux and RMUX
- Claude Code from the Homebrew cask
- Copilot CLI and copilot-relay from npm
- oh-my-zsh
- shell tools such as `eza`, `jq`, `neovim`, and autojump
- Nerd Font symbols and Noto Color Emoji
- Rec Mono St.Helens, Rec Sans Mt.Baker, and Rec Serif Mt.Adams from the [Rec Mountain Fonts](https://github.com/D0n9X1n/rec-mountain-fonts) release; the installer removes the retired `font-recursive` casks and `RecMonoBaker-*` fonts
- pinned Apollo theme releases for SonicTerm, RMUX, native tmux, and eza
- local Apollo adapters for Claude, both status lines, and the shell prompt

The required Claude Code version is v2.1.217 or later. eza v0.23.5 or later is required for `theme.yml`.

Use these switches to skip slow setup work:

```sh
SKIP_BREW=1 ./install.sh
SKIP_NPM_GLOBALS=1 ./install.sh
SKIP_OH_MY_ZSH=1 ./install.sh
```

The install log is `~/Library/Logs/dot-configs-install.log`.

## Apollo release bundle

`scripts/apollo-releases.tsv` pins exact upstream release tags. The installer caches each download by repository, tag, and artifact with the SHA-256 it had when downloaded, reuses it only while it still matches, builds all files under one bundle hash derived from the release lock and adapter code, and changes the `current` symlink only after the complete set validates. A second install uses the existing bundle without downloading or rewriting it. Each install keeps only the active set and the lock's cached releases; older sets and downloads are removed.

A first install needs network access. Later installs work offline while the pinned blobs remain under `~/.local/share/dot-configs/apollo/`. A failed download, or a cached file that changed on disk and cannot be fetched again, keeps the previous bundle active. See [Apollo theme](Apollo-Theme.md).

## Multiplexer lifetime

Native tmux and RMUX use separate servers, helpers, and state. They share the Apollo theme and status style, not live sessions.

`tt`/`tr` start a new native tmux server through a detached bootstrap and verify parent PID 1 before attaching. Existing servers are reused, not restarted or forcibly reparented. SonicTerm owns only the attached client. Closing its tab or quitting SonicTerm leaves the server and panes running; `ts` is not needed. `td` deliberately deletes a session. A server crash or reboot still loses live processes.

Native tmux uses `~/.local/state/tmux-store/<socket-hash>/`. Helpers use the default socket outside tmux and the current native socket inside. RMUX keeps its existing state and retained client/daemon pair. Native `tmux-store` references a compatible Homebrew executable; it does not relocate binaries or guarantee that arbitrary Homebrew cleanup preserves all dependencies.

`ts` saves every session on the selected native socket, including detached sessions. It refuses unknown or mismatched binaries, unstable or invalid snapshots, and failed preflight. An explicit interactive `yes` is required before stopping the server. Restore opens fresh shells with saved names, directories, layouts, dimensions, and active selections. It never replays processes, restores history, or autosaves.

Installation does not reload or stop live tmux or RMUX servers. Never run `ts` or `rs` automatically. See [Tmux](Tmux.md) and [RMUX](RMUX.md) for manual upgrade and reload steps.

## copilot-relay

The relay listens on:

```text
http://127.0.0.1:4142
```

The tracked config is `config/copilot-relay/config.yaml`. It installs as `~/.copilot-relay/config.yaml`.

Important values:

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

`models:` is copilot-relay's ordered allowlist. Upstream IDs omit `[1m]`. Unlisted IDs return HTTP 400. Setup, preflight, Claude startup, and Opus use Claude Opus 5.6 by default. Fable uses GPT-6.3 Astra, Sonnet uses Gemini 4 Neon, and Haiku and small-fast use MAI Code 2.1 (`mai-code-2.1`, Early Access). A blank WebSearch backend uses the first compatible model. See [Claude Code](Claude-Code.md) for exact IDs.

`captureFailures: true` keeps raw failure and indeterminate bodies privately under `~/.copilot-relay/failures`. Success bodies are temporarily written, then deleted without secure erasure. Bodies may contain secrets; never commit them. Set it to `false` to disable these captures, not debug captures.

`youngGenerationMiB: 4` sets the size, in MiB, of each of V8's two young-generation semi-spaces. A smaller size uses less memory for slightly more garbage collection; `0` keeps Node's own size. It is the relay's own default, written by copilot-relay, and takes effect on restart.

`claudeUpstreamApi: auto` is the relay's own default. It sends Claude requests to Copilot's native Messages API (`/v1/messages`) when the model catalog lists it, as it does for Claude Opus 5.6. If the catalog stops listing it, the relay uses the translated route the catalog still lists (`/chat/completions` or `/responses`); with neither, the request fails. `messages` would force the native route, and `chat-completions` would pin the translated Chat route.

The native route caches better. On 2026-12-18, the same Claude Code work on Claude Opus 5.5 read 88.88% of its prompt tokens from the cache on Messages (92.71% warm), against 85.49% on Chat (89.37% warm). Follow-up calls within a session hit 97–99% on both. The difference is a new session: in another folder, its first call reused 69% on Messages and 0% on Chat. Messages also keeps thinking signed.

An Opus conversation started on the Chat route holds unsigned thinking. When you resume it, Copilot rejects that thinking with `Invalid signature in thinking block`. Claude Code then drops the old thinking, retries, and continues. Each resume costs two failed requests. A Chat-era conversation that used WebSearch cannot continue at all: the native route rejects its search history with HTTP 400, and retries do not help. Start a new conversation, or set `chat-completions` again to finish it. New conversations are not affected.

Check the route and the hit rate:

```sh
copilot-relay cache --model opus
copilot-relay cache --model opus --since 2h
copilot-relay cache --model opus --hourly
```

The report has a row for each route it saw in the window, 24 hours by default. Calls made before a switch keep their old row until they age out, so use `--since` with a time after the switch to see only new calls. New Opus calls should land on the `/v1/messages` row. The relay reads the catalog when it starts, so if they land on `/chat/completions`, restart the relay once. If WARM on the `/v1/messages` row stays below about 89%, the Chat rate in the same test, over 20 or more calls, set `claudeUpstreamApi: chat-completions` again. The key hot-reloads.

Tab completes copilot-relay commands, flags, and configured models in zsh; see [SonicTerm and shell](SonicTerm-and-Shell.md). `install.sh`, and so `uu`, keeps the relay at the latest npm version.

Codex is not used; its provider block is marked as written by `copilot-relay setup`. `setup` also writes the linked Claude picker rows and `COPILOT_RELAY_MANAGED_DESCRIPTIONS`, so commit what it writes. The relay's `thinkEffort` fallback is `high`; Claude's launchers (by default; `DOT_CONFIGS_CLAUDE_EFFORT` overrides them) and status-line fallback use `high`, and its saved `modelSettings` use `high`. Explicit client effort still takes precedence. Copilot CLI and `gg` keep their separate Astra/`xhigh` defaults. Model routes and relay effort hot-reload without a restart; existing shells need their Claude launchers reloaded or a new shell. `upstreamTimeoutSeconds: 900` allows up to fifteen minutes for a single Claude request's upstream Copilot calls.

Login once:

```sh
npx copilot-relay auth
./install.sh
```

Auth and logs stay local under `~/.copilot-relay/`.

### Claude app

The Claude app (third-party mode, `~/Library/Application Support/Claude-3p/`) uses the relay as its gateway, with model discovery off and the compatible models from `models:` listed by id. copilot-relay 0.9.1 retired the old `claude-sonnet-relay` and `claude-opus-relay` routes: a request to one fails and asks you to run setup again. Re-run the steps below after changing `models:`.

That config is not tracked here: it holds the gateway key and a per-machine file name. Restore it from the relay's settings instead:

```sh
copilot-relay setup claude-code-app
```

The command only writes a private import file and prints its path. In the Claude app, choose **Import configuration**, pick that file, then **Apply Changes** and **Relaunch now**. Delete the file afterwards: it holds the gateway key.

## launchd files

Files under `config/launchd/` are templates. They are not symlinks.

The installer replaces:

```text
__HOME__      with the home path
__REPO_ROOT__ with the repo path
```

It writes the result under `~/Library/LaunchAgents/`, then runs `bootout` and `bootstrap` for `gui/<uid>`.

Do not edit the rendered files. The next install will replace them.

### Friendly startup names

The launchers use descriptive names for macOS Background Items attribution; they do not rename running processes or change job labels, schedules, arguments, or recovery behavior:

| Job label | Launcher name |
|---|---|
| `com.d0n9x1n.copilot-relay` | Copilot Relay |
| `com.d0n9x1n.copilot-relay-healthcheck` | Copilot Relay Health Check |
| `com.d0n9x1n.npm-cache-clean` | Weekly npm Cache Cleanup |

All three names have been verified in Background Task Management (BTM). BTM can refresh a name from a changed file while launchd retains the running job's old definition; these are separate states. The loaded relay definition updates on later re-registration, without requiring an immediate restart for naming. Verify attribution with `sfltool dumpbtm`, not the filename alone, and never reset BTM to refresh names. These launcher links require the checkout to stay at its installed path; rerun the installer after moving it.

## Relay service

`com.d0n9x1n.copilot-relay` starts the relay at login. It starts again after a crash, with a ten-second throttle.

It uses `ProcessType: Interactive`, the highest priority a user agent can request. It has the same CPU and I/O limits as an app. With `Background`, macOS ran the relay at its lowest priority, and a busy Mac could stall it for seconds.

Check it:

```sh
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay"
launchctl kickstart -k "gui/$(id -u)/com.d0n9x1n.copilot-relay"
```

Use these launchd controls, not a second `copilot-relay start` or `copilot-relay restart` process. Two instances compete for port 4142 and cause `EADDRINUSE`.

`uu` (and `./install.sh`) always restarts the relay. Run it to clear a manual relay too:

1. It writes a maintenance marker, so the watchdog takes no action.
2. It unloads the launchd job. If the job is still loaded after five seconds, it stops and reports `failed (unload)`.
3. It runs `copilot-relay stop`. This stops every relay instance, managed or manual.
4. If port 4142 is still in use, it stops and reports `failed (port occupied)`. It never kills a process that is not a relay.
5. It loads the job once and waits up to 20 seconds for `/healthz`. It reports `healthy` only when the launchd process owns the port.
6. It removes the marker. The marker also expires after 120 seconds, so an interrupted run cannot pause the watchdog for good.

If `copilot-relay stop` fails, the installer still starts the managed relay when the port is free, and reports `failed (stop)`. Without `~/.copilot-relay/github_token`, it unloads the job and asks you to run auth. It does not stop manual relays in that case.

Check the port:

```sh
lsof -nP -iTCP:4142 -sTCP:LISTEN
```

Logs:

```text
~/Library/Logs/copilot-relay.out.log
~/Library/Logs/copilot-relay.err.log
~/.copilot-relay/logs/copilot-relay.YYYY-MM-DD.log
```

The managed `logRetentionDays: 1` keeps relay logs for the current local calendar day. The relay removes older logs when it applies the config and during normal cleanup. The same setting controls cleanup of eligible captures under `~/.copilot-relay/captures/` and `~/.copilot-relay/failures/`. It does not rotate the launchd logs under `~/Library/Logs/`.

## Relay health check

`com.d0n9x1n.copilot-relay-healthcheck` runs at load and every 15 seconds.

It uses `ProcessType: Standard`. Deferred `Background` priority can delay native inspections past their short deadlines.

Its executable entry point is `~/.local/libexec/Copilot Relay Health Check`, linked to the tracked launcher in `scripts/launchd/`. The launcher replaces itself with `/bin/bash` running the health-check script. The descriptive filename targets macOS Background Items attribution, not the running process name, which remains Bash. Check `sfltool dumpbtm` after installing to verify the name on the current macOS version; do not reset the background-item database to refresh it.

It has two checks:

1. `GET /healthz` on every run, with a five-second timeout. A 200 counts only when the whole response arrived. Verify that the listener belongs to the exact launchd job. A managed process that fails three runs in a row is stopped by PID: TERM, then KILL five seconds later if the same process is still there. launchd `KeepAlive` starts the next one. Before each signal, the watchdog re-checks the PID, its start time, and the port owner, so it never signals a replacement.
2. `copilot-relay status --deep --json` every 900 seconds, with a 45-second timeout. This sends a real request through Copilot. While it runs, local checks continue every ten seconds. Every completion, including success, gets a final local check.

A 200 from `/healthz` only means a socket is listening. It does not prove launchd owns it. A foreign or unknown listener is left untouched; the watchdog does not start a competing relay. The deep check also tests auth and upstream access.

A slow relay is not a hung one. A failed run logs `slow: local health 000 (1/3); waiting` and does nothing else. Recovery starts only on the third failed run in a row for the same process, after one more probe also fails. A 200 clears the count. A new process starts a new count. So does a run that starts more than 60 seconds after the last failed run was recorded, such as after sleep. A run that cannot finish its checks, or that `uu` pauses, leaves the count as it is. `COPILOT_RELAY_HEALTH_FAILURES` sets the number of runs; a value that is not a positive whole number of up to four digits means 3.

With managed defaults on an awake, normally scheduled Mac, recovery of a hung managed relay starts in about a minute. Native inspections have five-second deadlines. The watchdog does not wait for startup after recovery. Sleep, delayed OS scheduling, a foreign listener, or upstream availability can prevent this timing or readiness; this is not a hard real-time guarantee. Process crashes use launchd's existing ten-second retry throttle.

A managed process that holds port 4142 but keeps failing `/healthz` is hung, because `/healthz` is static once the port is open. It is recovered the same way, after the same three failed runs.

A process that has not opened the port yet is still in upstream preflight. It gets the relay's own preflight budget plus 120 seconds: `upstreamTimeoutSeconds` from `~/.copilot-relay/config.yaml` (900 in the managed config), so 1020 seconds. Past that deadline, each failed run counts toward the same three-run limit. `upstreamTimeoutSeconds: 0` turns this limit off. Process age comes from the `ps` start time, so sleep counts toward it. After 30 seconds of observed unready startup, the watchdog warns once. Its grace does not reset on each retry. A live process's stale last-exit status is not treated as a fresh failure.

While `uu` restarts the relay, its maintenance marker makes the watchdog take no action. The watchdog checks the marker again just before it starts or signals the relay.

### Failure notifications

The watchdog sends a native **Copilot Relay** notification for startup failure, slow startup, a conflicting listener, failed inspection, or requested recovery. Messages are fixed text. They never include raw logs, tokens, prompts, or upstream bodies.

A failed inspection means `launchctl`, `lsof`, or `ps` failed or passed its five-second deadline. The log names the command. If `/healthz` still returns 200, the watchdog only logs it, and sends one notification after 20 failed runs in a row (at least five minutes). A good inspection, or a gap of more than 60 seconds, resets the count. If `/healthz` also fails, it notifies at once.

One private incident marker suppresses repeated banners through a crash loop. Only verified managed HTTP 200 clears it. Notification delivery has a two-second timeout and happens after the recovery decision, so it cannot delay a restart. Delivery errors are written to the health log. macOS may attribute these banners to **Script Editor**; allow its notifications in **System Settings > Notifications** if banners do not appear.

Deep result:

| Exit | Meaning | Action |
|---|---|---|
| `0` | Relay works | Do nothing |
| `1` | Probe reports relay not running | Recheck local health; leave it running if HTTP 200 |
| `2` | Health or upstream probe failed | Recheck local health; leave it running if HTTP 200 |
| `124` | Diagnostic timed out | Stop only the diagnostic; recheck local health |
| Other nonzero | Diagnostic failed | Recheck local health; leave it running if HTTP 200 |

A failed deep check never restarts a locally healthy relay, even after repeated failures. Recovery requires fresh local failure and verified managed ownership. The interval timestamp is written before the probe, so failure does not trigger paid requests on every watchdog tick. If local health fails during a deep probe, only that diagnostic is stopped; recovery follows the same safe checks. The next deep probe waits for the normal interval.

Failure logs keep the exit code, fresh local status, and allowlisted booleans, bounded timings, and HTTP codes from the same JSON probe. Raw details, credentials, paths, prompts, and stderr are never copied into the watchdog log. Invalid or missing JSON is logged as `diagnostic=unavailable` and does not change the recovery decision. Exit `2` is not assumed to be expired auth; check upstream availability and run auth again only when needed.

Tune the deep check with:

```text
COPILOT_RELAY_DEEP_INTERVAL
COPILOT_RELAY_DEEP_MAX_TIME
```

Set the interval to 0 to turn off the deep check.

Health logs and state:

```text
~/Library/Logs/copilot-relay-healthcheck.log
~/Library/Caches/copilot-relay-healthcheck.deep
~/Library/Caches/copilot-relay-healthcheck.ready
~/Library/Caches/copilot-relay-healthcheck.starting
~/Library/Caches/copilot-relay-healthcheck.failed
~/Library/Caches/copilot-relay-healthcheck.blind
~/Library/Caches/copilot-relay-healthcheck.maintenance
```

## npm cache cleanup

`com.d0n9x1n.npm-cache-clean` runs each Sunday at 03:17. It does not run at install time.

It:

- runs `npm cache clean --force`;
- removes `~/.npm/_npx` copies older than 14 days by folder change time;
- keeps Playwright browsers in `~/Library/Caches/ms-playwright`.

Run it now:

```sh
launchctl kickstart -k "gui/$(id -u)/com.d0n9x1n.npm-cache-clean"
```

Its main log is `~/Library/Logs/npm-cache-clean.log`. The script keeps at most 500 lines.

## Vendor startup-item names

`startup-item-names` is a one-shot review tool, not a service. Its default is a read-only preview; only an explicit user-scope apply or rollback writes an overlay:

```sh
startup-item-names
startup-item-names --apply
startup-item-names --rollback
```

Apply and rollback are user-only; the tool refuses to run them as root. The reviewed V2rayU mappings are:

| Job label | Friendly name |
|---|---|
| `yanue.v2rayu.v2ray-core` | V2rayU V2Ray Proxy Core (Legacy) |
| `yanue.v2rayu.xray-core` | V2rayU Xray Proxy Core |
| `yanue.v2rayu.sing-box` | V2rayU sing-box Proxy Core |
| `yanue.v2rayu.tun-helper` (system) | V2rayU TUN Network Helper — separate administrator setup |

The three user cores retain their `~/.V2rayU` working directory. The system TUN name was verified after a separately authorized, root-owned fixed-target launcher was installed under `/Library/PrivilegedHelperTools/`; the user overlay tool does not manage it. Validation used the binary's `version` command, not TUN startup. Its configuration remains absent and full TUN operation is untested; naming must not enable or start it. The loaded definition can retain the old executable until re-registration, and V2rayU updates may restore it.

Signed app associations cover Adobe, Charles, AutoUpdate, the iStat installer, and Steam only when the legitimate app and helper TeamIDs match. System-scope changes require separate administrator review and application with macOS built-in tools, not elevated execution of this user-managed tool.

Apply and rollback preserve blocked/allowed state. The tool does not reload services, reset the background-item database, or edit signed app bundles. Backups stay local under `~/.local/state/dot-configs/startup-names/`, never in the repository. Vendor updates may restore old names; review again before reapplying. Conflicting changes are refused, not silently overwritten. Verify actual attribution with `sfltool dumpbtm`; an overlay does not guarantee an immediate display change.

Not every detail name should change: the iStat daemon and TeamViewer helpers already have meaningful grouped app associations. The Teams agent, CleanerOne `TCLoginItemHelper`, and Quick Look/Spotlight extensions use vendor-internal signed names. Map those names to their purpose rather than overwriting them.

## MCP merge

`config/mcp/mcp-shared.json` contains only safe shared entries.

The installer merges them into local Copilot MCP data and then imports the server map into `~/.claude.json`. When the map already matches, it leaves `~/.claude.json` alone. It never makes a backup, and it removes old `~/.claude.json.bak.<digits>` copies.

Keys and tokens for optional MCP servers stay in local `~/.config/github-copilot/mcp.json`. Never put them in the shared file.

## Browser lifecycle

`scripts/browser/lightpanda-mcp.py` installs as `~/.local/bin/lightpanda-mcp`. It supervises the pinned MCP and Lightpanda pair under `~/.local/share/dot-configs/lightpanda/current`. Setup requires Node.js, npm, Python 3, and curl. A second install reuses a verified pair without downloading it. An install lock prevents concurrent activation; an existing lock is kept for its owner, not removed automatically. Failed setup does not activate a new pair; older installed pairs and shared browser caches are kept because other clients may still use them.

The supervisor starts Lightpanda only for browser calls. `browser_close` stops its owned browser and clears automatic output files before returning. Claude's `Stop`, `StopFailure`, and `SessionEnd`, and Copilot's `agentStop` and `sessionEnd`, request the same cleanup through a private local control socket. These are main-agent hooks, not subagent-stop hooks. A turn ending is a cleanup boundary, not proof that the full task succeeded. Later browser calls start fresh and do not retain cookies or page state.

Hooks match their nearest client process by PID and start time. An unknown owner is a no-op; a nested client cannot clean its parent client's browser. They queue cleanup and return without waiting for a long browser call. Calls already queued finish first; calls after the cleanup barrier use a fresh browser. Separate MCP clients do not clean up each other's state. Agents sharing one MCP client still share its browser.

Five idle minutes also trigger cleanup. A tool call has a 90-second supervisor deadline; idle cleanup does not interrupt an active call. Cancellation and a deadline clear browser state. EOF, termination signals, client exit, or an upstream MCP crash stop owned children and remove temporary files. SIGKILL and power loss can bypass cleanup; this is not a guarantee of secure erasure or crash-proof cleanup. No global process kill or shared cache sweep is used.

Automatically named snapshots and logs are disposable. Explicit output filenames resolve against the workspace, keep upstream overwrite behavior, and survive cleanup. Temporary output links stop working after cleanup. Keep requested downloads or reports outside the temporary output directory before closing the browser.

Start a new Claude Code or Copilot session after installing. Existing MCP processes retain their old configuration. The installer does not stop them or other browsers.

## WakaTime

Copilot uses the official `wakatime/copilot-cli-wakatime` plugin. Claude uses the official `wakatime/claude-code-wakatime` plugin.

The installer reads the key from `~/.wakatime.cfg`. If no key exists and the install is interactive, it asks for the key twice without printing it.

The installer also removes old WakaTime paths:

- the old local WakaTime MCP runtime and entries;
- Homebrew `wakatime-cli`;
- the old `@geeknees/copilot-cli-wakatime` npm package.

## Verify

```sh
curl -fsS http://127.0.0.1:4142/healthz
copilot-relay status --deep; echo "exit=$?"
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay"
launchctl print "gui/$(id -u)/com.d0n9x1n.copilot-relay-healthcheck"
launchctl print "gui/$(id -u)/com.d0n9x1n.npm-cache-clean"
scripts/check.sh all
```

See [Repository operations](Repository-Operations.md) for the manifest and safe links.
