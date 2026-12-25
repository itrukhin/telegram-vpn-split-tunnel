# Telegram Split Tunnel — hidemy.name VPN 3.0

Route **only Telegram** through the hidemy.name VPN on Windows, while all other traffic
goes directly to the internet.

The hidemy.name VPN 3.0 app keeps its built-in split tunneling disabled, so this setup
implements split tunneling at the OpenVPN level: the default gateway redirect is removed
and routes for Telegram IP ranges are added to the OpenVPN template. As a result, Telegram
works through the VPN tunnel, while everything else (websites, other apps) uses the real
connection. The manual full-VPN app (hidemy.name VPN 2.0) is left untouched and can still
be used as a normal full VPN.

## How it works

```
Telegram (149.154.160.0/20, 91.108.x.x, ...)  -->  VPN tunnel (TAP)  -->  hidemy.name server
Everything else (websites, other apps)         -->  Ethernet directly (real IP)
```

The setup consists of three parts:

1. `user.config` — enables auto-connect, minimizes to tray and stores Telegram CIDR lists.
2. `template_config.ovpn` — replaces `redirect-gateway def1` with `route ... vpn_gateway`
   entries for Telegram CIDRs only.
3. Scheduled task — starts the VPN app at logon with administrator rights, without a UAC prompt.

## Contents

| File | Description |
|---|---|
| [telegram-vpn-split-tunnel-guide.md](telegram-vpn-split-tunnel-guide.md) | Full step-by-step guide (Markdown) |
| [telegram-vpn-split-tunnel-guide.html](telegram-vpn-split-tunnel-guide.html) | The same guide as a formatted HTML page |
| [telegram-vpn-split-tunnel-setup.ps1](telegram-vpn-split-tunnel-setup.ps1) | Automation script: applies the whole setup in one run |

## Quick start (automated)

Run the script from the repository folder. It requires administrator rights and will
elevate itself automatically:

```powershell
powershell -ExecutionPolicy Bypass -File .\telegram-vpn-split-tunnel-setup.ps1
```

The script will:

- find `user.config` and patch it (auto-connect, space-in-certificate-name workaround,
  Telegram CIDR lists);
- patch the OpenVPN template (remove `redirect-gateway`, add Telegram-only routes);
- create certificate copies with a space in the name (workaround for an app bug);
- register the logon scheduled task (highest privileges, no UAC prompt);
- start the VPN and verify the routes.

## Undo (restore full VPN)

To make the VPN cover the whole internet again:

```powershell
powershell -ExecutionPolicy Bypass -File .\telegram-vpn-split-tunnel-setup.ps1 -Uninstall
```

Or follow section 10 of the guide: remove the scheduled task and restore the OpenVPN
template from its `.bak` copy.

## Requirements

- Windows 10/11 with administrator rights.
- hidemy.name VPN 3.0 installed (tested on 3.3.300.0).
- An active hidemy.name account.
- Telegram Desktop installed (any path — routing is IP-based).

## Notes

- Do not run hidemy.name VPN 2.0 and 3.0 at the same time — routes will conflict.
  For a full VPN, exit VPN 3.0 first, then start VPN 2.0 manually.
- The log line `SplitTunnelAppProvider: disabled for diagnostics` is expected on
  version 3.3.300.0 — the built-in split tunneling is disabled there and the route-based
  one is used instead.

## Telegram IP ranges

The routing list is taken from <https://core.telegram.org/resources/cidr.txt> (IPv4 only):

```
91.108.4.0/22, 91.108.8.0/22, 91.108.12.0/22, 91.108.16.0/22, 91.108.20.0/22,
91.108.56.0/22, 91.105.192.0/23, 149.154.160.0/20, 185.76.151.0/24
```
