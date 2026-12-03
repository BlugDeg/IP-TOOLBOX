# IP-TOOLBOX

A small widget for the Windows 11 taskbar that shows your **local IPv4 address**, right next to the notification area (left of the `^` arrow).

![IP-TOOLBOX in the Windows 11 taskbar](docs/screenshot.png)

- Finds the arrow on its own, so it moves along when tray icons are added or removed.
- Shows which adapter the IP belongs to: `WLAN`, `LAN`, `VPN` or `VM`.
- **Left-click** switches adapters: Auto → WLAN → LAN → VPN → Auto …
- **Right-click** opens a menu: pick an adapter, copy the IP, refresh, exit.
- Updates right away when the network changes, and every 5 minutes as a fallback.
- Hides itself while a fullscreen app or game is in the foreground.
- No installation of extra software: plain PowerShell 5.1 with a bit of C# (compiled at start via `Add-Type`).

**Auto** shows the IP of the adapter your internet traffic currently goes through (the default route). With a VPN active, that is the VPN address.

## Requirements

- Windows 11, taskbar at the bottom of the screen
- Windows PowerShell 5.1 (built into Windows)

## Install

1. Download the repository (**Code → Download ZIP**) and unpack it, e.g. to `Documents\IP-TOOLBOX`.
2. Open PowerShell in that folder and run:

```powershell
Unblock-File .\*.ps1
powershell -ExecutionPolicy Bypass -File .\install-ip-widget.ps1
```

The installer copies the widget to `%LOCALAPPDATA%\IpWidget`, creates `IP-Widget.lnk` in your Startup folder and starts the widget right away. It starts via `conhost.exe --headless`, so no console window shows up at logon.

`Unblock-File` removes the "downloaded from the internet" mark. Without it, Windows (Smart App Control) may block the scripts.

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-ip-widget.ps1
```

Stops the widget and removes the Startup shortcut and `%LOCALAPPDATA%\IpWidget`. Your download folder stays untouched.

## Try it without installing

```powershell
powershell -ExecutionPolicy Bypass -File .\ip-widget.ps1
```

## Options

Pass them to `ip-widget.ps1`. To keep them for autostart, edit the defaults in the `param()` block at the top of `ip-widget.ps1` and run the installer again.

| Parameter | Default | Meaning |
|---|---|---|
| `-IntervalMinutes` | `5` | Fallback refresh interval |
| `-Margin` | `8` | Gap to the tray arrow in px (at 100 % scaling) |
| `-OffsetRight` | `300` | Distance from the right edge, only used if the tray can't be found |
| `-TextColor` | `#FFFFFF` | IP text colour (use `#000000` for a light taskbar) |
| `-LabelColor` | `#9A9A9A` | Colour of `WLAN` / `LAN` / `VPN` |
| `-FillColor` | `#2B2B2B` | Background of the box |
| `-BorderColor` | `#5C5C5C` | Border of the box |

## How it works

- Windows 11 has no API for custom taskbar elements anymore (deskbands were removed). The widget is a small borderless, always-on-top window placed over the taskbar.
- It reads the taskbar's buttons via UI Automation every 2 seconds and treats the right-hand group (arrow, tray icons, clock) as the tray. The widget sits left of it.
- The IP comes from a UDP socket "connected" to 8.8.8.8. No packet is sent; Windows only picks the source address of the default route.
- Adapter labels are guessed from the adapter type and keywords in the driver name (`WireGuard`, `Wintun`, `Hyper-V`, …).

## Known limitations

- If the taskbar is full of app icons all the way to the tray, the two groups merge and the widget ends up too far left.
- If the tray isn't detected, the tooltip says "Fallback". Set `-OffsetRight` then.
- A Windows update that rebuilds the taskbar can break the positioning. This applies to every tool of this kind.
- Only the primary taskbar, only at the bottom.
- The UI text is in German.

## License

[MIT](LICENSE)
