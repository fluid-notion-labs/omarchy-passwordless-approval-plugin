# prime-agent architecture assay

Repo read: `/home/nick/Projects/nursery/prime-agent` (read-only; nothing was built or run). Workspace version 0.10.7 (`Cargo.toml`). Claims cite files; items marked **(inferred)** were not read directly. Graph sources: `crates.dot`, `runtime.dot`, `types.dot` (not rendered: no `dot`). Mermaid copies are inline below.

## 1. Overview

Prime Agent is a Rust terminal coding agent with a Python "REPL kernel" as its only model-facing execution tool. The product has four layers:

1. **Frontends**: `pa-tui` (interactive), print/json/rpc modes, ACP stdio and A2A HTTP. They speak the Daemon v7 JSONL protocol (`docs/frontend-contract.md`; `crates/pa-cli/src/mode.rs:9` lists `AppMode`: Interactive, Print, Json, Rpc, Acp, A2a, Daemon).
2. **Daemon** (`pa-daemon`): a *supervisor* process plus **one worker process per active session** (`crates/pa-daemon/src/main.rs`: subcommands `supervisor|worker`; `AGENTS.md` "Reliability model").
3. **Session engine** (`pa-core` + `pa-agent` + `pa-ai`): the turn loop, tools, prompt assembly, compaction, refinement, goals, kernel management.
4. **Python kernel** (`prime-agent-runtime/src/rlm`): a persistent IPython-like process; the model's only tool is `python_repl` (`AGENTS.md` "Surface contract": `bash`, `edit`, `python_repl`; the system prompt describes `bash`/`edit` as REPL skills). Code in the kernel calls back to the Rust host through typed **host requests**.

Sessions persist as append-only JSONL in `~/.prime/agent/sessions` (`crates/pa-daemon/src/paths.rs`), so a restarted supervisor can re-adopt them.

Enforced design rules (`AGENTS.md`): one owned area per crate; `pa-types` is the only shared crate; no reverse dependencies; `pa-cli` has no business logic; `unsafe_code = "forbid"` workspace-wide (`Cargo.toml:55`); pedantic clippy.

## 2. Workspace and crate layout

Workspace members (`Cargo.toml:1-14`): 11 `pa-*` crates. Other directories in the repo are **not** workspace members:

| Path | What it is | Evidence |
| --- | --- | --- |
| `crates/pa-*` (11) | The product | `Cargo.toml` members |
| `crates/chronicle-tree` | Standalone crate: temporal project tree, append-only event log, derived `head` cache. Own `Cargo.lock`; depends only on `crossterm`. Not used by any `pa-*` crate | `crates/chronicle-tree/README.md`, its `Cargo.toml` |
| `crates/devforge` | Separate workspace (core, tui, cli, gpui; sqlite, portable-pty). No `pa-*` deps | `crates/devforge/Cargo.toml` |
| `crates/pa-merida` | Empty (only `tmp/`) | `ls` |
| `vendor/crossterm` | Patched crossterm 0.28.1 via `[patch.crates-io]` (`Cargo.toml:17`). Patch: kitty-query probe window 250 ms instead of 2 s, plus `poll_opt`, `waker()` exports for the TUI reader thread | `vendor/crossterm/PRIME_AGENT_PATCH.md` |
| `jayjay/` | Third-party-origin project (hewigovens/jayjay, Apache-2.0): native GUI for Jujutsu with its own workspace (jayjay-core, jj-diff, GPUI shell, wasm review). Independent workspace, no link to `pa-*` found | `jayjay/README.md`, `jayjay/Cargo.toml` |
| `jayjay-appimage/` | Packaging (`PKGBUILD`) for jayjay | `ls` |
| `prime-agent-runtime/` | Python package `rlm` (the kernel runtime), `uv.lock`, tests | `prime-agent-runtime/src/rlm/*.py` |
| `skills/` | Bundled skills (markdown and Python) | `ls` **(contents not read)** |
| `docs/`, `scripts/`, `packaging/`, `.changes/` | Docs, scripts, packaging, changelog fragments | `ls` |

### Crate table (derived from each `Cargo.toml`; matches `AGENTS.md` Crates table)

| Crate | Role | Workspace deps | Main contents |
| --- | --- | --- | --- |
| `pa-types` | Shared wire + domain vocabulary, serde only | none | `ai` (messages, usage, stream events), `session` (`FileEntry`, `SessionHeader`), `daemon` (commands, outbound frames, framing codec, plane table, tickets, update-flow FSM types), `goal`, `inbox_notice`, `slash_commands`, `incident`, `themes`, `platform` (`crates/pa-types/README.md`) |
| `pa-telemetry` | Events, sinks, background delivery worker | none | `client.rs`, `sinks/`, `events.rs`; `rename_onto` primitive |
| `pa-agent` | Provider-independent agent loop | none | `Agent`, `AgentTool`, `ModelStream`, `AgentEvent`, `AbortSignal`, `scripted` provider |
| `pa-factory` | Factory machine directory format: loader, type checker, validator, compiler, converter | none | `machine.rs`, `compile.rs`, `load/`, `library/`, `limits.rs` |
| `pa-ai` | LLM providers, model registry, streaming | `pa-types` | `providers/` (anthropic, openai_completions, openai_responses, openai_codex_responses, google*, bedrock, mistral, azure, faux), `oauth/`, `models_generated.rs` |
| `pa-models` | Live model catalog and transports | `pa-ai`, `pa-types` | `fetch`, `cache`, `bundled`, `pinning`, `prime_inference` |
| `pa-core` | **Session engine** | `pa-types`, `pa-ai`, `pa-models`, `pa-agent`, `pa-telemetry`, `pa-factory` | `session_engine/`, `kernel/`, `tools/`, `session/`, `refinement/`, `mcp/`, `settings/`, `auth/`, `cron/`, `autonomous/`, `goals.rs`, `platform/`, `packages/`, `skills/`, `prompts/` |
| `pa-daemon` | Supervisor, workers, wire serving | `pa-types`, `pa-core`, `pa-agent`, `pa-ai`, `pa-telemetry` (dev: `pa-models`) | `supervisor/`, `worker/`, `agent_engine/`, `rlm_children/`, `rlm_ledger/`, `acp/`, `a2a/`, `session_store/`, `a2a`, `peer*`, `journal.rs` |
| `pa-tui` | Terminal UI and daemon-wire client; does **not** link the engine | `pa-types`, `crossterm` | `chat/`, `editor/`, `daemon_client/`, `agents_view*`, `factory_view/`, `direct_transport.rs` |
| `pa-cli` | `prime-agent` binary, composition root | `pa-types`, `pa-core`, `pa-ai`, `pa-agent`, `pa-daemon`, `pa-tui`, `pa-telemetry`, `pa-factory` (dev: `pa-models`, `crossterm`) | arg parsing, modes, login flows, `daemon_client.rs`, `factory_command.rs`, `self_update.rs` |
| `pa-perf` | Perf corpora + pty bench harness (dev/CI only) | `pa-types`, `pa-core`, `pa-daemon` | `bench/`, `corpus/` |

Observation: `AGENTS.md` lists `pa-daemon -> pa-models` as a normal dependency; `crates/pa-daemon/Cargo.toml` has it only as a dev-dependency. Also `pa-daemon/README.md` is a very long single-line scope text; `pa-agent/README.md` names a `ToolDispatcher` trait, but the code exposes `AgentTool` (`crates/pa-agent/src/types.rs:532`) and `ModelStream` (`stream.rs:195`); no `ToolDispatcher` was found by grep in `pa-agent/src` (README looks stale).

```mermaid
graph TD
  cli[pa-cli] --> tui[pa-tui]
  cli --> daemon[pa-daemon]
  cli --> core[pa-core]
  cli --> factory[pa-factory]
  cli --> agent[pa-agent]
  cli --> ai[pa-ai]
  cli --> telemetry[pa-telemetry]
  daemon --> core
  daemon --> agent
  daemon --> ai
  daemon --> telemetry
  perf[pa-perf] --> daemon
  perf --> core
  core --> agent
  core --> ai
  core --> models[pa-models]
  core --> factory
  core --> telemetry
  models --> ai
  ai --> types[pa-types]
  tui --> types
  tui --> crossterm[vendor/crossterm]
  core --> types
  daemon --> types
  cli --> types
```

## 3. Key types and how they relate

(Graph: `types.dot`.)

**pa-agent (loop layer, provider-independent)**
- `Agent` (`agent.rs:852`): runs the loop, holds steer/follow-up queues (`QueueMode`), `reserve_idle` guard. Emits `AgentEvent` (`types.rs`: `AgentStart` ... `AgentEnd`).
- `trait ModelStream` (`stream.rs:195`): `next_event`, `result`, `close`. `StreamFn` = factory `(Model, LlmContext, StreamRequestOptions) -> Box<dyn ModelStream>`.
- `trait AgentTool` (`types.rs:532`): `name/description/parameters/execute(self: Arc, id, params, AbortSignal, on_update)`; optional `execution_mode` (`ToolExecutionMode`).
- `AbortController` / `AbortSignal` (`abort.rs`).

**pa-core (engine layer)**
- `SessionEngine` / `AgentSession` (`session_engine/engine.rs:135`, config at `:27`): owns an `Agent`, the session file writer, the kernel, settings, compaction, refinement, goals, and inbox.
- `ToolDefinition` + `ToolDefinitionBridge` (`tools/tool_definition.rs`, `session_engine/tool_bridge.rs`): adapts a pa-core tool to `AgentTool`. Tools: `python_repl` plus internal `rename`/`stdout` (`tools/mod.rs`, `AGENTS.md`).
- `provider_adapter` (`session_engine/provider_adapter.rs`): bridges `pa-ai` streams into pa-agent's `StreamFn` by a **JSON round-trip** (`json_round_trip`), because pa-agent has no dependency on pa-types/pa-ai.
- `ReplKernelManager` (`kernel/manager/mod.rs:453`) and `IpythonKernelProvisioner` (`kernel/provisioner.rs:168`): spawn/revive the Python process, run cells, snapshot/restore namespace (`kernel/state_snapshot.rs`).
- `kernel::protocol::{Request, Event}` (`kernel/protocol.rs`, protocol version 3): the Rust side of the REPL wire.
- `HostRequestHandlers` (`kernel/shared.rs:403`): map from request-type string to async handler `HostHandlerFn`. `trait HostRequestHandler` (`:379`).
- `trait RlmSubagentHost` (`session_engine/rlm_host.rs:212`): the seam for `rlm.spawn/create_session/list_subagents/collect/delete_subagent`; `RlmHostBridge` (`:541`) registers the handlers; `NoRlmChildren` is the null impl.
- `HarnessState`, `RefinementKind {Prompt, Memory, Skill, Subagent, Factory}`, `HarnessScope {Local, Global}` (`refinement/mod.rs`).
- `SessionManager` (`session/manager.rs`): the JSONL writer; entries are `pa_types::session::FileEntry` (`pa-types/src/session.rs:354`).
- `McpManager` (`mcp/`): host-side config/OAuth for MCP; protocol runs kernel-side.
- `AutonomousDriver` trait (`autonomous/`), `AgentCronJobStore` (`cron/`).

**pa-daemon (service layer)**
- `trait SessionEngine` (`engine.rs:45`): the worker's turn contract. `AgentSessionEngine` (`agent_engine.rs`) implements it over `pa_core::SessionEngine`; `engine/scripted.rs` is a test engine.
- `TurnRunner` (`worker/turn.rs`): loop that admits queued items, runs the engine, settles. Lanes/priorities: `QueueLanes`, `QueuedItem`, `QueuePriority` (`worker/queue.rs`).
- `SessionCore`, `EventPump`, `ConnectionSink`, `OutboundFrame` (`worker/`): per-session state and client fan-out.
- `SupervisorOptions`, `run_supervisor` (`supervisor.rs`, `supervisor/*`): accept loop, `adoption`, `worker_lifecycle`, `supervision` (restart/backoff).
- `SupervisorLink` (`supervisor_link.rs`): worker -> supervisor requests (separate JSONL socket per command).
- `SupervisorChildSessions` (`rlm_children.rs`): daemon impl of `RlmSubagentHost`.
- `RlmSpawnLedger` (`rlm_ledger.rs`), `WorkerDescriptor` (`descriptor.rs`), usage ledger (`usage_ledger.rs`), recovery journal (`journal.rs`).

**pa-types (wire)**: `DaemonCommand` (tagged `type`, snake_case), `DaemonOutbound`, `DaemonEventMeta`/`DaemonEventCursor`, `DaemonWorkerDescriptor`, peer ticket/grant types, `FileEntry`, `GoalState` (`docs/frontend-contract.md` sections 1, 4, 5).

```mermaid
classDiagram
  class SessionEngine_daemon { <<trait>> pa-daemon }
  class AgentSessionEngine
  class AgentSession { pa-core }
  class Agent { pa-agent }
  class AgentTool { <<trait>> }
  class ModelStream { <<trait>> }
  class ToolDefinitionBridge
  class ReplKernelManager
  class HostRequestHandlers
  class RlmSubagentHost { <<trait>> }
  class SupervisorChildSessions
  class SessionManager
  class TurnRunner
  AgentSessionEngine ..|> SessionEngine_daemon
  AgentSessionEngine --> AgentSession
  TurnRunner --> SessionEngine_daemon
  AgentSession --> Agent
  AgentSession --> SessionManager
  AgentSession --> ReplKernelManager
  Agent --> ModelStream
  Agent --> AgentTool
  ToolDefinitionBridge ..|> AgentTool
  ReplKernelManager --> HostRequestHandlers
  HostRequestHandlers --> RlmSubagentHost
  SupervisorChildSessions ..|> RlmSubagentHost
```

## 4. Process model

(Graph: `runtime.dot`.)

- **Supervisor** (`pa-daemon supervisor --socket --agent-dir`): listens on a Unix socket (named pipe planned: `socket.rs` comment; transport traits in `pa_types::platform::transport`). Spawns workers, supervises restarts with bounded attempts/backoff (`supervisor/supervision.rs`: `MAX_CONSECUTIVE_FAILURES`, `STABLE_LIFETIME_MS`), persists worker descriptors under `<agent-dir>/daemon-workers/<socket-key>/<workerId>.json` (`descriptor.rs`) so a new supervisor can adopt live workers (`supervisor/adoption.rs`). Roster, saved-session catalog, spawn ledger, usage ledger and the factory overview are supervisor-owned.
- **Worker** (`pa-daemon worker`, config via env `WORKER_*` constants in `worker/env.rs`): one process, one session. Owns the append-only store, queue lanes, event sequencing and turn execution (`worker.rs` doc). Workers self-register with the supervisor (`registration.rs`) and re-register with backoff after a supervisor restart. A worker may passivate when idle (`SessionEngine::can_passivate_worker`, asks supervisor for graceful stop).
- **Kernel**: each worker's engine owns a Python subprocess running `rlm.repl` (`prime-agent-runtime/src/rlm/repl.md`). The venv is provisioned by pa-core (`kernel/bootstrap/venv`; the host kernel here lives in `~/.prime/agent/kernel-venv` **(inferred from tracebacks, not from the repo)**). Env for the interpreter refuses executable search paths inside the opened repo (`kernel/python_env.rs`).
- **Sessions vs children**: an RLM child (`rlm.spawn`) is a **full separate worker process/session**, created by the parent worker asking the supervisor (`rlm_children.rs` doc: "each child runs in its own supervised worker process"). Parent/child edges are recorded in the spawn ledger and the parent registry. `rlm.create_session` creates another depth-0 session. A depth limit applies (`DEFAULT_RLM_MAX_DEPTH`, `agent_engine.rs`).
- **Frontends**: TUI/CLI connect to the supervisor socket (JSONL). For streaming they can ask for a **direct-attach ticket** and connect to the worker socket directly (`peer_tickets.rs`, `pa-tui/src/direct_transport.rs`). ACP and A2A modes are daemon *clients* that translate to/from the wire (`acp/daemon.rs`, `a2a/mod.rs`).

```mermaid
flowchart LR
  UI[pa-tui / print / ACP / A2A] -- JSONL v7 --> SUP[supervisor]
  UI -. direct attach ticket .-> W1
  SUP -- spawn / adopt --> W1[worker: session A]
  SUP --> W2[worker: child session B]
  W1 -- supervisor link --> SUP
  W1 --> K[python kernel rlm.repl]
  K -- host_request --> W1
  K --> MCP[MCP servers]
  W1 --> LLM[(provider HTTP)]
  W1 --> DISK[(~/.prime/agent)]
  SUP --> DISK
```

## 5. Data flow of one user turn

1. **Frontend -> supervisor**: client sends a `DaemonCommand` `prompt` (or `steer`/`follow_up`) with `activeSessionId` (frame format: `docs/frontend-contract.md` s.1, s.3). The supervisor routes it to the worker socket, or the client already attached directly.
2. **Admission** (worker): `prompt_admission.rs` and `worker/queue.rs` put the item on a lane (`QueueLanes`); busy sessions queue or steer.
3. **TurnRunner** (`worker/turn.rs`) takes a batch (`gather_delivery_batch`), calls `SessionEngine::prompt` (trait in `engine.rs`); `AgentSessionEngine` forwards to `pa_core` `AgentSession`.
4. **Context build**: system prompt in layers (static layer files + dynamic tail), plus the separate `[harness-digest]` user message delivered at cold boundaries (`session_engine/harness_digest.rs`; `AGENTS.md` "System prompt structure").
5. **Model call**: `pa-agent` loop requests a `ModelStream` through `StreamFn`; the provider adapter converts to `pa-ai`, which streams over HTTPS. Retry/failover live in `session_engine/provider_retry.rs`, `provider_failover.rs`, `auto_retry/`.
6. **Streaming back**: `AssistantMessageEvent`s become `AgentEvent`s -> `EngineEvent` -> worker `EventPump` -> `session_event` frames (with `DaemonEventMeta` sequence/cursor, replay buffer) to attached clients.
7. **Tool call**: the loop dispatches `python_repl` -> `ToolDefinitionBridge` -> `ToolDefinition` (`tools/ipython.rs`) -> `ReplKernelManager::execute` -> `Request::Execute{code}` on the kernel's stdin (JSONL).
8. **In the kernel**: the cell runs in the persistent namespace. stdout/stderr/result/display events stream back (`kernel/protocol.rs` `Event`). Calls such as `rlm.spawn`, `goal.create`, `mcp.config` send an `Event::HostRequest{id, data{type,...}}`.
9. **Host request**: `Inner::handle_host_request` (`kernel/manager/host_requests.rs:56`) answers `rlm.end_turn` itself, otherwise looks up the handler by `type` in `HostRequestHandlers`; unknown -> error `host request type "X" is not available in this session`. Reply is `Request::HostReply`.
10. **Cell settle**: `Event::Done` -> tool result (text, images/videos as `ToolContentBlock`) -> back into the model context; loop continues until the model stops without tool calls (or `rlm.end_turn`). Long cells can be **detached** to background and complete later via inbox notices (`kernel/shared.rs` `DetachedCell`, `CellWake`).
11. **Persist**: messages and tool rows are appended to the session JSONL by `SessionManager` as the turn goes. At turn boundary: compaction arms (`auto_compaction.rs`, `session_engine/compaction*.rs`), goal continuation, auto-refine check, inbox delivery.

```mermaid
sequenceDiagram
  participant C as Client (TUI)
  participant S as Supervisor
  participant W as Worker (TurnRunner)
  participant E as AgentSession + pa-agent loop
  participant M as LLM provider
  participant K as Python kernel
  C->>S: command prompt
  S->>W: route (worker socket)
  W->>E: SessionEngine::prompt
  E->>M: stream request (context + tools)
  M-->>E: assistant events (python_repl call)
  E-->>W: EngineEvent
  W-->>C: session_event frames
  E->>K: Request::Execute(code)
  K-->>E: stdout / result events
  K->>E: HostRequest {type: rlm.spawn ...}
  E->>E: HostRequestHandlers.get(type)
  E-->>K: HostReply
  K-->>E: Done
  E->>M: next request with tool result
  M-->>E: final message
  E-->>W: settle
  W-->>C: agent_end
```

## 6. IPC and host-request mechanisms

| Channel | Format | Parties | Evidence |
| --- | --- | --- | --- |
| Client <-> supervisor | JSONL over Unix socket / named pipe, Daemon v7 (`DAEMON_PROTOCOL_VERSION=7`), handshake `daemon_hello`, command envelope with `id`/`clientId` | frontends <-> supervisor | `docs/frontend-contract.md` s.1; `pa-types/src/daemon/*` |
| Supervisor <-> worker | "private-frame codec of the worker socket" (`daemon::framing` in pa-types); worker commands `DaemonWorkerCommand` | supervisor, worker, direct clients | `pa-types/README.md`; `pa-daemon/src/framing.rs` |
| Worker -> supervisor | separate JSONL socket per command (so slow requests don't block roster/message admission) | worker | `supervisor_link.rs:1` |
| Worker <-> worker | direct `worker_deliver_message` on target socket with single-use `worker`-purpose grants; supervisor-routed `send_message` is the fallback | agent_message.send | `pa-daemon/README.md` |
| Direct attach | supervisor issues ticket (worker socket path + identity + single-use grant, 10 s TTL); grant is pushed into worker memory first and burned on first use | client -> worker | `peer_tickets.rs:1-12` |
| Host <-> kernel | newline JSON; requests on kernel stdin, events on a private dup of fd 1; protocol v3; `host_request`/`host_reply` pairs by id; `bash_activity`, `factory_activity`, `mcp_status`, `snapshot`, `restore`, `interrupt`, `shutdown` | worker <-> Python | `kernel/protocol.rs`, `rlm/repl.md` |
| Kernel -> host typed requests | `HostRequestHandlers` registry; types seen in source include `rlm.spawn`, `rlm.collect`, `rlm.list_subagents`, `rlm.delete_subagent`, `rlm.create_session`, `rlm.find_models`, `rlm.rename`, `rlm.progress.note`, `rlm.inbox.read/count`, `rlm.active_subagent_count`, `goal.create/get/complete`, `compact.run/status`, `refine.run/status`, `agent_message.send`, `agent_message.list_agents`, `agent_observe.{get,list,recent,session_messages}`, `mcp.config/refresh/begin_login/list_*`, `factory.compile`, `rlm.end_turn` (grep of string literals under `pa-core/src` and `pa-daemon/src`; not every name is a handler) | `kernel/shared.rs:403` |
| Hooks per session | handlers are *registered per engine*; a session that does not register one (e.g. a scripted or kernel-only context) answers "not available in this session" | | `host_requests.rs:90-96` (this is exactly what happened to a `rlm.active_subagent_count` call in the assay session's own REPL) |

## 7. Persistence

Root: `~/.prime/agent` (`CONFIG_DIR_NAME=".prime/agent"`; override `PRIME_AGENT_CODING_AGENT_DIR`; sessions override `PRIME_AGENT_SESSION_DIR`) - `pa-daemon/src/paths.rs`.

| What | Where | Writer | Notes |
| --- | --- | --- | --- |
| Session transcript | `sessions/**/*.jsonl` (one `FileEntry` per line: header, messages, tool_started/progress, thinking/service-tier changes, compaction, custom...) | worker `SessionManager` | append-only; crash repair, migration (`CURRENT_SESSION_VERSION`) in `pa-core/src/session/`; branching via a tree (`session/tree.rs`); archive dir `sessions-archive/` |
| Worker descriptors | `daemon-workers/<socket-key>/<workerId>.json` + `supervisor-config` | supervisor | adoption after restart |
| Recovery journal / orphan journal | `<workerId>.recovery.jsonl`, `<workerId>.orphans.jsonl` | worker | `journal.rs`, `kernel/orphan_journal.rs` |
| RLM spawn ledger | one append-only JSONL per sessions dir (spawn/rename/delete); atomic `O_APPEND` writes | supervisor | `rlm_ledger.rs:1-15` |
| Usage ledger | `usage-ledger/<session-id>.jsonl`, keyed by entry id; supervisor sole writer | supervisor | totals include children incl. tombstones (`usage_ledger.rs:1`) |
| Harness state (continual harness) | `<agent-dir>/harness/harness_state.json` (global) and session artifact dir (local); `refinement_history.jsonl` | Python `rlm.harness` and Rust `refinement/` | file lock + stale-lock logic (`harness.py` `_LOCK_*`), cache per (path, scope); kinds `prompt, memory, skill, subagent, factory` |
| Kernel namespace snapshot | snapshot + manifest in session artifacts (`dill`) | kernel on host `snapshot` request | skips oversized/unpicklable names (`repl.md`) |
| Scheduled jobs / heartbeats | `scheduled-jobs.json` partitions in session artifacts, cross-process locking, mode 0600 | `pa-core/src/cron/store` | |
| Auth | auth store JSON, locked, 0600, atomic | `pa-core/src/auth/storage.rs:1` | OAuth for providers and MCP |
| Settings | `settings/` (global + project merge) | pa-core | `allowedModels` etc. |
| Logs | `logs/` incl. `agent.jsonl` | daemon | `paths.rs:logs_dir`, `pa-types/incident` |
| Client/agent inbox | `inbox.jsonl` (+`.tmp`) | worker/kernel | `session_engine/inbox.rs` **(file path inferred from string grep)** |
| Goal state | persisted via `goal_state_persist.rs` | worker | |

## 8. Continual harness and refinement pipeline

- **Store**: entries of kinds prompt / memory / skill / subagent / factory with scope local (session) or global (`refinement/mod.rs:10-60`; Python mirror `rlm/harness.py`).
- **Digest**: at cold context boundaries (session start, resume, compaction head) pa-core renders a ranked summary of the merged global+local state as the `[harness-digest]` user message (`session_engine/harness_digest.rs`, ranking in `refinement/ranking.rs`).
- **Agent-driven edits**: Python `rlm.harness.create_memory/...` write the store directly under a file lock.
- **Refinement run** (`refine.run`, `/refine`, or `refine` daemon command): `planner.rs` builds an LLM request (system prompt `REFINEMENT_SYSTEM_PROMPT`, harness overview capped at 40 entries per kind), model returns a `RefinementProposal`; `executor.rs` **re-reads the store, applies the proposal, records the result**; `session_engine/refine.rs` flows plan -> re-read -> apply -> persist and appends audit rows (custom types `prime-agent.refinement`, `refinement_outcome`, model-facing `refinement_notice`). Rollback is a proposal derived from a past refinement id (`rollback_proposal`). Refinement ids: `refine_<timestamp>`.
- **Auto-refine**: after compaction, a trigger arms (`auto_refine_trigger.rs`, `daemon compact_autorefine.rs`). Gates: cooldown, branch version, in-flight guard. In the daemon the round **spawns a refinement child session** (`refine_children.rs`, `worker/refinement.rs`) whose reply applies the edit; in print mode the review runs inline.
- **Wire**: `refine_complete`/`refine_failed` session events (`docs/frontend-contract.md` s.4).

## 9. MCP integration

- Split by design: **protocol runs kernel-side in Python** (`rlm/mcp.py`, `mcp_base.py`: stdio/HTTP clients opened on demand, `list_tools`, `call_tool`, plugin catalog, `status`); **the Rust host never spawns MCP servers** (`pa-core/src/mcp/mod.rs`, README).
- Host side serves `mcp.config` (resolve connection from settings `mcpServers`), `mcp.refresh`, `mcp.begin_login`, catalog/connection views, and the full OAuth stack (RFC 9728 discovery, dynamic registration, PKCE, local callback server, token refresh) persisting credentials into the shared auth store (`mcp/oauth*.rs`, `login.rs`, `connection_store.rs`).
- The daemon exposes connection status via `mcp_connections.rs`, using the kernel `mcp_status` request.
- Built-in integrations are gated by auth status (disabled-skill overrides). ACP clients can pass MCP servers (`acp/mcp.rs`).

## 10. Factory state machines

- **Format / compiler (Rust)**: `pa-factory` loads a machine directory (`machine.toml`, `prompts/`, `rubrics/`, `nodes/*.py`), type-checks params/outputs, validates, and compiles to a canonical v1 spec (`crates/pa-factory/README.md`). Same code serves CLI `prime-agent factory validate|compile|convert|list` and the `factory.compile` host request.
- **Executor (Python)**: `prime-agent-runtime/src/rlm/factory.py` (8075 lines) runs machines **in kernel memory**: spawns agent states as RLM children via `rlm.spawn` (so the daemon model allowlist applies per spawn), python states as functions; child outputs checked via `rlm.factory.emit`. Bundled machines: `rlm/machines/{builder,pr-manager,review-sweep}`.
- **Host bridge**: `session_engine/factory_host.rs` exposes `factory.graph/status/watch/run/stop/resume` to the daemon/TUI through an out-of-band `factory_activity` kernel frame (like `bash_activity`), preflights models, and the supervisor provides an all-session `overview` (`supervisor/factory_overview.rs`). Run records are durable under owner artifact dirs and re-armed on boot (`boot_arm_persisted_runs`, `repl.md`/`Request::Execute.runtime_bootstrap`).
- Harness `factory` kind entries store validated specs (`harness.py` `check_factory_spec`).

## 11. Security boundaries

Read evidence only; this is not an audit.

1. **No `unsafe`** in workspace code (`Cargo.toml:55`); vendored crossterm is patched separately.
2. **Local-user trust**: the daemon socket and state dirs are restricted to the owner (`paths.rs ensure_dir` restricts permissions best effort; `platform/perms.rs` private modes 0600/0700; `socket_identity`; connection to another user's socket counts as "live", never unlinked - `socket.rs:can_connect`). No remote listener: `pa-daemon` "does not serve WebSocket or SSE itself" (`docs/frontend-contract.md` s.2). A2A mode has an HTTP surface with "gates" (`a2a/http.rs`, **not read in detail**).
3. **Direct attach**: single-use, 10 s TTL tickets, grants burned on first use; session-plane command gating on peer links (`peer_tickets.rs`, `pa-types daemon::plane`). Disclosed gap: client-owned worker ticket refusal not ported (`peer_tickets.rs:13-14`).
4. **Model allowlist** (`allowedModels`): fail-closed; unreadable settings => every resolution fails (`model_allowlist.rs`). Enforced per `rlm.spawn` too.
5. **Credentials**: auth store 0600, locked, atomic; OAuth tokens bound to endpoint; telemetry never carries prompt/session/file content (`AGENTS.md`).
6. **Kernel is not a sandbox**: model-authored Python runs with the user's privileges, in-process with the runtime. Guards are behavioural: read-before-edit/external-change guard via audit hook (`rlm/file_guard.py`), interpreter env refuses executable search paths inside the opened repo (`kernel/python_env.rs`), protocol channel isolation (private fd dup; fd 0 rebound to /dev/null so user `input()` cannot eat frames), size caps on snapshot/display/host payloads, interrupt handling. Subprocess jobs use their own process groups (`rlm.bash`); orphan journal reaps leftovers (`kernel/orphan_journal.rs`, `boot_reap.rs`).
7. **Worker env hygiene**: `strip_inherited_worker_env` and `WORKER_TOKEN_ENV`-style per-worker auth outcome (`worker/env.rs`, `connection.rs AuthOutcome`) **(details inferred)**.
8. **Supply chain**: `deny.toml` + `make deny`; new dependencies are "architectural changes" (`AGENTS.md`). Vuln reports: `SECURITY.md`.
9. **Platform wall**: all OS-specific process/file/lock behaviour behind `pa-core::platform` (`platform/mod.rs`).

## 12. Gaps and uncertainties

- Not read in depth: `pa-tui` internals, `pa-cli` login/update flows, `a2a/http.rs` gates, `skills/` contents, `jayjay` and `devforge` (only manifests/READMEs), pa-ai provider code.
- Whether `crates/pa-merida` is a placeholder is inferred from its empty contents.
- Exact handler registration list was not enumerated; the table in s.6 comes from string-literal grep.
- Several READMEs/doc comments reference a prior TypeScript product ("TS parity"); the Rust crates are a port, which explains wire-shape choices (camelCase JSON, `preserve_order`) (`Cargo.toml` serde_json comment).
