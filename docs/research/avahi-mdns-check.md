# mDNS (avahi) check: host `mbpro` and the QEMU guest

Source: subagent `avahi-check`. Read-only. Taken on 2026-12-10.

## Host `mbpro`
- avahi and nss-mdns installed; `avahi-daemon` active and enabled.
- `systemd-resolved` active with mDNS off (avoids a conflict).
- `nsswitch`: `mdns_minimal [NOTFOUND=return]` before `resolve`/`dns`.
- `mbpro.local` resolves (192.168.1.172 and a global IPv6) via `avahi-resolve` and `getent`.
- Browse on `wlp2s0` saw one other host: an Android phone (`_nearbypresence._tcp`).
- **No `_ssh._tcp` advert from any machine**, so `mbpro` does not advertise SSH.
- Firewall: could not be read without root. **Not verified** that UDP 5353 is open.
  (Separately seen: `/etc/ufw/before.rules` accepts multicast mDNS 224.0.0.251:5353.)

## QEMU guest `omarchy-test`
- Same packages, daemon, nsswitch and resolved state.
- It uses QEMU user-mode (slirp) networking: 10.0.2.15 on `enp0s4`, behind NAT. Its mDNS never reaches
  the LAN, and the host cannot see it by mDNS. Use `127.0.0.1:2222` (SSH forward).

## Fix for the missing SSH advert (not run)
```sh
sudo cp /usr/share/doc/avahi/ssh.service /etc/avahi/services/   # or write an _ssh._tcp port 22 service file
sudo systemctl reload avahi-daemon
```
Firewall check: `sudo nft list ruleset | grep 5353`; if blocked, `sudo ufw allow 5353/udp`.
Other LAN machines need avahi + nss-mdns (Linux); Bonjour is built into macOS and Windows 10+.
The other machine was not tested.
