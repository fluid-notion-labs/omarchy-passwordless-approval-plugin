# portwatch (eBPF listener watcher): subagent report

Source: subagent `portwatch-dev`, in the sibling repo `omarchy-portwatch-plugin`
(`/home/nick/Projects/omarchy/omarchy-portwatch-plugin`). **That repo is local only: no remote,
nothing pushed.** Commits there: `b71aeb2` (design note + first prototype), `11be3db`, `c4fd23d`,
`71ff7fb`, `43e5cad` (scope: TCP only for now). If you move machines, push or copy that repo.

Verified in the VM (`sudo python3 tests/test_portwatch.py` -> PASS, run twice; kernel 7.3.6, bpftrace 0.27):
- `tracepoint:sock:inet_sock_set_state` (TCP LISTEN) and a kprobe on `inet_bind`/`inet6_bind` (UDP) give the protocol.
- Host network namespace filter: `sk->skc_net->ns.inum == 4026531833`. Listeners inside `unshare -n` are not reported (TCP and UDP).
- Bound-only TCP sockets are not reported.
- Public TCP, public UDP and IPv6 `::` are reported; loopback is dropped.
- `::ffff:0.0.0.0` is normalised to `0.0.0.0`.
- Per-uid delivery by `SO_PEERCRED` (socket mode 0666, a root listener is not sent to uid 1000).
- A fresh `/proc/net` scan runs on each client connect (no pid/comm).
- 10 s dedupe by (uid, proto, addr, port).

Open:
- The UDP bind event fires before the bind succeeds; there is no UDP "listen" state.
- Real containers (Docker/Podman published ports) not tested.
- Only kernel 7.3.6 tried: `inet_bind` name stability and the cgroup bind hook are untried.
- `bpftrace` start latency not measured.
- No `ufw` logic yet. Scan events carry no process name.

Decisions: flavour A (bpftrace + Python), no Rust, no Rust nightly; TCP only for now.
Design note: `docs/DESIGN-BPF.md` in that repo.

Other research done in the main session (no subagent):
- **foxing** (Codeberg `aenertia/foxing` v0.10.1): an eBPF filesystem replication daemon, not a
  socket watcher. It uses libbpf + clang + bpftool, CO-RE/BTF, a ring buffer, and needs Linux 6.12+.
  Useful only as a packaging reference.
- **Omarchy language mix:** about 364 of the first ~400 `bin/` scripts are bash, 34 are Python, and
  no Rust or BPF was found in `/usr/share/omarchy` (not every package was checked). Its own polkit
  plugin ships a Python helper (`requester.py`).
- Omarchy has no built-in way for an app to request a firewall port; `ufw` is active (deny incoming;
  LocalSend 53317 allowed).
