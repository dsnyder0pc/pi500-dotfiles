# shellcheck shell=bash
# ~/.bashrc: executed by bash(1) for non-login shells.
# see /usr/share/doc/bash/examples/startup-files (in the package bash-doc)
# for examples

# If not running interactively, don't do anything
case $- in
    *i*) ;;
      *) return;;
esac

# don't put duplicate lines or lines starting with space in the history.
# See bash(1) for more options
HISTCONTROL=ignoreboth

# append to the history file, don't overwrite it
shopt -s histappend

# for setting history length see HISTSIZE and HISTFILESIZE in bash(1)
HISTSIZE=1000
HISTFILESIZE=2000

# check the window size after each command and, if necessary,
# update the values of LINES and COLUMNS.
shopt -s checkwinsize

# If set, the pattern "**" used in a pathname expansion context will
# match all files and zero or more directories and subdirectories.
#shopt -s globstar

# make less more friendly for non-text input files, see lesspipe(1)
#[ -x /usr/bin/lesspipe ] && eval "$(SHELL=/bin/sh lesspipe)"

# set variable identifying the chroot you work in (used in the prompt below)
if [ -z "${debian_chroot:-}" ] && [ -r /etc/debian_chroot ]; then
    debian_chroot=$(cat /etc/debian_chroot)
fi

# set a fancy prompt (non-color, unless we know we "want" color)
case "$TERM" in
    xterm-color|*-256color) color_prompt=yes;;
esac

# uncomment for a colored prompt, if the terminal has the capability; turned
# off by default to not distract the user: the focus in a terminal window
# should be on the output of commands, not on the prompt
force_color_prompt=yes

if [ -n "$force_color_prompt" ]; then
    if [ -x /usr/bin/tput ] && tput setaf 1 >&/dev/null; then
	# We have color support; assume it's compliant with Ecma-48
	# (ISO/IEC-6429). (Lack of such support is extremely rare, and such
	# a case would tend to support setf rather than setaf.)
	color_prompt=yes
    else
	color_prompt=
    fi
fi

if [ "$color_prompt" = yes ]; then
    PS1='${debian_chroot:+($debian_chroot)}\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w \$\[\033[00m\] '
else
    PS1='${debian_chroot:+($debian_chroot)}\u@\h:\w\$ '
fi
unset color_prompt force_color_prompt

# If this is an xterm set the title to user@host:dir
case "$TERM" in
xterm*|rxvt*)
    PS1="\[\e]0;${debian_chroot:+($debian_chroot)}\u@\h: \w\a\]$PS1"
    ;;
*)
    ;;
esac

# enable color support of ls and also add handy aliases
if [ -x /usr/bin/dircolors ]; then
    # shellcheck disable=SC2015
    test -r ~/.dircolors && eval "$(dircolors -b ~/.dircolors)" || eval "$(dircolors -b)"
    alias ls='ls --color=auto'
    #alias dir='dir --color=auto'
    #alias vdir='vdir --color=auto'

    alias grep='grep --color=auto'
    alias fgrep='fgrep --color=auto'
    alias egrep='egrep --color=auto'
fi

# colored GCC warnings and errors
#export GCC_COLORS='error=01;31:warning=01;35:note=01;36:caret=01;32:locus=01:quote=01'

# some more ls aliases
#alias ll='ls -l'
#alias la='ls -A'
#alias l='ls -CF'

# Alias definitions.
# You may want to put all your additions into a separate file like
# ~/.bash_aliases, instead of adding them here directly.
# See /usr/share/doc/bash-doc/examples in the bash-doc package.

if [ -f ~/.bash_aliases ]; then
    # shellcheck disable=SC1090
    . ~/.bash_aliases
fi

# enable programmable completion features (you don't need to enable
# this, if it's already enabled in /etc/bash.bashrc and /etc/profile
# sources /etc/bash.bashrc).
if ! shopt -oq posix; then
  if [ -f /usr/share/bash-completion/bash_completion ]; then
    # shellcheck disable=SC1091
    . /usr/share/bash-completion/bash_completion
  elif [ -f /etc/bash_completion ]; then
    # shellcheck disable=SC1091
    . /etc/bash_completion
  fi
fi

# Add custom ~/bin directory to PATH if it exists (Idempotent check)
if [ -d "$HOME/bin" ] ; then
  case ":$PATH:" in
    *:"$HOME/bin":*)
      ;; # Directory already in PATH
    *)
      export PATH="$HOME/bin:$PATH"
      ;; # Add directory to PATH
  esac
fi

# Add custom ~/.local/bin directory to PATH if it exists (Idempotent check)
if [ -d "$HOME/.local/bin" ] ; then
  case ":$PATH:" in
    *:"$HOME/.local/bin":*)
      ;; # Directory already in PATH
    *)
      export PATH="$HOME/.local/bin:$PATH"
      ;; # Add directory to PATH
  esac
fi

# --- PYENV and VIRTUALENV INITIALIZATION (Idempotent) ---
if [ -z "$__PYENV_LOADED" ]; then
  # Set PYENV_ROOT
  export PYENV_ROOT="$HOME/.pyenv"

  # Conditionally add $PYENV_ROOT/bin to PATH (and check if already present)
  if [ -d "$PYENV_ROOT/bin" ] ; then
    case ":$PATH:" in
      *:"$PYENV_ROOT/bin":*)
        ;;
      *)
				export PATH="$PYENV_ROOT/bin:$PATH"
        ;;
		esac
	fi

  # Initialize pyenv and virtualenv (scripts handle their own PATH updates)
  if command -v pyenv 1>/dev/null 2>&1; then
    eval "$(pyenv init - bash)"
    eval "$(pyenv virtualenv-init -)"
	fi

  # Set sentinel variable to prevent repeated loading
  export __PYENV_LOADED=1
fi
# --------------------------------------------------------


# NOTE: the Antigravity CLI installer appends a PATH line with an absolute
# /home/<user>/.local/bin here. It is redundant -- the idempotent block above
# already adds "$HOME/.local/bin" -- and hardcodes one user's home directory,
# so delete it again if the installer puts it back.

if [ -x "$HOME/bin/monitor_audiolinux" ]; then
  echo ""
  "$HOME/bin/monitor_audiolinux" --daily
fi

al_flash() {
  lsblk -y /dev/mmcblk0 | awk '/^mmcblk/ {print $1, $4}' | (
    read -r device size
    if [ "29.7G" != "${size}" ]; then
      >&2 echo "Size of $device is not 29.7G"
      return
    else
      echo "- Flashing AudioLinux Image"
      gunzip -c ~/img/audiolinux_pi4-pi5_450.img.gz |
      sudo dd status=progress of="/dev/${device}" bs=4M
    fi
  )
}

# --- SSH Agent Management via Keychain (Idempotent) ---
if command -v keychain &>/dev/null; then
  # Detect typical SSH keys if they exist
  KEYS_TO_LOAD=()
  [ -f "$HOME/.ssh/id_rsa" ] && KEYS_TO_LOAD+=("id_rsa")
  [ -f "$HOME/.ssh/id_ed25519" ] && KEYS_TO_LOAD+=("id_ed25519")

  if [ ${#KEYS_TO_LOAD[@]} -gt 0 ]; then
    # Load detected keys and export agent variables
    eval "$(keychain --eval "${KEYS_TO_LOAD[@]}")"
  else
    # Start agent anyway even if no keys are found yet
    eval "$(keychain --eval)"
  fi
fi

set -o vi

# Helper to dynamically find the graphical session VT number (TTY)
_get_gui_vtnr() {
  local vtnr=""

  # 1. Search loginctl for an active or online Wayland/X11 session
  if command -v loginctl >/dev/null 2>&1; then
    for sid in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
      local type vt
      type=$(loginctl show-session "$sid" -p Type 2>/dev/null | cut -d= -f2)
      if [ "$type" = "wayland" ] || [ "$type" = "x11" ]; then
        vt=$(loginctl show-session "$sid" -p VTNr 2>/dev/null | cut -d= -f2)
        if [ -n "$vt" ] && [ "$vt" -ne 0 ] 2>/dev/null; then
          vtnr="$vt"
          break
        fi
      fi
    done
  fi

  # 2. Fallback: Check running display manager or display server processes
  if [ -z "$vtnr" ] || [ "$vtnr" -eq 0 ] 2>/dev/null; then
    vtnr=$(ps -C Xorg,Xwayland,labwc,wayfire,gdm,sddm,lightdm,kwin_wayland -o tty= 2>/dev/null | sed -n 's/[^0-9]*\([0-9]\+\).*/\1/p' | head -n 1)
  fi

  # 3. Default fallback based on OS detection if still not resolved
  if [ -z "$vtnr" ] || [ "$vtnr" -eq 0 ] 2>/dev/null; then
    if [ -f /etc/rpi-issue ] || grep -q -i "raspberry" /etc/os-release 2>/dev/null; then
      vtnr=1  # Raspberry Pi OS: default compositor runs on TTY1
    else
      vtnr=2  # Arch/CachyOS: default display manager typically uses TTY2
    fi
  fi

  echo "$vtnr"
}

console() {
  sudo systemctl isolate multi-user.target
  sudo chvt 3
}

console_default() {
  sudo systemctl set-default multi-user.target
}

gui() {
  sudo systemctl isolate graphical.target
  local vtnr
  vtnr=$(_get_gui_vtnr)
  if [ -n "$vtnr" ] && [ "$vtnr" -ne 0 ] 2>/dev/null; then
    sudo chvt "$vtnr"
  else
    sudo chvt 2
  fi
}

gui_default() {
  sudo systemctl set-default graphical.target
}

system_default() {
  systemctl get-default
}

# Keep 'default' for backward compatibility
default() {
  system_default
}

wifi() {
  if [ -z "$1" ]; then
    >&2 echo "Usage: wifi on|ff"
    return 1
  fi
  sudo nmcli radio wifi "$1"
}

rdap() {
    if [ -z "$1" ]; then
        echo "Usage: rdap <domain>"
        return 1
    fi

    curl -sL "https://rdap.org/domain/$1" | jq -r '
        if .errorCode then
            "Error: " + (.title // "Not Found") + " (" + (.description[0] // "") + ")"
        else
            "Domain Name:       " + (.ldhName // "N/A"),
            "Registrar:         " + ((.entities[]? | select(.roles[]? == "registrar") | (.vcardArray[1][]? | select(.[0] == "fn") | .[3]) // .handle) // "N/A"),
            "Registered On:     " + ((.events[]? | select(.eventAction == "registration") | .eventDate) // "N/A"),
            "Expires On:        " + ((.events[]? | select(.eventAction == "expiration") | .eventDate) // "N/A"),
            "Updated On:        " + ((.events[]? | select(.eventAction == "last changed") | .eventDate) // "N/A"),
            "Status:            " + ((.status // []) | join(", ")),
            "Name Servers:      " + ((.nameservers // []) | map(.ldhName) | join("\n                    "))
        end
    '
}

export DISABLE_AUTOUPDATER=1

# Settings for this machine only (addresses, hosts). Not tracked in this repo.
if [ -f "$HOME/.bashrc.local" ]; then
  # shellcheck disable=SC1091
  . "$HOME/.bashrc.local"
fi

# Reconnect a Bluetooth mouse that gets stuck after monitor sleep
# (bluetoothctl connect -> org.bluez.Error.InProgress). Power-cycles the adapter.
# Set MOUSE_MAC in ~/.bashrc.local.
mouse() {
    local mac="${1:-$MOUSE_MAC}"
    if [ -z "$mac" ]; then
        >&2 echo "Usage: mouse <MAC>  (or set MOUSE_MAC in ~/.bashrc.local)"
        return 1
    fi
    bluetoothctl power off
    sleep 1
    bluetoothctl power on
    sleep 2
    bluetoothctl connect "$mac"
}
