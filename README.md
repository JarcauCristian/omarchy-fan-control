# Fans (scr4pp.fans)

Omarchy bar widget that detects the fans in the machine, shows their speed, and
sets them manually or back to automatic.

- Left click: popup with each fan's RPM, mode, a 0–100% slider and an Auto button
- Right click: every fan back to automatic

## Backends (`bin/fanctl`)

| Backend   | Machines                                   | Control through                    |
|-----------|--------------------------------------------|------------------------------------|
| hwmon     | desktops and most laptops (nct67xx, it87, dell_smm, asus, amdgpu…) | `pwmN` / `pwmN_enable` |
| framework | Framework laptops (cros_ec)                | `framework_tool` (`framework-system`) |
| thinkpad  | ThinkPads                                  | `/proc/acpi/ibm/fan` (`fan_control=1`) |

## Setup for speed control

Reading speeds needs nothing. Setting them needs root once:

```bash
sudo pacman -S --needed framework-system   # Framework laptops only
sudo ~/.config/omarchy/plugins/scr4pp.fans/bin/fanctl install
```

`install` copies `fanctl` to `/usr/local/bin/fanctl` (root-owned) and adds
`/etc/sudoers.d/fanctl`, letting your user run only `fanctl set` / `fanctl auto`
without a password. Re-run it after changing `bin/fanctl`. `fanctl uninstall`
removes both.
