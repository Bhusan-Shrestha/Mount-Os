<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/logo-white.png">
    <img src="branding/logo-black.png" alt="MountOS" width="380">
  </picture>
</p>

# MountOS 26

**[Download MountOS 26 (ISO, 1.9 GB)](https://github.com/Bhusan-Shrestha/Mount-Os/releases/download/v26/mountos-26.iso)** or see the
[website](https://bhusan-shrestha.github.io/Mount-Os/) for pictures and step-by-step help.

A small, fast Linux desktop based on Ubuntu 26.04 LTS: GNOME with a dark, mac-like
layout, Brave as the browser, GNOME Software with Flathub, no snap, and fewer
background services.

This is an unofficial remix. It is not made or supported by Canonical or Ubuntu.

In a VirtualBox test it started in about 9 seconds and used about 600 MB of
memory after start. The ISO is about 1.9 GB.

## Install

No build needed. This is a test version for 64-bit Intel and AMD PCs.

1. [Download the ISO](https://github.com/Bhusan-Shrestha/Mount-Os/releases/download/v26/mountos-26.iso). To check it, run
   `sha256sum mountos-26.iso` and compare with the code on the
   [release page](https://github.com/Bhusan-Shrestha/Mount-Os/releases/tag/v26).
2. Write the ISO to a USB stick with a tool such as balenaEtcher, or use it in a
   virtual machine with UEFI, 4 GB of memory and a 25 GB disk.
3. Start the PC from the USB stick. The live session opens with the installer.
   Close the installer to try the system and check Wi-Fi, sound and Bluetooth.
4. Follow the installer. **"Erase disk" deletes everything on that disk**, so back
   up first.

Tested in VirtualBox only: install with UEFI and Secure Boot, updates and restart.
Not tested yet: real PCs, disk encryption and manual partitioning.

## Build it yourself

    sudo apt install xorriso curl gpgv ubuntu-keyring git cpio unzip docker.io
    ./build.sh

If you already have the Ubuntu ISO, type its path when asked. Press Enter to
download it. The new ISO lands in `out/`.
No root is needed, only the right to use Docker. `KEEP=1 QUICK=1 ./build.sh` is
faster and makes a bigger ISO, for trying a change.

## How it works

| Step | What happens |
|---|---|
| `image/system.sh` | Takes Ubuntu's system image, removes snap and the extra apps, updates the rest, adds ours |
| `image/brand.sh` | Name, logo, wallpaper, login and lock screen |
| `image/live.sh` | Adds the live session and the installer as a second layer, which is never installed |
| `build.sh` | Runs these in containers and packs the results into the ISO |
| Install | Copies the finished system. `mountos-setup` only picks the low-memory mode |

Nothing is downloaded or removed on the new PC, so it is ready at the first start.
Ubuntu's installer is a snap. That is why the live session has snap and the
installed system does not.

NVIDIA's driver is not on the ISO. Leave "third-party drivers" unticked if the PC
is offline, and run `sudo ubuntu-drivers install` later.

## Change it

- Apps to add or remove: the `add` and `remove` lists in `image/system.sh`
- Look and dock: `rootfs/etc/dconf/db/local.d/00-mountos`
- Wallpapers listed in Settings: `rootfs/usr/share/gnome-background-properties/mountos.xml`
- Logo and default background: `rootfs/usr/share/mountos/` (source art in `branding/`)
- Mountain photos: `rootfs/usr/share/mountos/photos/`, with authors and licences in `CREDITS.txt`
- Terminal: the `Ptyxis` sections in `rootfs/etc/dconf/db/local.d/00-mountos` (XTerm palette)
- Files left out to save space: `rootfs/etc/dpkg/dpkg.cfg.d/99-mountos-small`
- Installer pictures, colours and languages: `live/`
- Website: `docs/index.html` (new ISO: change the link, size and sha256 there and above)

## Low memory

On machines with about 3 GB of RAM or less, installation turns on a lighter
desktop (no animations or desktop icons, larger compressed swap). To undo it,
delete `/etc/dconf/db/local.d/10-lite` and run `sudo dconf update`.

## More apps and drivers

Use GNOME Software (Flathub), or `apt` and `flatpak` in the
terminal. `rootfs/etc/apt/preferences.d/no-snap` keeps snap from coming back. For an NVIDIA card run
`sudo ubuntu-drivers install`; for an HP printer, `sudo apt install hplip`.

## Extensions

Dash to Dock and Clipboard Indicator, both pinned in `build.sh`. Ubuntu's own
extensions are removed (`rootfs/etc/dpkg/dpkg.cfg.d/99-mountos-extensions`).
`lockscreen@mountos` is ours: it shows the wallpaper on the lock screen unblurred.

## Updates

All apt sources, Brave included, update automatically in the background
(`rootfs/etc/apt/apt.conf.d/52mountos-upgrades`). Flatpak apps
update from GNOME Software.
Updates do not bring back what was removed: `rootfs/etc/apt/preferences.d/no-extras`
blocks it, and the build fails if a simulated update of everything would. To install
one of those packages anyway, delete its name from that file in `/etc/apt/preferences.d/`.
Reboot now and then so kernel updates take effect.

## Before sharing the ISO

Some internal names (system ID, package sources, Secure Boot
folder) still say Ubuntu. Read https://ubuntu.com/legal/IP before distributing it.
Keep `CREDITS.txt`: the photo licences require naming the authors.
