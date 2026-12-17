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

# List of build dependencies and development tools (split into common and GUI components)
APT_COMMON_DEPS=(
  git build-essential cmake autoconf automake libtool zlib1g-dev libbz2-dev liblzma-dev libexpat1-dev libffi-dev \
  libssl-dev libncurses5-dev libncursesw5-dev libreadline-dev uuid-dev libdb-dev libgdbm-dev libsqlite3-dev \
  vim vile vile-common vile-filters keychain shellcheck ncal tmux mosh tk tk-dev curl rsync xxd \
  jq yq bc ufw bubblewrap \
  mariadb-server mariadb-client nginx uwsgi uwsgi-plugin-python3
)

APT_GUI_DEPS=(
  fonts-noto-color-emoji gir1.2-peas-1.0 grim slurp wl-clipboard xvile
)

# --- Auto-detection of Headless / Desktop Environment ---
# Detect if the OS has a GUI environment installed or configured by default.
HEADLESS=true
if command -v labwc &>/dev/null || command -v wayfire &>/dev/null || command -v Xorg &>/dev/null; then
  HEADLESS=false
elif command -v systemctl &>/dev/null && [ "$(systemctl get-default 2>/dev/null)" = "graphical.target" ]; then
  HEADLESS=false
fi

# Support manual override via flags
NONINTERACTIVE=false
FIREWALL=true
MOSH_OPEN=false
LAN_SUBNET="${LAN_SUBNET:-}"
for arg in "$@"; do
  case $arg in
    --headless|--no-gui) HEADLESS=true ;;
    --gui) HEADLESS=false ;;
    -y|--non-interactive|--batch) NONINTERACTIVE=true ;;
    --no-firewall) FIREWALL=false ;;
    --mosh-open) MOSH_OPEN=true ;;
    --lan-subnet=*) LAN_SUBNET="${arg#*=}" ;;
  esac
done

if [ "$HEADLESS" = true ]; then
  APT_DEPS=("${APT_COMMON_DEPS[@]}")
  echo "=> Running in HEADLESS / NO-GUI mode. GUI packages will be skipped."
else
  APT_DEPS=("${APT_COMMON_DEPS[@]}" "${APT_GUI_DEPS[@]}")
  echo "=> Running in GUI mode."
fi

# --- Utility Functions ---

# Function to detect the subnet attached to the default route (e.g. 192.168.1.0/24)
detect_lan_subnet() {
  local iface
  iface=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}')
  [ -n "$iface" ] || return 1
  ip -4 route show dev "$iface" scope link proto kernel 2>/dev/null | awk '{print $1; exit}'
}

# Function to check if a package is installed via apt
is_apt_installed() {
  dpkg -s "$1" &>/dev/null
}

# --- Script Logic ---
echo "--- Starting Idempotent Raspberry Pi Environment Setup ---"

# 1. Install System Dependencies (Idempotent)
echo "1. Checking and installing system dependencies (including build tools, vim, tk, etc.)..."
DEPS_NEEDED=()
for dep in "${APT_DEPS[@]}"; do
  if ! is_apt_installed "$dep"; then
    DEPS_NEEDED+=("$dep")
  fi
done

if [ ${#DEPS_NEEDED[@]} -ne 0 ]; then
  echo "   Installing missing packages: ${DEPS_NEEDED[*]}"
  sudo apt update
  sudo apt install -y "${DEPS_NEEDED[@]}"
else
  echo "   All required APT packages are already installed."
fi
echo ""

# 1b. Configure the Firewall for SSH and mosh (Idempotent)
echo "1b. Configuring the firewall (ufw) for SSH and mosh..."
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

  # mosh cannot bootstrap a session without a running SSH server.
  if command -v systemctl &>/dev/null && \
     ! systemctl is-active --quiet sshd && ! systemctl is-active --quiet ssh; then
    echo "   NOTE: no SSH server appears to be running; mosh needs one to start a session."
    echo "         Enable it with: sudo systemctl enable --now ssh"
  fi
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

echo "--- Setup complete. ---"
