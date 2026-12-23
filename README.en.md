# Arch Dots

[Русский](README.md) | [English](README.en.md)

Personal Arch Linux configuration built around Niri, DankMaterialShell, and the Catppuccin theme. The installer can show its plan before making changes. System upgrades are manual; there are no background automatic `pacman -Syu` runs.

![Default Serial Experiments Lain wallpaper](assets/wallpapers/main-wallpaper.jpg)


## What's included

| Component | Configuration |
| --- | --- |
| Compositor | Niri |
| Panel and shell | DankMaterialShell (DMS) |
| Theme | Catppuccin Mocha with Mauve accent |
| Terminal and file manager | Kitty and Nemo |
| Command-line shell | Zsh |
| Editor | Minimal Neovim configuration with no heavy plugin stack |
| Login manager | greetd + DMS Greeter |
| Updates | Manual full system upgrade with `update`; separate update notifications |
| Wallpapers | Image catalog, interactive selection menu, and DMS wallpaper browser |

The installer also configures essential applications and GTK/Qt themes. See [packages/](packages/) for package lists and [configs/](configs/) for desktop and application settings.

## Installation

For Arch Linux. Make sure you have an internet connection. The installer can run a full system upgrade before installing packages.

```bash
git clone https://github.com/sixxxsta/arch-dots.git
cd arch-dots

# Preview the plan without installing packages or applying configuration
bash install.sh --dry-run

# Install the fixed profile without the installer's initial confirmation
bash install.sh --defaults
```

The installer always installs one fixed profile: Niri, DMS, DMS Greeter, Zen Browser, Zsh, Neovim, detected drivers, and the Catppuccin theme. There are no compositor, shell, or app selection menus. `bash install.sh` asks for initial confirmation; `--defaults` skips only that prompt. The package manager may still ask you to confirm the full system upgrade; that confirmation is intentionally not automated. The installer does not reboot automatically. DMS is installed from the official Arch repositories as `dux-shell`; DMS Greeter and Zen Browser require an AUR helper (`paru`, `yay`, `pikaur`, or `pakku`). Run it as a regular user on an already installed Arch Linux system; Arch itself must be installed separately. An existing Fish installation is not removed automatically.

Dry-run shows the fixed package set and planned actions; it does not replace checking the changes on the target machine. When deploying over existing configuration, files are backed up with a `.backup-*` suffix before replacement.

### System checks

After rebooting and logging into Niri, run `bash scripts/doctor.sh` from the repository directory (`doctor` is also available as a Zsh alias). This read-only command checks GPU drivers and Vulkan, CPU microcode, the running kernel and NVIDIA headers, the network service and default route, PipeWire and the default audio output, greetd, Wayland portals, Niri configuration, the bootloader, Secure Boot, and free disk space. It checks audio-device availability but does not play a test sound or verify internet access. Some checks require the relevant session; the command does not install packages or change system settings.

## Drivers and microcode

The installer detects display devices through PCI and identifies the CPU vendor. For AMD and Intel graphics it installs Mesa, the matching Vulkan driver, and firmware. Ryzen CPUs receive `amd-ucode`; Intel CPUs receive `intel-ucode`. Hybrid systems get packages for each detected GPU.

For NVIDIA, the installer selects a driver by the reported model: the open kernel module for recognized Turing-and-newer GPUs, and proprietary DKMS for older models supported by the current driver branch. It detects headers for installed kernels via `/usr/lib/modules/*/pkgbase`. If it cannot identify the model or kernel headers safely, it stops instead of guessing. GPUs that need an archived driver branch (such as older Fermi/Kepler cards) are not installed automatically.

After installing NVIDIA packages, the installer checks the module for the running kernel, attempts a DKMS rebuild if it is missing, and verifies `nvidia-smi` before enabling greetd. On hybrid systems it warns and can continue using detected AMD/Intel graphics; if there is no fallback GPU, it will not enable the graphical login.

After installing microcode, the installer updates a recognized GRUB configuration or standard systemd-boot entries and creates backups. It does not automatically alter UKI entries or non-standard boot layouts; it prints manual guidance instead. Secure Boot and legacy GPUs requiring archived drivers need additional setup.

For standard GRUB and systemd-boot entries, the installer also enables `quiet`, `loglevel=3`, and `systemd.show_status=auto`: routine boot messages are hidden while errors remain visible. Backups are made before changes. UKI entries are left untouched, and Plymouth is not installed.

The login screen uses DMS Greeter to match the DMS theme and wallpaper. On a clean install the default wallpaper is configured before the first login, then the active wallpaper is synchronized to the login profile after sign-in. The obsolete separate `Niri (DMS)` entry is removed, leaving the standard Niri session.

If your NVIDIA model is not recognized, check the exact GPU first. Only if you know the driver is compatible, you can explicitly select one:

```bash
ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE=open bash install.sh
# or
ARCH_DOTS_NVIDIA_DRIVER_OVERRIDE=proprietary bash install.sh
```

Review the driver plan with `bash install.sh --dry-run` before installing on a work machine, and reboot after applying the changes.

## Niri keyboard shortcuts

In the Niri configuration, `Mod` usually refers to the Super/Windows key.

| Shortcut | Action |
| --- | --- |
| `Super+T` or `Super+Enter` | Open Kitty |
| `Super+F` | Open Nemo |
| `Super+B` | Open Zen Browser |
| `Super+Y` | Open the DMS wallpaper browser |
| `Super+Shift+S` | Take a screenshot |
| `Super+Alt+L` | Lock the screen |

Show the full shortcut overlay with `Super+Shift+/`, or see the [Niri key configuration](configs/niri/niri/binds.kdl).

## Wallpapers and appearance

### Time and time zone

Change the DMS clock display with `Super+,` → **Date & Time** → **Time** → **Format**. Arch Dots defaults to a 24-hour clock.

This only changes the display format, not the system clock. In the screenshot, DMS shows `3:35 PM` and the journal shows `15:32`: they agree, but the panel uses a 12-hour format. If the time is wrong for your location, check the system time zone:

```bash
timedatectl status
timedatectl list-timezones | grep -i almaty
```

For a computer in Kazakhstan, you can set `Asia/Almaty` and enable network time synchronization:

```bash
sudo timedatectl set-timezone Asia/Almaty
sudo timedatectl set-ntp true
```

If you are elsewhere, replace `Asia/Almaty` with your own time zone. Verify the result with `timedatectl status`.

Choose a wallpaper for the current session and future Niri sessions:

```bash
wallpaper
```

This opens a menu of images from `assets/wallpapers/`. You can also pass a custom image path:

```bash
wallpaper "$HOME/Pictures/my-wallpaper.jpg"
```

The selection is stored outside the repository at `~/.local/share/donarch/current-wallpaper` and is used by Niri on startup. If no custom wallpaper has been selected, the default is `assets/wallpapers/main-wallpaper.jpg` (Serial Experiments Lain). Other images, including `assets/wallpapers/forest-wallpaper.png`, are available in the menu. Put additional wallpapers in `assets/wallpapers/` to add them to the catalog. If the `wallpaper` command is not yet available in your Zsh session, run:

```bash
bash scripts/set-wallpaper.sh
```

Use `Super+Y` to open the DMS wallpaper browser. The bottom dock is hidden by default; enable and customize it in DMS Settings under Dock. Desktop widgets are disabled so the center stays clear; the clock remains on the top bar and lock screen. Source theme files are in `configs/shared/DankMaterialShell/themes/catppuccin/`; DMS settings are in `configs/shared/DankMaterialShell/settings.json`. The installer deploys these to `~/.config/dms` for DMS 2.x and archives the old `~/.config/DankMaterialShell` directory with a `.backup-*` suffix without deleting its contents.

Useful configuration locations:

- Niri and key bindings: `configs/niri/niri/`
- Monitor layout: `configs/niri/niri/outputs.kdl`
- DMS theme: `configs/shared/DankMaterialShell/themes/catppuccin/theme.json`
- Kitty: `configs/shared/kitty/`
- Zsh and aliases: `configs/shared/zsh/.zshrc`
- Neovim: `configs/shared/nvim/init.lua`

`assets/screenshots/desktop-overview.png` is an archival screenshot of the previous Hyprland/Fish setup; it does not represent the current Niri configuration.

## System updates

Run a full system upgrade manually:

```bash
update
# or
bash update.sh
```

The script performs a full Arch Linux upgrade and safely cleans old package cache. Avoid partial upgrades of individual packages.

Check for available updates without installing them:

```bash
check-updates
# or
bash scripts/check-updates.sh
```

A user systemd timer sends notifications after login and then daily. It never installs updates. Disable the notifications with:

```bash
systemctl --user disable --now arch-dots-update-check.timer
```

## Neovim

The Neovim configuration uses built-in features for basic editing, line numbers, search, and convenient key bindings. No external plugins are required. See [configs/shared/nvim/init.lua](configs/shared/nvim/init.lua).

## Useful checks

```bash
niri validate
systemctl --user status arch-dots-update-check.timer
journalctl --user -u arch-dots-update-check.service
```

If configuration files already exist, the installer creates backups of individual files before replacing them. Restore only the files you need from their backups; do not remove `~/.config` as a whole, since it may contain settings for other applications.

## Repository layout

```text
assets/       Wallpapers and images
configs/      Niri, DMS, and application configuration
lib/          Installer functions
packages/     Package lists
scripts/      Update checks and helper commands
systemd/      User update-notification timer
install.sh    Installation and dry-run preview
update.sh     Manual full Arch Linux upgrade
```

## Note

This project is tailored to a personal setup and a specific set of applications. Before using it on a work computer, run `bash install.sh --dry-run` and review the proposed changes.
