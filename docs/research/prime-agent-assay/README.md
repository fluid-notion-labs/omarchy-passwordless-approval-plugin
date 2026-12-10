# prime-agent assays (unverified)

Written by subagents `features-assay` and `architecture-assay` from a read-only look at
`/home/nick/Projects/nursery/prime-agent` (Rust workspace). **Nobody has read or checked these
files yet.** Treat every claim as unverified.

- `FEATURES.md`, plus `architecture.dot`, `command-routing.dot` (the Mermaid copy is inside `FEATURES.md`).
  Thin spots listed in its section 18: rpc/acp, the TUI settings menu, the full changelog.
- `ARCHITECTURE.md`, plus `crates.dot`, `runtime.dot`, `types.dot`.
- Render `.dot` files with Graphviz (`sudo pacman -S graphviz`, then `dot -Tsvg x.dot -o x.svg`). Not installed on the host.
- Both subagent sessions show status "error" in `rlm.list_subagents()`, but they sent their done
  messages and the files exist.
