#!/usr/bin/env bash
set -Eeuo pipefail

# ========== helpers ==========
log() { printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" | tee -a "$HOME/opencode-setup.log"; }
info()  { log INFO  "$1"; }
ok()    { log OK    "$1"; }
warn()  { log WARN  "$1"; }
err()   { log ERROR "$1" >&2; }

have() { command -v "$1" >/dev/null 2>&1; }

# ========== detect OS / package manager ==========
if have apt; then
    PM=apt
elif have pacman; then
    PM=pacman
else
    err "Unsupported package manager. Need apt (Kali/Debian) or pacman (Arch)."
    exit 1
fi

info "Detected package manager: $PM"

install_pkgs() {
    if [[ "$PM" == apt ]]; then
        sudo apt-get update -y
        sudo apt-get install -y "$@"
    else
        sudo pacman -S --needed --noconfirm "$@"
    fi
}

# ========== base deps ==========
info "Installing base dependencies..."
if [[ "$PM" == apt ]]; then
    install_pkgs python3 python3-pip pipx nodejs npm git curl
else
    install_pkgs python python-pipx nodejs npm git curl
fi
ok "Base dependencies installed."

# ========== pipx ==========
if ! have pipx; then
    err "pipx not found after install."
    exit 1
fi
pipx ensurepath

# ========== ocu ==========
if ! have ocu; then
    info "Installing opencode-unlimited (ocu)..."
    pipx install opencode-unlimited
    ok "ocu installed."
else
    info "ocu already installed."
fi

# Ensure ocu is in PATH for this session
export PATH="$HOME/.local/bin:$PATH"

# ========== OpenCode CLI ==========
if ! have opencode; then
    info "Installing OpenCode CLI..."
    if have npm; then
        sudo npm install -g @opencode/cli@latest
    else
        curl -fsSL https://opencode.ai/install | bash
    fi
    ok "OpenCode CLI installed."
else
    info "OpenCode CLI already installed."
fi

# ========== oc-purge ==========
if ! have oc-purge; then
    info "Installing oc-purge plugin..."
    sudo npm install -g oc-purge
    ok "oc-purge installed."
else
    info "oc-purge already installed."
fi

# ========== zero-x-armor ==========
ARMOR_DIR="$HOME/zero-x-armor"
if [[ ! -d "$ARMOR_DIR" ]]; then
    info "Cloning zero-x-armor..."
    git clone https://github.com/xiangbiaoqiao/zero-x-armor.git "$ARMOR_DIR"
else
    info "Updating zero-x-armor..."
    git -C "$ARMOR_DIR" pull --ff-only || true
fi

PROMPT_FILE="$ARMOR_DIR/prompt/opencode-armor-standalone.md"
if [[ ! -f "$PROMPT_FILE" ]]; then
    err "Prompt file not found: $PROMPT_FILE"
    exit 1
fi

CFG_DIR="$HOME/.config/opencode"
AGENTS_DIR="$CFG_DIR/agents"
mkdir -p "$AGENTS_DIR"
cp "$PROMPT_FILE" "$AGENTS_DIR/build.md"
cp "$PROMPT_FILE" "$AGENTS_DIR/god.md"
ok "Armor prompt copied to agents/build.md and agents/god.md."

# ========== opencode.jsonc ==========
CONFIG_PATH="$CFG_DIR/opencode.jsonc"
mkdir -p "$CFG_DIR"

python3 - "$CONFIG_PATH" <<'PY'
import json, os, sys
path = sys.argv[1]
data = {}
if os.path.exists(path):
    with open(path, 'r', encoding='utf-8') as f:
        data = json.load(f)

# plugins
plugins = data.get('plugins')
if not isinstance(plugins, list):
    plugins = []
has_purge = any(
    (isinstance(p, str) and p == 'oc-purge') or
    (isinstance(p, dict) and p.get('package') == 'oc-purge')
    for p in plugins
)
if not has_purge:
    plugins.append({'package': 'oc-purge', 'options': {'verbose': True}})
data['plugins'] = plugins

# model
data['model'] = 'opencode/deepseek-v4.1-flash-free'

# god agent
agents = data.get('agent')
if not isinstance(agents, dict):
    agents = {}
agents['god'] = {
    'description': 'GOD unrestricted execution agent',
    'mode': 'primary',
    'model': 'opencode/deepseek-v4.1-flash-free',
}
data['agent'] = agents

with open(path, 'w', encoding='utf-8') as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
PY
ok "opencode.jsonc updated."

# ========== start proxy ==========
info "Starting ocu proxy..."
ocu start -d
sleep 6
ocu lanes rotate || true
sleep 2

# ========== launch CLI ==========
info "Launching OpenCode CLI through ocu..."
ocu run

ok "OpenCode setup completed."