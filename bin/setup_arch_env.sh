#!/bin/bash

# --- Configuration ---

# Function to determine the latest stable Python 3.x version
get_latest_python_version() {
  # Filters for official 3.x.x releases and takes the last one (the newest)
  local latest_version

  # Check if pyenv is available in the current PATH
  if ! command -v pyenv &>/dev/null; then
    echo "Error: pyenv command not found. Cannot determine latest version." >&2
    return 1
  fi

  # Use a robust regex to find 3.x.x releases (e.g., '3.12.1', '3.11.8', etc.)
  latest_version=$(pyenv install --list 2>/dev/null | \
                   grep -E '^[[:space:]]*3\.[0-9]+\.[0-9]+[[:space:]]*$' | \
                   tail -n 1 | tr -d '[:space:]')

  echo "$latest_version"
}

# Python Version is initially set to empty so it can be resolved after pyenv is loaded
PYTHON_VERSION=""

VIM_PACK_DIR="$HOME/.vim/pack/git-plugins/start"
ALE_DIR="$VIM_PACK_DIR/ale"
ALE_REPO="https://github.com/dense-analysis/ale.git"

NAV_DIR="$VIM_PACK_DIR/vim-tmux-navigator"
NAV_REPO="https://github.com/christoomey/vim-tmux-navigator.git"

# List of build dependencies and development tools (split into common/GUI and Pacman/AUR)
PACMAN_COMMON_DEPS=(
  base-devel git zlib bzip2 xz expat libffi openssl ncurses readline util-linux db gdbm sqlite
  vim keychain shellcheck tmux mosh tk curl jq yq mariadb nginx uwsgi uwsgi-plugin-python bc ufw
  bubblewrap openssh avahi nss-mdns
  cmake rsync github-cli npm podman pigz zip tree htop codespell flac
  fio f3 iperf3 tcpdump wireshark-cli whois
)

AUR_COMMON_DEPS=(
  vile
)

PACMAN_GUI_DEPS=(
  noto-fonts-emoji libpeas grim slurp wl-clipboard
  cups hplip system-config-printer
  discord gimp kodi krdc freerdp remmina obs-studio rpi-imager vlc vlc-plugins-all
)

AUR_GUI_DEPS=(
  xvile google-chrome zoom
)

# --- Auto-detection of Headless / Desktop Environment ---
# Detect if the OS has a GUI environment installed or configured by default.
HEADLESS=true
if command -v labwc &>/dev/null || command -v wayfire &>/dev/null || command -v hyprland &>/dev/null || command -v sway &>/dev/null || command -v Xorg &>/dev/null; then
  HEADLESS=false
elif command -v systemctl &>/dev/null && [ "$(systemctl get-default 2>/dev/null)" = "graphical.target" ]; then
  HEADLESS=false
fi

# Support manual override via flags
NONINTERACTIVE=false
FIREWALL=true
SSH_SETUP=true
MOSH_OPEN=false
LAN_SUBNET="${LAN_SUBNET:-}"
for arg in "$@"; do
  case $arg in
    --headless|--no-gui) HEADLESS=true ;;
    --gui) HEADLESS=false ;;
    -y|--non-interactive|--batch) NONINTERACTIVE=true ;;
    --no-firewall) FIREWALL=false ;;
    --no-ssh) SSH_SETUP=false ;;
    --mosh-open) MOSH_OPEN=true ;;
    --lan-subnet=*) LAN_SUBNET="${arg#*=}" ;;
  esac
done

if [ "$HEADLESS" = true ]; then
  PACMAN_DEPS=("${PACMAN_COMMON_DEPS[@]}")
  AUR_DEPS=("${AUR_COMMON_DEPS[@]}")
  echo "=> Running in HEADLESS / NO-GUI mode. GUI packages will be skipped."
else
  PACMAN_DEPS=("${PACMAN_COMMON_DEPS[@]}" "${PACMAN_GUI_DEPS[@]}")
  AUR_DEPS=("${AUR_COMMON_DEPS[@]}" "${AUR_GUI_DEPS[@]}")
  echo "=> Running in GUI mode."
fi

# --- Utility Functions ---

# Function to check if a package is installed via pacman (either package or group)
is_pacman_installed() {
  pacman -Qq "$1" &>/dev/null || pacman -Qg "$1" &>/dev/null
}

# Function to detect the subnet attached to the default route (e.g. 192.168.1.0/24)
detect_lan_subnet() {
  local iface
  iface=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}')
  [ -n "$iface" ] || return 1
  ip -4 route show dev "$iface" scope link proto kernel 2>/dev/null | awk '{print $1; exit}'
}

# Function to detect the available AUR helper
get_aur_helper() {
  if command -v yay &>/dev/null; then
    echo "yay"
  elif command -v paru &>/dev/null; then
    echo "paru"
  else
    echo ""
  fi
}

# --- Script Logic ---
echo "--- Starting Idempotent Arch Linux Environment Setup ---"

# 1. Install System Dependencies (Idempotent)
echo "1. Checking and installing system dependencies (including build tools, vim, tk, etc.)..."

PACMAN_DEPS_NEEDED=()
for dep in "${PACMAN_DEPS[@]}"; do
  if ! is_pacman_installed "$dep"; then
    PACMAN_DEPS_NEEDED+=("$dep")
  fi
done

if [ ${#PACMAN_DEPS_NEEDED[@]} -ne 0 ]; then
  echo "   Installing missing official packages: ${PACMAN_DEPS_NEEDED[*]}"
  sudo pacman -S --needed --noconfirm "${PACMAN_DEPS_NEEDED[@]}"
else
  echo "   All required official Pacman packages are already installed."
fi

# Paru keeps downloaded sources between builds. Packages whose download URL never
# changes (roonserver) then rebuild from the old file and never really update, so
# have paru delete downloads and build files after each install.
PARU_CONF="$HOME/.config/paru/paru.conf"
if [ ! -e "$PARU_CONF" ]; then
  echo "   Writing $PARU_CONF (CleanAfter)..."
  mkdir -p "$(dirname "$PARU_CONF")"
  printf 'Include = /etc/paru.conf\n\n[options]\nCleanAfter\n' > "$PARU_CONF"
elif ! grep -qE '^[[:space:]]*CleanAfter' "$PARU_CONF"; then
  echo "   NOTE: $PARU_CONF exists without CleanAfter. Add it under [options]."
fi

AUR_DEPS_NEEDED=()
for dep in "${AUR_DEPS[@]}"; do
  if ! is_pacman_installed "$dep"; then
    AUR_DEPS_NEEDED+=("$dep")
  fi
done

if [ ${#AUR_DEPS_NEEDED[@]} -ne 0 ]; then
  AUR_HELPER=$(get_aur_helper)
  if [ -z "$AUR_HELPER" ]; then
    echo "   AUR helper not found. Attempting to install 'paru'..."
    if sudo pacman -S --needed --noconfirm paru; then
      AUR_HELPER="paru"
      echo "   Successfully installed paru from repositories."
    else
      echo "   paru not found in repositories. Building paru-bin from AUR..."
      # Ensure git and base-devel are installed (should be, but as a safeguard)
      sudo pacman -S --needed --noconfirm git base-devel

      # Clone and compile/install paru-bin (must be run as normal user, not root)
      TEMP_DIR=$(mktemp -d)
      if git clone https://aur.archlinux.org/paru-bin.git "$TEMP_DIR" && \
         (cd "$TEMP_DIR" && makepkg -si --noconfirm); then
        AUR_HELPER="paru"
        echo "   Successfully built and installed paru-bin."
      else
        echo "ERROR: Failed to install paru. Cannot install AUR packages: ${AUR_DEPS_NEEDED[*]}"
      fi
      rm -rf "$TEMP_DIR"
    fi
  fi

  if [ -n "$AUR_HELPER" ]; then
    echo "   Installing missing AUR packages via $AUR_HELPER: ${AUR_DEPS_NEEDED[*]}"
    $AUR_HELPER -S --needed --noconfirm "${AUR_DEPS_NEEDED[@]}"
  else
    echo "WARNING: AUR helper not installed. Cannot install AUR packages: ${AUR_DEPS_NEEDED[*]}"
    echo "Please install these AUR packages manually: ${AUR_DEPS_NEEDED[*]}"
  fi
else
  echo "   All required AUR packages are already installed."
fi
echo ""

# 1b. Initialize, Start and Secure System Services (Idempotent)
echo "1b. Configuring, starting and securing system services (MariaDB, NGINX)..."
if is_pacman_installed "mariadb"; then
  # On Arch, we must check if the database directory is initialized before starting
  if ! sudo test -d /var/lib/mysql/mysql; then
    echo "   Initializing MariaDB data directory..."
    sudo mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql
  else
    echo "   MariaDB data directory is already initialized."
  fi

  echo "   Enabling and starting MariaDB service..."
  sudo systemctl enable --now mariadb

  # Wait for MariaDB to start (up to 10 seconds)
  echo "   Waiting for MariaDB to become ready..."
  for _ in {1..10}; do
    if sudo mariadb -e "SELECT 1" &>/dev/null; then
      break
    fi
    sleep 1
  done

  # Secure the installation (non-interactive equivalent to mariadb-secure-installation)
  echo "   Securing MariaDB installation (removing anonymous users and test db)..."
  sudo mariadb -e "DELETE FROM mysql.user WHERE User='';"
  sudo mariadb -e "DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');"
  sudo mariadb -e "DROP DATABASE IF EXISTS test;"
  sudo mariadb -e "DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';"
  sudo mariadb -e "FLUSH PRIVILEGES;"
fi

if is_pacman_installed "nginx"; then
  echo "   Enabling and starting NGINX service..."
  sudo systemctl enable --now nginx
fi

if is_pacman_installed "cups"; then
  echo "   Enabling and starting CUPS (printing)..."
  sudo systemctl enable --now cups
fi

# Resolve and announce .local names
if is_pacman_installed "avahi" && is_pacman_installed "nss-mdns"; then
  echo "   Enabling and starting Avahi (.local names)..."
  sudo systemctl enable --now avahi-daemon
  if grep -qE '^hosts:.*mdns' /etc/nsswitch.conf; then
    echo "   nsswitch.conf already looks up .local names."
  else
    echo "   Adding mdns_minimal to the hosts line in /etc/nsswitch.conf..."
    sudo sed -i -E '/^hosts:/ s/(resolve|files|dns)/mdns_minimal [NOTFOUND=return] \1/' /etc/nsswitch.conf
  fi
fi
echo ""

# 1b-2. SSH server, keys only (Idempotent)
# Password logins are turned off only when a key is already authorized, so this
# cannot lock you out. Without a key, sshd is left exactly as it was.
echo "1b-2. Configuring the SSH server for key-only logins..."
if [ "$SSH_SETUP" != true ]; then
  echo "   Skipping SSH configuration (--no-ssh)."
elif ! grep -qsE '^[^#]*(ssh-|ecdsa-|sk-)' "$HOME/.ssh/authorized_keys"; then
  echo "   NOTE: no key in ~/.ssh/authorized_keys, so sshd was left alone."
  echo "         Add one and re-run this script."
else
  sudo ssh-keygen -A >/dev/null
  if sudo sshd -T 2>/dev/null | grep -qix 'passwordauthentication no'; then
    echo "   Password logins are already disabled."
  else
    echo "   Disabling password logins..."
    printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | \
      sudo tee /etc/ssh/sshd_config.d/10-key-only.conf >/dev/null
  fi
  if sudo sshd -T 2>/dev/null | grep -qix 'passwordauthentication no'; then
    sudo systemctl enable --now sshd
    sudo systemctl reload sshd
  else
    echo "   WARNING: password logins still appear to be enabled; not enabling sshd."
    echo "            Check /etc/ssh/sshd_config and /etc/ssh/sshd_config.d/."
  fi
fi
echo ""

# 1c. Configure the Firewall for SSH and mosh (Idempotent)
echo "1c. Configuring the firewall (ufw) for SSH and mosh..."
if [ "$FIREWALL" != true ]; then
  echo "   Skipping firewall configuration (--no-firewall)."
elif ! command -v ufw &>/dev/null; then
  echo "   WARNING: ufw is not installed. Skipping firewall configuration."
else
  # mosh still uses SSH to start a session, so keep 22/tcp open before anything else.
  echo "   Allowing SSH (22/tcp)..."
  sudo ufw allow 22/tcp

  # mosh-server picks a UDP port in 60000:61000 for the roaming connection itself.
  MOSH_SOURCE="$LAN_SUBNET"
  if [ -z "$MOSH_SOURCE" ] && [ "$MOSH_OPEN" != true ]; then
    MOSH_SOURCE=$(detect_lan_subnet)
  fi

  if [ "$MOSH_OPEN" = true ]; then
    echo "   Allowing mosh (60000:61000/udp) from any address."
    sudo ufw allow 60000:61000/udp
  elif [ -n "$MOSH_SOURCE" ]; then
    echo "   Allowing mosh (60000:61000/udp) from $MOSH_SOURCE..."
    sudo ufw allow from "$MOSH_SOURCE" to any port 60000:61000 proto udp
  else
    echo "   WARNING: Could not detect the local subnet, so mosh's UDP range was left closed."
    echo "            Re-run with --lan-subnet=<CIDR>, or --mosh-open to accept any source."
  fi

  if sudo ufw status 2>/dev/null | grep -q '^Status: active'; then
    echo "   ufw is already active."
  else
    echo "   Enabling ufw (SSH was allowed above, so this will not lock out a remote session)..."
    sudo ufw --force enable
  fi

  # On Arch the ufw unit also has to be enabled so the rules survive a reboot.
  sudo systemctl enable ufw

  # mosh cannot bootstrap a session without a running SSH server.
  if command -v systemctl &>/dev/null && \
     ! systemctl is-active --quiet sshd && ! systemctl is-active --quiet ssh; then
    echo "   NOTE: no SSH server appears to be running; mosh needs one to start a session."
    echo "         Enable it with: sudo systemctl enable --now sshd"
  fi
fi
echo ""

# 1d. Disable USB autosuspend for Realtek Bluetooth adapters (Idempotent)
# Realtek USB Bluetooth (seen on an RTL8821C, 0bda:c821) can wedge after autosuspend:
# a BLE mouse that idles out never reconnects, and bluetoothctl reports
# org.bluez.Error.InProgress until the adapter is power-cycled.
echo "1d. Checking for Realtek USB Bluetooth adapters (btusb autosuspend)..."
BTUSB_CONF="/etc/modprobe.d/btusb-no-autosuspend.conf"
BTUSB_OPTION="options btusb enable_autosuspend=n"
REALTEK_BT_DEVS=()
for intf in /sys/bus/usb/drivers/btusb/*:*; do
  [ -e "$intf" ] || continue
  usbdev=$(dirname "$(readlink -f "$intf")")
  if [ "$(cat "$usbdev/idVendor" 2>/dev/null)" = "0bda" ]; then
    REALTEK_BT_DEVS+=("$usbdev")
  fi
done

if [ ${#REALTEK_BT_DEVS[@]} -eq 0 ]; then
  echo "   No Realtek USB Bluetooth adapter found. Skipping."
else
  if [ "$(cat "$BTUSB_CONF" 2>/dev/null)" = "$BTUSB_OPTION" ]; then
    echo "   $BTUSB_CONF is already in place."
  else
    echo "   Writing $BTUSB_CONF (takes effect at next boot or btusb reload)..."
    echo "$BTUSB_OPTION" | sudo tee "$BTUSB_CONF" >/dev/null
  fi
  # Apply to the running system too, so no reboot is needed.
  for usbdev in $(printf '%s\n' "${REALTEK_BT_DEVS[@]}" | sort -u); do
    if [ "$(cat "$usbdev/power/control")" != "on" ]; then
      echo "   Disabling runtime autosuspend on $(basename "$usbdev") now..."
      echo on | sudo tee "$usbdev/power/control" >/dev/null
    else
      echo "   Runtime autosuspend already disabled on $(basename "$usbdev")."
    fi
  done
fi
echo ""

# 2. Install Pyenv (Idempotent)
echo "2. Installing pyenv..."
if [ ! -d "$HOME/.pyenv" ]; then
  echo "   Pyenv not found. Running installation script..."
  curl -fsSL https://pyenv.run | bash
else
  echo "   Pyenv is already installed."
fi
echo ""

# 3. Configure Pyenv in ~/.bashrc (Assumes prior idempotent fix is in place)
# This step relies on the user ensuring ~/.bashrc is sourced.

# 3b. Setup Local Git Configuration (Idempotent)
echo "3b. Checking local Git configuration..."
if [ ! -f "$HOME/.gitconfig.local" ]; then
  echo "    ~/.gitconfig.local not found."

  # Auto-detect existing identity from git configuration or environment variables
  existing_name=$(git config --global user.name 2>/dev/null || git config user.name 2>/dev/null || true)
  existing_email=$(git config --global user.email 2>/dev/null || git config user.email 2>/dev/null || true)
  git_name="${GIT_AUTHOR_NAME:-${GIT_NAME:-$existing_name}}"
  git_email="${GIT_AUTHOR_EMAIL:-${GIT_EMAIL:-$existing_email}}"

  if [ -t 0 ] && [ "$NONINTERACTIVE" != true ]; then
    echo "    Creating local Git identity (~/.gitconfig.local)..."

    if [ -n "$git_name" ]; then
      read -r -p "    Enter your Git user name [$git_name]: " input_name
      git_name="${input_name:-$git_name}"
    else
      read -r -p "    Enter your Git user name: " git_name
    fi

    if [ -n "$git_email" ]; then
      read -r -p "    Enter your Git email address [$git_email]: " input_email
      git_email="${input_email:-$git_email}"
    else
      read -r -p "    Enter your Git email address: " git_email
    fi
  fi

  if [ -n "$git_name" ] && [ -n "$git_email" ]; then
    cat << EOF > "$HOME/.gitconfig.local"
[user]
	name = $git_name
	email = $git_email
EOF
    echo "    ~/.gitconfig.local created successfully (name='$git_name', email='$git_email')."
  else
    echo "    Skipping ~/.gitconfig.local creation (Git user name/email not specified)."
  fi
else
  echo "    ~/.gitconfig.local is already present."
fi
echo ""

# 4. Install Python Version (Idempotent)
# Ensure pyenv functions are loaded for this script
export PYENV_ROOT="$HOME/.pyenv"
if [ -d "$PYENV_ROOT/bin" ]; then
  export PATH="$PYENV_ROOT/bin:$PATH"
fi
# Re-source pyenv functions as we are in a sub-shell script
eval "$(pyenv init - bash)"
eval "$(pyenv virtualenv-init -)"

# Resolve Python version now that pyenv is guaranteed to be installed and loaded
PYTHON_VERSION=$(get_latest_python_version)
if [ -z "$PYTHON_VERSION" ]; then
  echo "WARNING: Could not determine latest Python version automatically. Falling back to a recent stable version (3.12.1)." >&2
  PYTHON_VERSION="3.12.1"
fi

echo "4. Installing Python $PYTHON_VERSION via pyenv..."

if pyenv versions --bare | grep -q "^${PYTHON_VERSION}$"; then
  echo "   Python $PYTHON_VERSION is already installed."
else
  # Get total memory in MB
  TOTAL_MEM=$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo)

  if [ "$TOTAL_MEM" -lt 1900 ]; then
    echo "   Physical RAM is ${TOTAL_MEM}MB. Limiting compilation to 1 core and using local scratch temp directory to prevent lockups."
    export MAKE_OPTS="-j1"
    export MAKEFLAGS="-j1"
    LOCAL_SCRATCH="$HOME/pyenv_build_scratch"
    mkdir -p "$LOCAL_SCRATCH"
    export TMPDIR="$LOCAL_SCRATCH"
  else
    echo "   Physical RAM is ${TOTAL_MEM}MB. Proceeding with parallel build."
  fi

  echo "   Installing Python $PYTHON_VERSION (This may take a while)..."
  if pyenv install "$PYTHON_VERSION"; then
    echo "   Python $PYTHON_VERSION installed successfully."
  else
    echo "   Python installation failed. Check dependencies."
    [ -n "$LOCAL_SCRATCH" ] && [ -d "$LOCAL_SCRATCH" ] && rm -rf "$LOCAL_SCRATCH"
    exit 1
  fi

  # Clean up build scratch dir if we created one
  [ -n "$LOCAL_SCRATCH" ] && [ -d "$LOCAL_SCRATCH" ] && rm -rf "$LOCAL_SCRATCH"
fi
echo ""

# 5. Set Global Python Version (Idempotent)
echo "5. Setting Python $PYTHON_VERSION as the global default..."
CURRENT_GLOBAL=$(pyenv global)
if [ "$CURRENT_GLOBAL" = "$PYTHON_VERSION" ]; then
  echo "   Global version is already set to $PYTHON_VERSION."
else
  pyenv global "$PYTHON_VERSION"
  echo "   Global version set to $PYTHON_VERSION."
fi
echo ""

# 6. Install Python Development Tools (pylint, pytest, etc.)
echo "6. Installing Python development tools (pylint, pytest, pipenv, etc.)..."
# Use python -m pip to ensure the pyenv active environment's pip is used
python -m pip install --upgrade pip setuptools wheel pipenv pysocks pylint numpy pytest \
  Flask pymysql requests cryptography pytest-mock pytest-cov ipython black python-dotenv psutil paramiko
echo ""

# 7. Setup Vim Plugin Directory (Idempotent)
echo "7. Setting up Vim plugin directory..."
if [ ! -d "$VIM_PACK_DIR" ]; then
  mkdir -p "$VIM_PACK_DIR"
  echo "   Created Vim plugin directory structure: $VIM_PACK_DIR"
else
  echo "   Vim plugin directory already exists."
fi
echo ""

# 8. Install ALE Plugin (Idempotent)
echo "8. Installing/Updating ALE Plugin..."
if [ -d "$ALE_DIR" ]; then
  # Update if already a Git repository
  if [ -d "$ALE_DIR/.git" ]; then
    echo "   ALE plugin is already installed. Attempting 'git pull'..."
    (cd "$ALE_DIR" && git pull)
  else
    echo "   $ALE_DIR exists but is not a git repo. Skipping update."
  fi
else
  # Install if the directory is missing
  echo "   ALE plugin not found. Cloning repository..."
  git clone --depth 1 "$ALE_REPO" "$ALE_DIR"
  echo "   ALE installed successfully."
fi
echo ""

# 8b. Install Vim-Tmux-Navigator Plugin (Idempotent)
echo "8b. Installing/Updating Vim-Tmux-Navigator Plugin..."
if [ -d "$NAV_DIR" ]; then
  if [ -d "$NAV_DIR/.git" ]; then
    echo "   Vim-Tmux-Navigator is already installed. Attempting 'git pull'..."
    (cd "$NAV_DIR" && git pull)
  else
    echo "   $NAV_DIR exists but is not a git repo. Skipping update."
  fi
else
  echo "   Vim-Tmux-Navigator not found. Cloning repository..."
  git clone --depth 1 "$NAV_REPO" "$NAV_DIR"
  echo "   Vim-Tmux-Navigator installed successfully."
fi
echo ""

# 9. Install Antigravity CLI (Idempotent)
echo "9. Installing Antigravity CLI (agy)..."
if [ ! -f "$HOME/.local/bin/agy" ]; then
  echo "   Installing Antigravity CLI..."
  curl -fsSL https://antigravity.google/cli/install.sh | bash
else
  echo "   Antigravity CLI (agy) is already installed."
fi
echo ""

# 10. Install Claude Code (Idempotent). Update it with claude-safe-update.
echo "10. Installing Claude Code..."
if [ ! -e "$HOME/.local/bin/claude" ]; then
  curl -fsSL https://claude.ai/install.sh | bash
else
  echo "   Claude Code is already installed."
fi
echo ""

echo "--- Setup complete. ---"
