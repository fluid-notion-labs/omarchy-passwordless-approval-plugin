# Host Wi-Fi debugging (mbpro): findings from logs only

Not part of the plugin. Kept here as a record. **Nothing on the host was changed.**
Taken on 2026-12-11 from `journalctl` of boots -4 to 0. Hardware: Broadcom BCM4360 (Apple subsystem
106b:0134), out-of-tree `wl` driver (`broadcom-wl-dkms 6.30.223.271-50`), kernel `7.3.6-17-omarchy`
(same on all five boots), NetworkManager + wpa_supplicant, interface `wlp2s0`.

| Boot | Time (AWST) | Wi-Fi |
|---|---|---|
| -4 | Dec 10 22:05-22:24 | 2 scan failures, 2 `CONN_FAILED`, 5 disconnects. Not clearly the same fault. |
| -3 | Dec 10 22:25-22:34 | 2 `CONN_FAILED`, 4 disconnects. |
| -2 | Dec 10 22:34 to Dec 11 02:25 | Stable about 4 h (DHCP renewals every 15 min). Ends with `PM: suspend entry (deep)` at 02:25:18; **no resume was ever logged**. |
| -1 | Dec 11 05:21-05:25 | Broken from the start: 4x `ssid-not-found`, 7x `CONN_FAILED`, wpa_supplicant `Association request to the driver failed`, 2 scan failures. Kernel said nothing until `wl_cfg80211_scan: WLC_SCAN error (-22)` x2 at 05:25:06. |
| 0 | from 05:25:41 | Connected to `Nko`, ch 11, 65%. |

Reading:
- The laptop likely hung in suspend after boot -2 and was forced off. Boot -1 was a cold start after
  that, and Wi-Fi was still broken. So either the forced power-off did not fully reset the card, or
  the fault was elsewhere (router, channel). The logs cannot separate these.
- The network was in range during boot -1 (`Nko` 65% on 2.4 GHz, 47% on 5 GHz); the router was not checked.
- The kernel stayed quiet while the card failed. That fits "the card fails silently".
- Noise present on **every** boot, including good ones: `wl` UBSAN array-index-out-of-bounds in
  `wl_linux.c:1937` (`_wl_set_multicast_list`), a "field-spanning write" warning in
  `wl_cfg80211_hybrid.c:3139`, and NetworkManager "Too many open files in system" when it changes the MAC.
- No PCIe AER errors for 02:00.0. The card is in D0 with power control `on`.
  Wi-Fi powersave is already set in `/etc/NetworkManager/conf.d/omarchy-wifi-powersave.conf` (`wifi.powersave = 2`, which is "disable").

## Next time it fails, before rebooting
```sh
journalctl -k -b --no-pager | tail -60 > ~/wifi-fail-kernel.log
iw dev wlp2s0 scan | grep -c '^BSS'
pkexec sh -c 'rmmod wl && modprobe wl'
```
If a module reload fixes it, it is driver state. If not, try a full power-off and note the result.

Proposed, **not done**: a `systemd-sleep` hook that reloads `wl` around suspend (needs root; needs the user's go-ahead).
