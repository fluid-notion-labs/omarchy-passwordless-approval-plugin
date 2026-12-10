# Research notes

Collected from the subagents and investigations of the VM-testing session (2026-12-10 / 11).
Each file says what is verified and what is not.

| File | Topic |
|---|---|
| [quickshell-polkit-queue.md](quickshell-polkit-queue.md) | Overlapping `pkexec` bug in Quickshell; patches in [quickshell-patches/](quickshell-patches/) |
| [portwatch-dev.md](portwatch-dev.md) | eBPF listener watcher (separate local repo) |
| [avahi-mdns-check.md](avahi-mdns-check.md) | mDNS state on the host and the QEMU guest |
| [prime-agent-shell-commands.md](prime-agent-shell-commands.md) | `!cmd` / `!!cmd` in prime-agent |
| [prime-agent-assay/](prime-agent-assay/README.md) | Feature and architecture assays of prime-agent (unverified) |
| [wifi-debugging-mbpro.md](wifi-debugging-mbpro.md) | Host Wi-Fi flakiness, from logs |

Also in this session: subagent `mem-writer` only saved a global memory
(`prime_agent_idea_clickable_commands`); it has no file.
