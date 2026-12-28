# lumi

Control your external monitor's brightness with the Mac's brightness keys, in sync with the MacBook's display. Open source: one Swift file, no menu bar icon, no settings, no permissions to grant.

<img src="overlay.png" width="308" alt="Black pill with a sun and a 16-step brightness bar">

- **Real brightness:** it sets the monitor's own backlight, it does not darken the picture.
- **In sync:** with the MacBook open, each press moves its display and the external monitor together, by the same step.
- **Native-looking slider, even with the MacBook closed:** macOS shows its brightness slider only for displays it controls itself, so with the lid closed you would see nothing. lumi reproduces the macOS 27 slider on the external monitor, with the monitor's real level.
- **Out of the way:** unplug the monitor and the keys go back to macOS.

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

## License

lumi is open source under the [MIT license](LICENSE): use it, change it and share it freely. Issues and pull requests are welcome, especially reports from other monitors and keyboards.
