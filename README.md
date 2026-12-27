# Fan Control

Omarchy bar widget that detects the fans in the machine, shows their speed, and
sets them manually or back to automatic.

- Left click (or Tab from another bar panel): panel with each fan's RPM, mode, a 0–100% slider and an Auto button
- Right click: every fan back to automatic
- Keys in the panel: ↑↓ select a fan, ←→ change speed by 5%, Enter/A back to auto, N rename, R refresh, Tab/Shift+Tab next/previous bar panel, Esc close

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
sudo ~/.config/omarchy/plugins/omarchy-fan-control/bin/fanctl install
```

`install` copies `fanctl` to `/usr/local/bin/fanctl` (root-owned) and adds
`/etc/sudoers.d/fanctl`, letting your user run only `fanctl set` / `fanctl auto`
without a password. Re-run it after changing `bin/fanctl`. `fanctl uninstall`
removes everything again.

## Telling fans apart

Motherboard chips number their fan headers but don't name them. Set one fan to
100%, see which one speeds up, then give it a name with the pencil button (or N).
Clearing the name brings the default back. Names are kept in
`~/.config/fanctl/names`.

## Settings after a reboot

The last setting of each fan (auto, or manual with its percentage) is saved in
`/var/lib/fanctl/settings`. `install` also enables `fanctl-restore.service`,
which reapplies them at boot. Fans are saved by chip and device, not by `hwmonN`
number, since those numbers can change between boots. To see what it did:
`journalctl -b -u fanctl-restore`.
