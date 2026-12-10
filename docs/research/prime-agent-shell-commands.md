# prime-agent: running shell commands from the prompt

Source: subagent `shell-cmd-research` (read-only look at `/home/nick/Projects/nursery/prime-agent`).
Not independently re-verified. The subagent says it did not search exhaustively.

- `!cmd` and `!!cmd` at the start of the prompt (leading whitespace allowed) run the command
  directly, with no model turn. Bare `!` / `!!` is never sent as a prompt.
  (`pa-tui/src/bash_bang.rs:1-5`; the editor shows a `!` / `!! ` prefix.)
- `!cmd`: the daemon records a durable `bashExecution` row; `convert_to_llm` turns it into a user
  message "Ran `cmd` ..." so the model sees it on the **next** turn
  (`pa-core/src/session_engine/messages.rs:468-505`).
- `!!cmd`: same run and display, but `excludeFromContext=true`, so it is skipped
  (`messages.rs:498-500`; `pa-daemon/src/user_bash.rs:213-226,745-746`).
- Protocol command: `execute_bash {command, excludeFromContext?, transient?, runId?}`
  (`user_bash.rs:188`).
- Output is tail-truncated to the last 2000 lines and 50 KB (`user_bash.rs:26-30`). The stream window
  is 100 KB; truncated runs spill to a file (`fullOutputPath`).
- Settings: `shellPath` (global only), `shellCommandPrefix`; env `PRIME_AGENT_BASH_SHELL`,
  `PRIME_AGENT_BASH_COMMAND_PREFIX`.
- `bashExecution` rows count toward compaction (`compaction.rs:150`) and are readable with
  `rlm.session.messages(role="bashExecution")`.
- No `~cmd` prefix and no `/bash` slash command found.

Open observation: a `!pwd` the user ran was recorded in the transcript but I could not see it on the
next turn. Possible prime-agent bug, not investigated.
