# lumi

The Mac's brightness keys, working on external monitors too. One Swift file, no menu bar icon, no settings, no permissions to grant.

<img src="overlay.png" width="308" alt="Black pill with a sun and a 16-step brightness bar">

- **Lid open:** each press changes the built-in display and the external monitors together.
- **Lid closed:** each press changes the external monitors.
- **No external monitor:** the keys go back to macOS.

macOS shows its brightness overlay only for displays it controls itself, so lumi draws a copy of the macOS 27 one on the external monitor, showing the monitor's real level.

## Install

Needs an Apple Silicon Mac, the Xcode command line tools (`xcode-select --install`) and [m1ddc](https://github.com/waydabber/m1ddc), which talks to the monitor.

```sh
brew install m1ddc
git clone https://github.com/delsallorenzo/lumi.git
cd lumi
./install.sh
```

It starts at every login. `./uninstall.sh` removes it.

Quit MonitorControl or similar apps first, or each press may count twice.

## Commands

```sh
~/.local/bin/lumi --up      # one step up, without the keys
~/.local/bin/lumi --down    # one step down
~/.local/bin/lumi --test    # self-check, lists the external monitors
```

If the monitor does not change, look in `~/Library/Logs/lumi.log`: every press is logged with the level that was set. `FAILED` means the monitor did not accept the command over that connection (DDC).

## How it works

- `hidutil` turns the brightness keys into F18/F19 while an external monitor is connected, and lumi receives those as ordinary global hotkeys. That is why it needs no Accessibility permission.
- Logi Options+ sends F14/F15 instead. macOS already changes the built-in display on those, so lumi changes only the monitors.
- Monitors are set through `m1ddc`, the built-in display through Apple's private DisplayServices framework.

## Limits

- Used on one setup so far: MacBook Pro M1 Pro, macOS 27.3, Huawei MateView, built-in keyboard and a Logitech one with Logi Options+.
- It replaces any other `hidutil` key remapping you have.
- DisplayServices is private, so a macOS update could break the built-in display part.
