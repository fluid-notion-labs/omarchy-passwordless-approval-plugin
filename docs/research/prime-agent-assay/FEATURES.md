# Prime Agent: user-facing feature assay

Source: `/home/nick/Projects/nursery/prime-agent` (read-only, HEAD `7484bd065`, changelog top entry 0.10.7 on 2026-12-01).
Method: read README.md, AGENTS.md, docs/*, CHANGELOG.md (head only), skills/*/SKILL.md headers, and the Rust sources named below. Nothing was built or run.
Claims without a file cite, or marked *(inferred)*, were not confirmed in code. Line numbers are not given where I only read a file via `cat`; paths are exact.

## Table of contents
1. Overview and architecture
2. CLI commands and flags
3. Slash commands
4. Keybindings
5. TUI / frontend behaviour and the daemon protocol
6. Sessions and resume
7. Models, providers, auth
8. Skills
9. MCP connections
10. Subagents
11. Heartbeats and schedules
12. Goals and autonomous mode
13. Continual harness (memories, prompt notes, skills, subagent specs, factories, refinement)
14. Compaction
15. Settings files (`~/.prime/agent/*`)
16. Install, packaging, update
17. Config and environment variables
18. Gaps and rough edges noticed

## 1. Overview and architecture
- Product: "Prime Agent: A Self-Improving RLM Harness" (README.md). Binary name `prime-agent` (`crates/pa-cli/src/config.rs` `APP_NAME`).
- Two ideas: a persistent Python REPL as the model's only built-in tool (RLM), and "continual harness" durable state refined by `/refine`.
- Rust workspace, crates prefixed `pa-`: `pa-cli` (commands), `pa-tui` (terminal UI), `pa-core` (settings, auth, sessions, MCP, skills, cron, refinement, update), `pa-daemon` (background sessions), `pa-ai` (providers), `pa-agent` (agent loop), `pa-models` (live model catalog), `pa-factory` (machine directories), `pa-telemetry`, `pa-types`, plus dev crates `pa-perf`, `devforge`, `chronicle-tree`, `pa-merida` (purpose of the last three not confirmed).
- Process model: a CLI/TUI client talks to a per-user daemon over a Unix socket (named pipe on Windows) with JSONL "Daemon v7" protocol (`docs/frontend-contract.md`). Sessions run in worker processes and keep running when the terminal detaches.
- Diagrams: `architecture.dot`, `command-routing.dot` (and the Mermaid copy below).

```mermaid
flowchart LR
  U[User terminal] --> CLI[prime-agent CLI / TUI<br/>pa-cli, pa-tui]
  CLI -- Daemon v7 JSONL over socket --> D[Daemon / supervisor<br/>pa-daemon]
  D --> W1[Session worker + Python kernel]
  D --> W2[Session worker + Python kernel]
  W1 -- rlm.spawn --> W3[Subagent worker]
  W1 --> P[Providers pa-ai]
  W1 --> M[MCP servers]
  D --> C[Cron / heartbeat store]
  EXT[A2A client] -- HTTP+SSE --mode a2a --> CLI
  CLI --> FS[(~/.prime/agent: settings.json, auth.json, sessions...)]
```

## 2. CLI commands and flags
Where: command table `crates/pa-cli/src/command_registry.rs` (`COMMAND_SPECS`); routing `crates/pa-cli/src/public_command.rs` (`handle_public_command`); flag parser `crates/pa-cli/src/args.rs` (hand-written).

### Public commands
| Command | Purpose |
|---|---|
| `prime-agent` (no command) | Start the interactive TUI in the cwd |
| `help [command]` | Help; `-h/--help` after a command also works |
| `agents` | Search and open sessions (agents view) |
| `list [-a] [--json]` | List agents |
| `sessions [-a] [--json]` | Status, activity, usage per agent |
| `attach <agent>` | Attach UI to a running agent |
| `stop <agent> [--json]` | Stop an agent (internally `kill`) |
| `rename <agent> <name>` | Rename |
| `send [--from a] <agent> <msg> [--steer\|--follow-up] [--json]` | Message an agent |
| `schedule list\|add\|cancel` | Prompts that run later or by cron; `schedule add <agent> <schedule> -- <message>` |
| `status [--json]` | Background service status |
| `doctor [--fix] [--json]` | Inspect/clean stale sockets, idle orphans |
| `incident [--since][--until][--session]` | Rebuild a daemon incident timeline from logs |
| `shutdown [--force] [--json]` | Stop every agent and service; confirms unless `--force` |
| `telemetry [status\|on\|off]` | Usage telemetry |
| `mcp add\|list\|get\|remove` | User MCP servers (HTTP with `--url`, `--bearer-token-env-var`, `--oauth`, `--force`; stdio after `--` with `--cwd`, `--env`) |
| `package install\|remove\|list\|update` | Capability packages (skills, prompts, themes); `--local` for project scope |
| `update [--check][--force][--rollback][--nightly\|--stable][--archive p --source url]` | Self-update |
| `model list [search]` | List models |
| `session export <file> [output]` | Export saved session to HTML |
| `config` | TUI to configure package resources (takes no args) |
| `factory list\|validate\|compile\|convert\|import\|export` | Factory machine library |
| `prompt [--model][--cwd][--json]` | Print the assembled system prompt with layers |
| `skills [--cwd][--json]` | List discovered skills and their state |

Removed names print a replacement hint: `daemon`, `app update`, `install`, `remove/uninstall`, `manage`, `machine ...` (`REMOVED_COMMAND_NAMES`). Old flags `--export` and `--list-models` are rejected with hints to `session export` / `model list` (`args.rs`).
Global flags may appear before the command (`rotate_global_flags_before_command`, `global_flags.rs`).

### Top-level flags (`args.rs`, help groups in `command_registry.rs`)
- Run: `-p/--print [msg]`, `--mode text|json|rpc|acp|a2a|daemon`, `--cwd`, `--offline`, `--verbose`, `--daemon-socket`, `--a2a-host|port|max-contexts|public-url|clients`.
- Model: `--provider`, `--model`, `--api-key`, `--thinking off|minimal|low|medium|high|xhigh|max`.
- Session: `-c/--continue`, `-r/--resume [path|id]` (also `--resume=`), `--fork`, `--session-dir`, `--no-session`, `--goal`, `--goal-token-budget` (needs `--goal`).
- Resources: `--skill` (repeat), `-ns/--no-skills`, `--prompt-template`, `-np`, `--theme`, `--no-themes`, `-nc/--no-context-files`.
- Prompt: `--system-prompt`, `--append-system-prompt` (repeat), `--` end of options.
- Autonomous: `--autonomous`, `--autonomous-gate <cmd>` (repeat), `--autonomous-gate-retries` (3), `--autonomous-gate-timeout-ms` (300000), `--autonomous-max-continuations` (3), `--autonomous-max-turns` (12), `--autonomous-max-tokens` (80000), `--autonomous-timeout-ms` (1800000). Any of these implies `--autonomous`. Defaults are from help text.
- `@file` arguments are collected as file args; piped stdin is read (`piped_stdin.rs`, env `PI_STDIN_TIMEOUT_MS`).
- `-v/--version`, `-h/--help`.

### Modes
`--mode rpc|acp|a2a|daemon` expose non-TUI protocols. A2A (README.md): default `127.0.0.1:7800`, bearer token from `PRIME_AGENT_A2A_TOKEN` or minted to an owner-only file, per-client tokens via `--a2a-clients`, agent card at `/.well-known/agent-card.json`, SSE replies, contexts held in memory only. Details of rpc/acp not read.

## 3. Slash commands
Where: table `crates/pa-types/src/slash_commands.rs` (`CANONICAL_BUILTIN_SLASH_COMMANDS`); client handlers in `crates/pa-tui/src/` (e.g. `chat_slash.rs`, `new_session_command.rs`, `update_command.rs`); session-executed ones (`compact`, `refine`, `goal`, `autonomous`) run in the session engine.
Invoke by typing `/name` in the prompt; aliases in brackets.

- Model/behaviour: `/settings`, `/model`, `/effort [level]` [`/thinking`], `/fast` (OpenAI Fast mode), `/tier [default|flex|priority|auto]`, `/speed [on|off]` (tok/s footer), `/rlm-max-depth [n [--global]]`.
- Session: `/new [--name "n" --] [prompt]` [`/clear`], `/name [name]` [`/rename`], `/session`, `/resume [id|path]`, `/fork`, `/clone`, `/tree`, `/import <jsonl>`, `/export [path]` (html/jsonl), `/share` (secret GitHub gist), `/copy`, `/btw <q>` [`/side`] (side question, not added to session), `/context` [`/usage`], `/system-prompt`, `/logs`, `/reload` (keybindings, skills, prompts, themes), `/quit`.
- Auth and services: `/login`, `/logout`, `/mcp`, `/plugins [search]`, `/traces [status|on|off|preview|upload|upload-current|upload-all|login]`, `/telemetry [status|on|off]`.
- Updates: `/update`, `/nightly [on|off|status]`, `/changelog`, `/hotkeys`.
- Long-running: `/compact [instructions]`, `/refine`, `/goal [objective]` (pause, resume, clear), `/autonomous [status|off|on [--max-continuations n] [--max-turns n] [--max-tokens n] [--timeout-ms n] [--gate cmd]]`, `/heartbeat [status|pause|resume|stop|[every <dur>] [--steer|--follow-up] <instruction>]`, `/heartbeats` (picker for all heartbeats), `/factory [on|off|status]`.
- Skill commands: `/skill:<name>` for hidden skills (text of `prime-agent skills` help); gated by setting `enableSkillCommands`. Prompt templates also expand (`expandPromptTemplates`, `prompt_templates.rs`).
- `!cmd` bash from the prompt: file `bash_bang.rs` exists *(inferred: runs a user bash command; also `execute_bash` in protocol)*.
- Caveat: `/rename` and `/name` share one command; `/refine` takes no argument in the table although the daemon `refine` command takes `instructions`, `rollbackId`, `global` (docs/frontend-contract.md) so the TUI argument form is unconfirmed.

## 4. Keybindings
Where: defaults `crates/pa-tui/src/keybindings/definitions.rs`; user overrides in `~/.prime/agent/keybindings.json` (file name from code; every binding "user-configurable through keybindings.json"). `/reload` reloads.
Highlights (defaults):
- Submit `enter`; newline `shift+enter`; follow-up queue `alt+enter`; tab autocomplete `tab`.
- Interrupt / clear: `escape` (interrupt response or clear prompt); `ctrl+c` (interrupt, then exit); `ctrl+d` exit on empty editor; `ctrl+z` suspend.
- Models: `ctrl+l` selector, `alt+m` / `shift+alt+m` cycle.
- Detail level `ctrl+o` (cycle conversation detail); `alt+a` focus activity (subagents); `ctrl+g` external editor; `ctrl+s` stash/restore draft; `ctrl+v` paste image.
- Pending messages: `alt+up/down` navigate, `ctrl+alt+up/down` reorder.
- Editor: emacs-style (`ctrl+a/e/b/f/k/u/w/y`, `alt+b/f/d`, `alt+y`), undo `ctrl+-`, redo `ctrl+shift+z`, selection with shift+arrows, `ctrl+t` transpose, cut/copy `ctrl+x`, `ctrl+shift+c`; macOS `super+` variants.
- Fullscreen transcript: `pageUp/pageDown`, `shift+alt+up` top, `ctrl+shift+down` follow.
- Agents view: `left/right` out/in, `space` reply, `ctrl+n` new, `ctrl+x` stop/delete, `ctrl+r` rename, `ctrl+g` content search, `ctrl+f` machines page, `ctrl+o` program view, `alt+right` expand.
- Tree view: `ctrl+left/right` fold, `shift+l` label, `shift+t` timestamps, `ctrl+d/t/u/l/a` filters, `ctrl+o` cycle.
- Unbound by default: `app.session.new/tree/fork/resume`, `app.interrupt`.
- Caveat: `ctrl+o`, `ctrl+g`, `ctrl+x`, `ctrl+t`, `ctrl+d` mean different things per scope (editor, agents, tree). Intended via `scope`, but easy to confuse.

## 5. TUI / frontend behaviour and daemon protocol
Where: `crates/pa-tui/src/*`; contract `docs/frontend-contract.md`.
- Views seen in source file names: chat with markdown/tables/mermaid (`markdown*.rs`, setting `markdown.mermaid`), tool cards, bash cards, agents view and forest (`agents_view*.rs`), tree selector, model picker, effort picker, settings menu, MCP view, factory view, heartbeats picker, auth panel, onboarding, info panels, toasts, queued messages, image paste/render (`terminal_image.rs`, `clipboard_image.rs`), OSC52 copy and OSC133 marks, hyperlinks, mouse (`terminal.fullscreenMouse`), alt-screen/fullscreen mode.
- Emoji shortcodes (`:name`), `@path` tokens and autocomplete (`autocomplete.rs`, `path_token.rs`), prompt highlight, external editor.
- Daemon v7 contract: JSONL framing; command groups sessions/roster, prompts/steer/queue, transcript/traces/subagents, bash/cron/heartbeat/control (`set_model`, `compact`, `refine`); outbound frames `daemon_hello`, `session_attached`, snapshot chunks, `session_event`; replay cursors for reconnect (`meta.cursor`; `attach` with `resumeCursor`); clients must ignore unknown fields. Remote web/gateway use is "intended design", not implemented (doc §2).
- Doc says `pa-daemon` serves only local IPC, not WebSocket/SSE.

## 6. Sessions and resume
- Persisted as JSONL tree (`session.jsonl`; `/tree`, `/fork`, `/clone`). Code: `crates/pa-core/src/session/`.
- Default session dir: under the agent dir (`~/.prime/agent/sessions` is used by trace upload code, `agent_traces/upload_all.rs`; I did not find the canonical default for new sessions; **not confirmed**). Overrides: `--session-dir`, env `PRIME_AGENT_SESSION_DIR` (legacy `PRIME_AGENT_CODING_AGENT_SESSION_DIR`), setting `sessionDir` (global only).
- Resume: `-c`, `-r [id|path]` (bare opens the agents view), `/resume`, `prime-agent agents`, `attach`. `--fork`, `--no-session`.
- Daemon-backed: sessions keep running when the terminal closes (README). `prime-agent list/sessions -a` includes saved ones.
- Export/import: `session export`, `/export`, `/import`, `/share` (gist).
- Idle eviction setting `idleEvictionMinutes` (number|"off"|"none").

## 7. Models, providers, auth
- Pick: `--provider/--model/--thinking`, `/model`, `/effort`, `ctrl+l`, `model list [search]`; settings `defaultProvider`, `defaultModel`, `defaultThinkingLevel`, `subagentDefaultModel`, `auxiliaryModel`, `providerBackupModel`, `imageModel`, `decisionModel`, `allowedModels` (daemon allowlist, fails loudly), `recentModels`.
- Custom models: `models.json` in agent dir (`crates/pa-core/src/models/custom.rs`; file name seen in code).
- Live catalog: `pa-models`; Prime Inference catalog cached in `prime-inference-models-cache.json`; default fallbacks per CHANGELOG 0.10.7 (z-ai/glm-5.3 preferred).
- Auth: `/login`, `/logout`; stored in `auth.json`. Subscription/OAuth logins (`subscription_login.rs`, `codex_subscription_login.rs`, `prime_inference_login.rs`), API keys.
- Env API keys (`crates/pa-ai/src/env_api_keys.rs`): ANTHROPIC_OAUTH_TOKEN/ANTHROPIC_API_KEY, OPENAI_API_KEY, GEMINI_API_KEY/GEMINI_ACCESS_TOKEN, PRIME_API_KEY, DEEPSEEK, GROQ, CEREBRAS, XAI, OPENROUTER, AI_GATEWAY, ZAI, MISTRAL, MINIMAX(+_CN), MOONSHOT, HF_TOKEN, FIREWORKS, OPENCODE, KIMI, CLOUDFLARE, XIAOMI variants, AZURE_OPENAI_API_KEY, COPILOT_GITHUB_TOKEN/GH_TOKEN/GITHUB_TOKEN; ambient creds for Vertex (ADC + project + location) and Bedrock (AWS_*).
- Providers in code: anthropic, azure_openai_responses, bedrock, google/vertex, mistral, openai (completions, responses, codex), faux (test).
- Resilience: `retry` (retries, `failover` to another provider serving the same model, `provider.waitForUsage` parking until quota reset up to 24h default / 7d clamp); `transport` auto|sse|websocket|websocket-cached; `/tier`, `/fast`.
- `--api-key` is for one run only (help text).
- Web search skill uses Serper or You.com Eco keys (`webSearchProvider`, env `SERPER_API_KEY`/`YOU_API_KEY`).

## 8. Skills
- Discovery (`crates/pa-core/src/skills/`, `resources/`): user `~/.prime/agent/skills`, project `<cwd>/.prime/agent/skills`, `--skill`, settings `skills`, packages. Bundled skills in repo `skills/`: agent-message, agent-observe, attach-image, attach-video, compact, edit, factory, goal, mcp, prime-intellect, refine, rlm-heartbeat, rlm-review-evidence, skill-creator, websearch.
- Two kinds: Markdown (SKILL.md) and Python-backed (pyproject.toml + `src/<import>/__init__.py`), imported into the kernel. README: user-config Python skills are imported; repository (project) skills give Markdown only, no auto code execution.
- Inspect with `prime-agent skills [--json]`: states active, hidden (via `/skill:<name>`), shadowed, ignored (bundled same name), disabled, invalid, markdown-only.
- Flags: `--skill`, `-ns`. Settings: `enableBuiltinSkills`, `bundledSkills.websearch`, `enableSkillCommands`.
- Prompt templates and themes are loaded the same way (`--prompt-template`, `--theme`, `prompts`, `themes` settings).
- Context files: AGENTS.md / CLAUDE.md discovery (`-nc` disables); `SYSTEM.md` and `APPEND_SYSTEM.md` in `.prime/agent` (`resources/mod.rs`).

## 9. MCP connections
- `/mcp` menu, `/plugins [search]` catalog, `prime-agent mcp add|list|get|remove`; Python API `mcp.*` in the kernel (skills/mcp/SKILL.md).
- Storage: `mcp-connections.json`, `mcp-services.json`; settings `mcpServers` (global only), `mcpCatalogSources` (global only).
- OAuth (`crates/pa-core/src/mcp/oauth*.rs`, `mcp_login.rs`); Slack uses fixed public client and callback port 3118 (docs/slack-mcp.md); Google Drive/Sheets need a user-made OAuth client in `mcpServers` (docs/google-workspace-mcp.md).
- `/logout` disconnects.

## 10. Subagents
- Model-side API `rlm.spawn`, `rlm.collect`, `rlm.list_subagents`, `agent_message`, `agent_observe` (system prompt; skills agent-message, agent-observe).
- User side: agents view (`prime-agent agents`, `alt+a`), forest/tree, `/context` shows usage per subagent, `send --from`, setting `rlmMaxDepth` / `/rlm-max-depth`, `subagentDefaultModel`.
- `rlm-subagent.json` per-session artifact name seen in code.
- Agent inbox: `agentInbox` setting controls how machine notices wake the agent (auto/pull, thresholds).

## 11. Heartbeats and schedules
- `/heartbeat [every <dur>] [--steer|--follow-up] <instruction>`; delivery default steer. `/heartbeats` manages all (user and agent). Agent side: `rlm_heartbeat` skill.
- `prime-agent schedule list|add|cancel` for cron expressions or one-time schedules.
- Store: `crates/pa-core/src/cron/store/` (`jobs.json`, `scheduled-jobs.json` names in code). Daemon commands `cron_*`, `heartbeat_*`.

## 12. Goals and autonomous mode
- `/goal [objective]` with pause/resume/clear; statuses idle, active, paused, budget_limited, complete, error (`goals.rs`). CLI `--goal`, `--goal-token-budget`. Agent can create/complete goals via the `goal` skill (rule: only on user request).
- Autonomous: `/autonomous`, `--autonomous*`; settings `autonomous.{maxContinuations,maxTurns,maxTokens,timeoutMs}` (number or "unlimited"); gates are shell commands (`autonomous/gates.rs`). README: passing a gate checks only what it verifies; hitting a limit is not success.

## 13. Continual harness
- Entries: prompt notes, memories, skills, subagent specs, factories; local (per session) or global (`global_`). Stored in `harness_state.json` (`refinement/`, `platform/lock_dir.rs`).
- `/refine` (session command), daemon `refine` with `instructions`, `rollbackId`, `global`; snapshots enable rollback (README). Never edits the base system prompt.
- Auto refine: `autoRefine.{enabled,turnInterval,compact,cooldownMs}`. Master switch `harnessRefinements`.
- Factories: `/factory [on|off|status]` (off by default, `factory.enabled`), `prime-agent factory ...`, machine dirs (`machine.toml`, Markdown prompts, Python states; `MACHINE.md` still supported); loader in `pa-factory`; env `PRIME_AGENT_MACHINES_DIR`. Skill `factory`; `rlm.factory.help()`.
- `prime-agent prompt` shows the assembled prompt layers (static cached layers + dynamic tail).

## 14. Compaction
- `/compact [instructions]`, daemon `compact`, `compact` skill for the agent (`compaction.agentCallable`), auto compaction at threshold default 95% (`COMPACT_THRESHOLD_RATIO` in `session_engine/compaction.rs`; setting `compaction.thresholdPercent` 1–100, invalid treated as unset), `reserveTokens`, `keepRecentTokens`, `enabled`. `branchSummary` settings for tree switches. Events `compaction_start/end`.

## 15. Settings files (`~/.prime/agent/`)
Agent dir = `~/.prime/agent` or `PRIME_AGENT_CODING_AGENT_DIR` (`config.rs`). Project overrides in `<cwd>/.prime/agent`. File names seen in code: `settings.json`, `auth.json`, `models.json`, `keybindings.json`, `harness_state.json`, `mcp-connections.json`, `mcp-services.json`, `prime-inference-models-cache.json`, `telemetry.jsonl`, `skills/`, `prompts/`, `themes/` *(themes/prompts dirs inferred)*, `SYSTEM.md`, `APPEND_SYSTEM.md`, `AGENTS.md`. Daemon runtime files (`daemon.sock`, `recovery.jsonl`, logs) live elsewhere/inside the agent dir *(location inferred)*.
Settings keys (`crates/pa-core/src/settings/types.rs`, camelCase; unknown keys preserved; wrong types load as unset): onboardingShown/Completed, defaultProvider/Model/ThinkingLevel/ServiceTier, subagentDefaultModel, updateChannel, recentModels, auxiliaryModel, rlmMaxDepth, idleEvictionMinutes, transport, steeringMode, followUpMode, theme, compaction, autoRefine, harnessRefinements, agentTraces, factory, agentInbox, telemetry, branchSummary, retry, providerBackupModel, imageModel, decisionModel, pythonCellTimeoutMs (60000), bashAwaitTimeoutMs, autonomous, shellPath, quietStartup, shellCommandPrefix, npmCommand, mcpServers, mcpCatalogSources, packages, skills, prompts, themes, enableSkillCommands, bundledSkills, webSearchProvider, enableBuiltinSkills, terminal, images, allowedModels, treeFilterMode, chatDetail, thinkingBudgets, editorPaddingX, autocompleteMaxVisible, showHardwareCursor, emojiShortcodes, markdown, warnings, sessionDir, requestTiming.
Global-only keys (comments in types.rs): shellPath, mcpServers, mcpCatalogSources, webSearchProvider, sessionDir.
Edit via `/settings` or by hand; `prime-agent config` is for package resources only.

## 16. Install, packaging, update
- Install: `curl -fsSL https://app.primeintellect.ai/prime-agent/install.sh | sh`; Windows `irm .../install.ps1 | iex` (README). Source scripts `install-rust.sh`, `install.ps1`. Launcher `~/.local/bin/prime-agent`, payload `~/.local/share/prime-agent/` (header of install-rust.sh). Installer also retires the old TypeScript product (stops its daemon, npm uninstall).
- Update: `prime-agent update` / `/update`; channels stable and nightly (`--nightly`, `/nightly`, setting `updateChannel`); `--check`, `--force`, `--rollback` (previous version kept), local `--archive` + `--source`. Sessions and config untouched; restart afterwards. Homebrew handling exists in `pa-core/src/update/homebrew.rs`.
- Capability packages: `package install|remove|list|update` from git/npm/local sources (`pa-core/src/packages/`).
- Legacy migration: `docs/legacy-upgrade-contract.md` covers upgrades from TS v0.6.0–0.9.8; it says source comparison is not evidence that every upgrade path was tested.
- Operator tools: `status`, `doctor --fix`, `shutdown`, `incident`.

## 17. Config and environment variables
Seen in code (counts of use omitted):
- Paths: `PRIME_AGENT_CODING_AGENT_DIR`, `PRIME_AGENT_SESSION_DIR`, `PRIME_AGENT_DAEMON_SOCKET`, `PI_PACKAGE_DIR`, `PRIME_AGENT_MACHINES_DIR`.
- Behaviour: `PI_OFFLINE`, `PI_SKIP_VERSION_CHECK`, `PI_CACHE_RETENTION`, `PI_REQUEST_TIMING`, `PI_SHARE_VIEWER_URL`, `PI_OAUTH_CALLBACK_HOST`, `PI_STDIN_TIMEOUT_MS`, `PRIME_AGENT_TELEMETRY`, `PRIME_AGENT_MODEL`, `PRIME_AGENT_MODEL_PROVIDER`, `PRIME_AGENT_BASH_SHELL`, `PRIME_AGENT_BASH_COMMAND_PREFIX`, `PRIME_AGENT_BASH_AWAIT_TIMEOUT_MS`, `PRIME_AGENT_WEBSEARCH_PROVIDER`, `PRIME_AGENT_ALLOW_HTTP`.
- Python kernel: `PRIME_AGENT_KERNEL_PYTHON`, `PRIME_AGENT_KERNEL_VENV`, `PRIME_AGENT_KERNEL_STARTUP_RETRIES`, `PRIME_AGENT_KERNEL_STARTUP_BUDGET_MS`, `PRIME_AGENT_MAX_CONCURRENT_KERNEL_BOOTS`.
- Auth/services: `PRIME_API_KEY`, `PRIME_TEAM_ID`, `PRIME_AGENT_TRACES_API_KEY`, `PRIME_AGENT_TRACES_BASE_URL`, `PRIME_AGENT_A2A_TOKEN`, `PRIME_AGENT_INFERENCE_*_URL`, provider keys in §7.
- Update/install: `PRIME_AGENT_DOWNLOAD_BASE_URL`, `PRIME_AGENT_RELEASE_CHANNEL`, `PRIME_AGENT_RUST_PREFIX`, `PRIME_AGENT_RUST_INSTALLER_URL`, `PRIME_AGENT_UPDATE_*` timing knobs.
- Test/internal (not for users): `PRIME_AGENT_FAUX_SCRIPT`, `PRIME_AGENT_INTERNAL_*`, `PRIME_AGENT_TEST_*`.
- Truthy flag rule: only `1`, `true`, `yes` (`config.rs`).

## 18. Gaps and rough edges noticed
1. `docs/` has no user guide: no doc for slash commands, settings keys, keybindings, or session layout. README is short. Users must use `/hotkeys`, `help`, source.
2. README says `-r` opens the agents view; help says same; but `--resume` selector starting with `-` or `@` silently becomes bare (`args.rs` test). Easy to miss.
3. `prime-agent config` only configures package resources, though the name suggests all settings (`/settings` does that).
4. Removed commands (`daemon`, `manage`, `install`, `machine`) still reserve their names and only print hints; old scripts break.
5. `--list-models` / `--export` removed but still parsed to give errors. Fine, but undocumented in CHANGELOG head read.
6. Some settings are global-only (`mcpServers`, `shellPath`, `sessionDir`, `webSearchProvider`); project values are ignored silently *(inferred silent from comment "project overrides are ignored")*.
7. Default autonomous limits appear in help text; settings can use "unlimited" which can remove bounds.
8. Slash command table lists `/rename` as an alias of `/name` while CLI `rename` is a different (agent) command. Naming overlap.
9. Frontend contract: web/gateway use is only "intended design"; no remote transport ships.
10. Slack MCP uses another vendor's public OAuth client (consent screen may say "Claude"); Google MCP needs manual OAuth client setup.
11. Warning in README: no sandbox; model code runs with user permissions.
12. Mixed legacy naming in code: `PI_*` env vars and `PRIME_AGENT_CODING_AGENT_DIR` from the TS port next to `PRIME_AGENT_*`; two session-dir env names.
13. Telemetry is on by default with a notice (`telemetry.noticeShown`); opt-out via `telemetry off` or `PRIME_AGENT_TELEMETRY` *(default inferred from "on and off save the choice" and a notice setting)*.
14. I did not read: rpc/acp mode details, print/json output schemas, the TUI settings menu contents, full CHANGELOG, `skills/*` bodies beyond front matter, onboarding flow. Those sections are thin or inferred.
