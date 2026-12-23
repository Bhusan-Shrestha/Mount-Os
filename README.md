# MountOS 26

A small remix of Ubuntu 26.04 LTS Desktop: GNOME with a dark, mac-like layout,
Brave as the browser, GNOME Software with snap support, and fewer background services.

## Build

    sudo apt install xorriso curl gpgv ubuntu-keyring git cpio
    ./build.sh

If you already have the Ubuntu ISO, type its path when asked. Press Enter to
download it. The new ISO lands in `out/`. No root is needed to build it.

## ISO size

The build drops the seven non-English language layers and the offline NVIDIA
driver packages. On an NVIDIA machine, leave "third-party drivers" unticked in
the installer and run `sudo ubuntu-drivers install` afterwards, or build with
`KEEP_NVIDIA=1 ./build.sh`.

## What it does

| When | What happens |
|---|---|
| Build | Verifies the official ISO, adds `autoinstall.yaml` and `/extra` |
| Install | Copies `rootfs/` onto the new system and applies branding |
| First boot (needs internet) | Installs the new tools, removes the extras, then never runs again |

## Change it

- Apps to add or remove: the `add` and `remove` lists in `rootfs/usr/local/sbin/distro-first-boot`
- Look and dock: `rootfs/etc/dconf/db/local.d/00-mountos`
- Wallpapers listed in Settings: `rootfs/usr/share/gnome-background-properties/mountos.xml`
- Logo and default background: `rootfs/usr/share/mountos/` (source art in `branding/`)
- Mountain photos: `rootfs/usr/share/mountos/photos/`, with authors and licences in `CREDITS.txt`
- Terminal: the `Ptyxis` sections in `rootfs/etc/dconf/db/local.d/00-mountos` (XTerm palette)
- Live installer session branding: `live/34disable_kde_services`

## Low memory

On machines with about 3 GB of RAM or less, installation turns on a lighter
desktop (no animations or desktop icons, larger compressed swap). To undo it,
delete `/etc/dconf/db/local.d/10-lite` and run `sudo dconf update`.

## More apps and drivers

Use GNOME Software, or `apt` and `snap` in the terminal. For an NVIDIA card run
`sudo ubuntu-drivers install`; for an HP printer, `sudo apt install hplip`.

## Extensions

Dash to Dock and Clipboard Indicator, both pinned in `build.sh`. Ubuntu's own
extensions are removed (`rootfs/etc/dpkg/dpkg.cfg.d/99-mountos-extensions`).

## Updates

All apt sources, Brave included, update automatically in the background
(`rootfs/etc/apt/apt.conf.d/52mountos-upgrades`). Snaps refresh themselves.
Reboot now and then so kernel updates take effect.

## If first boot did nothing

    systemctl status distro-first-boot.service
    journalctl -u distro-first-boot.service

## Before sharing the ISO

Some internal names (system ID, package sources, Secure Boot
folder) still say Ubuntu. Read https://ubuntu.com/legal/IP before distributing it.
Keep `CREDITS.txt`: the photo licences require naming the authors.
