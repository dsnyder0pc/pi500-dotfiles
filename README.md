# `pi500-dotfiles`

## 🚀 Raspberry Pi OS Environment Setup

This repository contains the configuration files and scripts necessary to set up a personalized development environment on Raspberry Pi OS (Labwc/Wayland). It includes custom aliases (like `pbcopy`/`pbpaste`), Vim/ALE configuration for Python development, and custom window manager keybindings.

The installation is performed by the idempotent script `setup_rpi_env.sh` and the symlinking script `link_dotfiles.py`.

-----

## 💾 Installation Steps

Follow these steps on a fresh Raspberry Pi OS install to clone the repository and apply the configuration.

### 1\. Prerequisite: Clone the Repository

First, ensure `git` is installed and clone this repository into the designated source directory:

```bash
# Install git if needed (usually present on RPi OS)
sudo apt update
sudo apt install -y git

# Clone the repository
mkdir -pv ~/src
git clone https://github.com/dsnyder0pc/pi500-dotfiles.git ~/src/pi500-dotfiles

# Change into the directory for the next step
cd ~/src/pi500-dotfiles
```

### 2\. Configure PATH and Symlink Dotfiles

The first script prepares your shell by adding the custom `~/bin` directory to your `PATH` and then creates symbolic links for all configuration files.

By default, the script detects if the system is headless (e.g. running Raspberry Pi OS Lite or a system without a desktop compositor/server installed) and automatically skips window manager configs like `rc.xml`. You can also manually force this behavior.

> **Note:** This step requires the `link_dotfiles.py` script to be executable, and relies on the default `~/.bashrc` to check for and source the `~/.bash_aliases` file.

```bash
# Make the linking script executable
chmod +x ~/src/pi500-dotfiles/bin/link_dotfiles.py

# Run the linking script (automatically detects headless/no-GUI)
# To force headless mode, pass: ~/src/pi500-dotfiles/bin/link_dotfiles.py --headless
~/src/pi500-dotfiles/bin/link_dotfiles.py

# Manually source ~/.bashrc to load the new aliases and correctly set PATH
source ~/.bashrc
```

### 3\. Install Development Environment

This step runs the main setup script. It is **idempotent**, meaning you can run it multiple times without duplication errors. Choose the script corresponding to your operating system:

*   **Arch Linux / CachyOS**: Uses `setup_arch_env.sh` (utilizes `pacman` and detects/uses AUR helpers like `yay`/`paru` for AUR dependencies).
*   **Raspberry Pi OS / Debian**: Uses `setup_rpi_env.sh` (utilizes `apt`).

By default, these scripts automatically detect if the system is headless (e.g., systemd's default target is not `graphical.target` or there is no Wayland/X11 window manager installed). If headless, they skip all GUI-specific dependencies (such as Wayland window tools).

The scripts perform the following actions:

  * Installs system dependencies (`base-devel`/`build-essential`, `vim`, `tmux`, `mosh`, `ufw`, `tk`, `curl`, `nginx`, `mariadb`, `uwsgi`, etc. + Wayland/GUI tools if not headless).
  * Configures the **ufw** firewall for SSH and **mosh** (see below).
  * *(Arch only)* If a Realtek USB Bluetooth adapter is present, disables `btusb` autosuspend (`/etc/modprobe.d/btusb-no-autosuspend.conf`, plus the running device). These adapters can wedge after autosuspend so a BLE mouse never reconnects (`org.bluez.Error.InProgress`) until Bluetooth is toggled.
  * Installs and configures **pyenv**.
  * Installs the **latest stable Python 3.x** and sets it as the global default.
  * Installs Python web stack and dev tools (`pylint`, `pytest`, `Flask`, `pymysql`, `requests`, `cryptography`, etc.).
  * Installs and updates the **ALE** Vim plugin for linting and syntax checking.
  * Installs the **Antigravity CLI** (`agy`) to enable terminal-based AI chat.
  * Installs `bubblewrap`, used to sandbox `claude-safe-update` (see below).
  * *(Arch only)* Installs everyday command-line tools (`github-cli`, `podman`, `rsync`, `htop`, `iperf3`, `fio`, `tcpdump`, etc.) and, if not headless, printing support and desktop apps (Chrome, Discord, GIMP, Kodi, KRDC, OBS, Remmina, Raspberry Pi Imager, VLC, Zoom).
  * *(Arch only)* Turns on `.local` name lookups (Avahi and `nss-mdns`).
  * *(Arch only)* Sets `CleanAfter` for `paru`. Without it, packages that always download from the same URL, such as `roonserver`, rebuild from the old file and never really update.
  * *(Arch only)* Enables the SSH server with password logins off, but only if `~/.ssh/authorized_keys` already holds a key. Skip with `--no-ssh`.
  * *(Arch only)* Installs **Claude Code** if it is missing.

<!-- end list -->

```bash
# For Arch Linux / CachyOS:
# To force headless mode, pass: bash ~/src/pi500-dotfiles/bin/setup_arch_env.sh --headless
bash ~/src/pi500-dotfiles/bin/setup_arch_env.sh

# For Raspberry Pi OS / Debian:
# To force headless mode, pass: bash ~/src/pi500-dotfiles/bin/setup_rpi_env.sh --headless
bash ~/src/pi500-dotfiles/bin/setup_rpi_env.sh
```

### 4\. Firewall Rules for `mosh`

Both setup scripts install `ufw` and open the ports `mosh` needs:

  * `22/tcp` — `mosh` still uses SSH to start a session.
  * `60000:61000/udp` — the roaming `mosh` connection itself, restricted to the
    subnet on the default route (auto-detected, e.g. `192.168.1.0/24`).

The firewall is then enabled if it was not already active. Because the SSH rule is
added first, running this over an existing SSH session will not lock you out.

Flags (accepted by both scripts):

| Flag | Effect |
| --- | --- |
| `--lan-subnet=<CIDR>` | Allow `mosh` from this subnet instead of the auto-detected one. Also settable via the `LAN_SUBNET` environment variable. |
| `--mosh-open` | Allow `mosh` from **any** address rather than a single subnet. |
| `--no-firewall` | Skip firewall configuration entirely. |

> **Note:** `mosh` needs a running SSH server to bootstrap a session. The Arch
> script enables one if you already have an authorized key (see above). Otherwise
> the scripts only report that none is running:
> `sudo systemctl enable --now sshd` (`ssh` on Raspberry Pi OS / Debian).

-----

## 📝 Customizations Included

### Machine-Specific Settings (`~/.bashrc.local`)

`~/.bashrc` sources `~/.bashrc.local` if it exists. Keep addresses, host names
and anything else private to one machine there; it is not part of this repo.
For example, `MOUSE_MAC` sets the Bluetooth mouse that `mouse` reconnects.

### Shell Aliases and Clipboard (`~/.bash_aliases`)

Adds standard clipboard commands that dynamically adapt to your environment:

  * **Wayland Session**: Uses `wl-copy`/`wl-paste` via `wl-clipboard`.
  * **X11 Session**: Uses `xclip` if available.
  * **Tmux Session**: Uses `tmux load-buffer` / `save-buffer`.
  * **Headless/Terminal Session**: Falls back to copying and pasting via a local temporary file (`~/.clipboard`).
  * `pbcopy`: Pipes input to the system/fallback clipboard.
      * Example: `echo "text to copy" | pbcopy`
  * `pbpaste`: Prints clipboard content to stdout.
      * Example: `pbpaste > file.txt`
  * `agy-pop`: Launches the Antigravity TUI inside a centered, floating `tmux` popup window.

### Vim Editor (`~/.vimrc`)

  * Enables **syntax highlighting** (`syntax on`).
  * Enforces **2-space indentation** globally and specifically for Python file types.
  * Enables the ALE plugin for asynchronous linting using `pylint` and other tools.

### Tmux Configuration (`~/.tmux.conf`)

* Enables vi-mode keyboard shortcuts for copy-mode.
* Enables terminal clipboard passing (`set-clipboard on`) so that yank/copy commands inside `tmux` (including `agy`'s copy actions) pass through to the system clipboard.

### Antigravity CLI (`~/.gemini/antigravity-cli/settings.json`)

* Configures preferred model preferences.
* Pre-configures command execution permissions for typical developer workflows (e.g., git, pylint, shellcheck).
* Registers trusted workspace directories.

### Claude Code Safe Updater (`~/bin/claude-safe-update`)

`link_dotfiles.py` links `bin/claude-safe-update` into `~/bin`, which
`~/.bashrc` already puts on `PATH`. Use it instead of `claude update`.

The stock updater flips the `claude` symlink to a new build without checking
that the build runs, so a libc mismatch or a bad build window leaves you with
no working `claude` and a manual rollback to do. This script instead:

  * resolves the target version and verifies the download's sha256 against the
    release manifest;
  * smoke-tests the new build in a `bubblewrap` sandbox with your real `HOME`,
    credentials, settings and MCP servers hidden from it;
  * only then flips the symlink, re-verifies through it against your real
    config, and rolls back automatically if that fails.

`~/.bashrc` also exports `DISABLE_AUTOUPDATER=1` so Claude Code does not
replace its own binary behind your back.

```bash
claude-safe-update              # update to the latest release, gated by tests
claude-safe-update --dry-run    # resolve and report, download nothing
claude-safe-update --test-only  # test the new build without installing it
claude-safe-update --list       # show installed builds
claude-safe-update --rollback   # revert to the previously linked version
claude-safe-update --help       # all options
```

It runs on both Arch/CachyOS and Debian/Raspberry Pi OS: only `curl` and GNU
coreutils are required, `bubblewrap` is optional (it falls back to env-only
isolation, including when `bwrap` is installed but unprivileged user
namespaces are disabled), and package-manager-specific advice is printed for
whichever distro it finds. A 64-bit OS is required — there is no 32-bit build,
so use the arm64 Raspberry Pi OS image.

### Window Manager (`~/.config/labwc/rc.xml`)

Includes custom keybindings, such as:

  * **Window Snapping:** `Ctrl+Alt+Left/Right`
  * **Desktop Switching:** `Win+Ctrl+Left/Right`
  * **Terminal Launch:** `Ctrl+Alt+t` launches `lxterminal`

