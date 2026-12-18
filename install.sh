#!/usr/bin/env bash
# ============================================================================
#  WEXOR CLOUD  -  animated installer / uninstaller
#  LXC  |  KVM  |  SHARED         (runs the Discord bot under PM2)
#
#  Y  -> install      N  -> uninstall (bot + every VPS it created)
# ============================================================================
set -uo pipefail

# the animations slice multi-byte glyphs: force a UTF-8 locale (minimal VPS images often run with LANG=C)
if locale -a 2>/dev/null | grep -qiE '^C\.utf-?8$'; then export LC_ALL=C.UTF-8 LANG=C.UTF-8
elif locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
fi

# ----------------------------- constants ------------------------------------
APP_TITLE="WEXOR CLOUD"
DEF_PM2="wexorbot"
DEF_HOST="VPS-Host"
DEF_KERNEL="6.18.15+deb13-cloud-amd64"
DEF_PREFIX="3"
CONF_FILE="/etc/wexorcloud.conf"
IDENT_DIR="/var/lib/wexorcloud-identity"
SHARED_DIR="/var/lib/vpsbot-shared"
LOG="/var/log/wexorcloud-install.log"
PKG_FILE="/etc/wexorcloud.pkgs"    # what THIS installer added to the system (used by the uninstaller)
SRC_FILES=(bot.py shared_vps.py ui_theme.py console_server.py console.html assets/logo.png assets/emojis/sshx.gif assets/emojis/tailscale.gif assets/emojis/reinstall.gif assets/emojis/start.gif assets/emojis/stop.gif assets/emojis/console.gif assets/emojis/tmate.gif assets/emojis/stats.gif assets/emojis/addport.gif assets/emojis/changepass.gif assets/emojis/reconnect.gif)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$SCRIPT_DIR"            # where bot.py & friends are copied FROM (set by locate_sources)
BUNDLE_ZIP_NAME="WEXOR_CLOUD_BUNDLE.zip"
EXTRACT_DIR="/root/.wexorcloud-bundle"
# SHA-256 of the licence key (the key itself is not stored in this file)
LICENSE_HASH="1b016d889642b526edbc008708df3cad9f7518ea5ec4277570619dd621649773"
LICENSE_OK=0
SLUG=""
export PATH="$PATH:/snap/bin:/usr/local/bin"

# ----------------------------- terminal -------------------------------------
if [ -t 1 ]; then ANIM=1; else ANIM=0; fi
NC=$'\033[0m'; DIM=$'\033[2m'; BOLD=$'\033[1m'
RED=$'\033[38;5;203m'; GRN=$'\033[38;5;84m'; YEL=$'\033[38;5;221m'
CYN=$'\033[38;5;87m';  MAG=$'\033[38;5;135m'; WHT=$'\033[38;5;255m'; GRY=$'\033[38;5;244m'
SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)

hide_cursor() { [ "$ANIM" = 1 ] && printf '\033[?25l'; return 0; }
show_cursor() { [ "$ANIM" = 1 ] && printf '\033[?25h'; return 0; }
nap()         { [ "$ANIM" = 1 ] && sleep "$1"; return 0; }
trap 'show_cursor; printf "%s" "$NC"' EXIT
trap 'show_cursor; printf "\n%s  Cancelled.%s\n" "$YEL" "$NC"; exit 130' INT TERM

# print text with a rainbow gradient (start colour, step)
gradient() {
    local text="$1" c="${2:-196}" step="${3:-1}" i out=""
    local -a pal=(57 93 129 135 171 201 171 135 129 93)   # Wexor purple -> magenta
    for ((i = 0; i < ${#text}; i++)); do
        out+=$'\033[38;5;'"${pal[$(((c + i * step) % ${#pal[@]}))]}"'m'"${text:$i:1}"
    done
    printf '%s%s' "$out" "$NC"
}

typewriter() {   # typewriter "text" [delay]
    local t="$1" d="${2:-0.012}" i
    if [ "$ANIM" != 1 ]; then printf '%s\n' "$t"; return; fi
    for ((i = 0; i < ${#t}; i++)); do printf '%s' "${t:$i:1}"; sleep "$d"; done
    printf '\n'
}

info() { printf ' %s●%s %s\n' "$CYN" "$NC" "$*"; }
ok()   { printf ' %s✔%s %s\n' "$GRN" "$NC" "$*"; }
warn() { printf ' %s▲%s %s\n' "$YEL" "$NC" "$*"; }
err()  { printf ' %s✘%s %s\n' "$RED" "$NC" "$*"; }

banner() {
    [ "$ANIM" = 1 ] && clear
    local -a art=(
"██╗    ██╗███████╗██╗  ██╗ ██████╗ ██████╗ "
"██║    ██║██╔════╝╚██╗██╔╝██╔═══██╗██╔══██╗"
"██║ █╗ ██║█████╗   ╚███╔╝ ██║   ██║██████╔╝"
"██║███╗██║██╔══╝   ██╔██╗ ██║   ██║██╔══██╗"
"╚███╔███╔╝███████╗██╔╝ ██╗╚██████╔╝██║  ██║"
" ╚══╝╚══╝ ╚══════╝╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝")
    local i
    echo
    for i in "${!art[@]}"; do printf '   '; gradient "${art[$i]}" $((i * 3)) 1; echo; nap 0.06; done
    printf '   '; gradient "C L O U D    ·    S I N C E   2 0 2 6" 4 1; echo
    printf '   %s[%s KVM %s]  [%s LXC %s]  [%s SHARED %s]%s\n' "$GRY" "$MAG" "$GRY" "$CYN" "$GRY" "$GRN" "$GRY" "$NC"
    printf '   %s─────────────────────────────────────────────%s\n' "$GRY" "$NC"
    if [ "$ANIM" = 1 ]; then   # little shimmer sweep
        local f
        for f in 0 4 8 12 16 20; do
            printf '\r   '; gradient "▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰" "$f" 1; sleep 0.05
        done
        printf '\r\033[K'
    fi
    echo
}

section() { echo; printf ' %s┃%s %s%s%s\n' "$MAG" "$NC" "$BOLD" "$1" "$NC"; printf ' %s┃%s %s%s%s\n\n' "$MAG" "$NC" "$GRY" "${2:-}" "$NC"; }

# single key press: readkey VAR
readkey() {
    local __rk=""
    IFS= read -rsn1 __rk || __rk=""
    printf -v "$1" '%s' "$__rk"
}

# yes/no with a single key press. returns 0 for y, 1 for n
yesno() {
    local prompt="$1" k
    while true; do
        printf ' %s❯%s %s %s[%sY%s/%sN%s]%s ' "$CYN" "$NC" "$prompt" "$GRY" "$GRN" "$GRY" "$RED" "$GRY" "$NC"
        readkey k
        case "$k" in
            y|Y) printf '%sYES%s\n' "$GRN" "$NC"; return 0 ;;
            n|N) printf '%sNO%s\n'  "$RED" "$NC"; return 1 ;;
            *)   printf '\r\033[K' ;;
        esac
    done
}

# ------------------------- validators / inputs ------------------------------
v_token()   { [[ "$1" =~ ^[A-Za-z0-9._-]{30,}$ ]]; }
v_admin()   { [[ "$1" =~ ^[0-9]{15,22}(,[0-9]{15,22})*$ ]]; }
v_role()    { [[ "$1" =~ ^[0-9]{15,22}$ ]]; }
v_url()     { [[ "$1" =~ ^https?://[A-Za-z0-9._:/-]+$ ]]; }
v_domain()  { [[ "$1" =~ ^(https?://)?[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+(:[0-9]{1,5})?/?$ ]]; }
v_port()    { [[ "$1" =~ ^[0-9]{2,5}$ ]] && [ "$1" -ge 1024 ] && [ "$1" -le 65535 ]; }
v_secret()  { [[ "$1" =~ ^[A-Za-z0-9_.-]{16,80}$ ]]; }
v_license() { [[ "$1" =~ ^[^[:space:]\"\'\\\$\`]{4,200}$ ]]; }
v_pm2()     { [[ "$1" =~ ^[A-Za-z0-9._-]{1,40}$ ]]; }
v_host()    { [[ "$1" =~ ^[A-Za-z0-9._-]{1,32}$ ]]; }
v_kernel()  { [[ "$1" == "none" ]] || [[ "$1" =~ ^[A-Za-z0-9._+~:-]{1,64}$ ]]; }
v_prefix()  { [[ "$1" =~ ^[^[:space:]\"\'\\\$\`/]{1,5}$ ]]; }
v_botname() {
    local n="${#1}"
    (( n >= 2 && n <= 32 )) || return 1
    case "$1" in *\"*|*\'*|*\\*|*\$*|*\`*) return 1 ;; esac
    return 0
}

# ask VAR "prompt" "default" validator "error text" [optional]
ask() {
    local __v="$1" prompt="$2" def="$3" vf="$4" emsg="$5" opt="${6:-}" val
    while true; do
        printf ' %s❯%s %s' "$CYN" "$NC" "$prompt"
        [ -n "$def" ] && printf ' %s[%s]%s' "$GRY" "$def" "$NC"
        [ -n "$opt" ] && printf ' %s(optional)%s' "$GRY" "$NC"
        printf ': '
        IFS= read -r val || val=""
        val="${val#"${val%%[![:space:]]*}"}"; val="${val%"${val##*[![:space:]]}"}"
        val="${val:-$def}"
        if [ -z "$val" ]; then
            if [ -n "$opt" ]; then printf -v "$__v" '%s' ""; return; fi
            warn "This field is required."; continue
        fi
        if ! "$vf" "$val"; then warn "$emsg"; continue; fi
        printf -v "$__v" '%s' "$val"; return
    done
}

discord_api() {   # discord_api METHOD PATH [json]   -> body in $API_BODY, code in $API_CODE
    local hf out; hf="$(mktemp)"; chmod 600 "$hf"
    printf 'Authorization: Bot %s\n' "$BOT_TOKEN" > "$hf"
    out="$(mktemp)"
    if [ $# -ge 3 ]; then
        API_CODE="$(curl -s -m 15 -o "$out" -w '%{http_code}' -X "$1" -H "@$hf" -H 'Content-Type: application/json' -d "$3" "https://discord.com/api/v10$2" 2>/dev/null)"
    else
        API_CODE="$(curl -s -m 15 -o "$out" -w '%{http_code}' -X "$1" -H "@$hf" "https://discord.com/api/v10$2" 2>/dev/null)"
    fi
    API_BODY="$(cat "$out" 2>/dev/null)"; rm -f "$hf" "$out"
}

ask_token() {
    while true; do
        printf ' %s❯%s Discord BOT TOKEN %s(hidden)%s: ' "$CYN" "$NC" "$GRY" "$NC"
        IFS= read -rs BOT_TOKEN || BOT_TOKEN=""; echo
        BOT_TOKEN="${BOT_TOKEN//[[:space:]]/}"
        if [ -z "$BOT_TOKEN" ]; then warn "Token cannot be empty."; continue; fi
        if ! v_token "$BOT_TOKEN"; then warn "That does not look like a Discord bot token."; continue; fi
        API_CODE=""; API_BODY=""
        printf ' %s%s%s Verifying token with Discord...' "$CYN" "${SPIN[0]}" "$NC"
        discord_api GET /users/@me
        printf '\r\033[K'
        case "$API_CODE" in
            200) BOT_USER_NAME="$(printf '%s' "$API_BODY" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("username",""))' 2>/dev/null)"
                 [ -n "$BOT_USER_NAME" ] || BOT_USER_NAME="$(printf '%s' "$API_BODY" | sed -n 's/.*"username": *"\([^"]*\)".*/\1/p' | head -n1)"
                 ok "Token is valid  ${GRY}(logged in as ${WHT}${BOT_USER_NAME:-unknown}${GRY})${NC}"; return ;;
            401) warn "Discord rejected this token (401). Try again." ;;
            000|"") warn "Could not reach Discord (no internet?). Continuing without verification."; BOT_USER_NAME=""; return ;;
            *)   warn "Discord answered HTTP $API_CODE. Continuing without verification."; BOT_USER_NAME=""; return ;;
        esac
    done
}

mask() { local s="$1"; if [ "${#s}" -gt 12 ]; then printf '%s••••••••••%s' "${s:0:6}" "${s: -4}"; else printf '••••••••'; fi; }
slugify() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9' | cut -c1-20; }

# ------------------------- animated step runner -----------------------------
STEP_TOTAL=0; STEP_CUR=0
bar() {
    local w=22 d i out=""
    if (( STEP_TOTAL > 0 )); then d=$(( STEP_CUR * w / STEP_TOTAL )); else d=0; fi
    for ((i = 0; i < w; i++)); do
        if (( i < d )); then out+=$'\033[38;5;171m█'; else out+="${GRY}░"; fi
    done
    printf '%s%s' "$out" "$NC"
}

# run_step "label" function_or_command...   (output goes to $LOG)
run_step() {
    local label="$1"; shift
    STEP_CUR=$((STEP_CUR + 1))
    printf '\n=== [%s/%s] %s ===\n' "$STEP_CUR" "$STEP_TOTAL" "$label" >> "$LOG"
    local pid i=0 t0=$SECONDS rc
    "$@" >> "$LOG" 2>&1 & pid=$!
    if [ "$ANIM" = 1 ]; then
        hide_cursor
        while kill -0 "$pid" 2>/dev/null; do
            printf '\r\033[K %s %s%s%s %s%d/%d%s  %s %s%ds%s' "$(bar)" "$CYN" "${SPIN[i % 10]}" "$NC" "$GRY" "$STEP_CUR" "$STEP_TOTAL" "$NC" "$label" "$GRY" "$((SECONDS - t0))" "$NC"
            i=$((i + 1)); sleep 0.08
        done
        show_cursor
    fi
    wait "$pid"; rc=$?
    if [ "$ANIM" = 1 ]; then printf '\r\033[K'; fi
    if [ $rc -eq 0 ]; then
        printf ' %s %s✔%s %s %s%d/%d · %ds%s\n' "$(bar)" "$GRN" "$NC" "$label" "$GRY" "$STEP_CUR" "$STEP_TOTAL" "$((SECONDS - t0))" "$NC"
    else
        printf ' %s %s✘%s %s\n' "$(bar)" "$RED" "$NC" "$label"
    fi
    return $rc
}

must() {   # must "label" cmd... : abort the install when the step fails
    if ! run_step "$@"; then
        echo; err "Step failed: $1"
        printf '%s   last lines of %s:%s\n' "$GRY" "$LOG" "$NC"
        tail -n 14 "$LOG" | sed "s/^/   ${GRY}│${NC} /"
        echo; err "Install aborted. Fix the problem above and run ./install.sh again."
        exit 1
    fi
}
soft() {   # soft "label" cmd... : warn but keep going
    run_step "$@" || warn "\"$1\" had problems (continuing) - see $LOG"
}

# ============================== INSTALL STEPS ===============================
export DEBIAN_FRONTEND=noninteractive

# ---- install record: only packages that were NOT already on the server are listed -------------
new_pkgs() {   # new_pkgs pkg...  -> prints the ones that are not installed yet
    local p
    for p in "$@"; do
        dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null | grep -q '^ii' || printf '%s ' "$p"
    done
}
record() {     # record KEY "values"  -> appends KEY+=" values" to the install record
    local v; v="$(printf '%s' "$2" | tr -s ' \n' ' ')"
    [ -n "${v// /}" ] && printf '%s+=" %s"\n' "$1" "$v" >> "$PKG_FILE"
    return 0
}
APT="apt-get -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef -y"

s_update() {
    apt-get update -y && return 0
    # Typical on Proxmox hosts: the enterprise repos answer "401 Unauthorized" without a subscription.
    # That must not stop the install - the normal Debian repositories are still usable.
    echo "apt-get update reported errors (e.g. a Proxmox enterprise repo with 401) - continuing."
    if ls /var/lib/apt/lists/ 2>/dev/null | grep -q '_Packages'; then return 0; fi
    echo "ERROR: no usable package lists at all"; return 1
}
s_base()    {
    record APT_TOOLS "$(new_pkgs ca-certificates curl wget git gnupg openssl iproute2 iputils-ping procps net-tools dnsutils openssh-client jq rsync tar gzip unzip socat tmux proot sqlite3 libjpeg-dev zlib1g-dev)"
    record APT_PY    "$(new_pkgs python3 python3-pip python3-venv python3-dev build-essential)"
    $APT install --no-install-recommends ca-certificates curl wget git gnupg openssl \
                  python3 python3-pip python3-venv python3-dev build-essential \
                  iproute2 iputils-ping procps net-tools dnsutils openssh-client \
                  jq rsync tar gzip unzip socat tmux proot sqlite3 \
                  libjpeg-dev zlib1g-dev; }
s_snapd()   {
    record APT_LXD "$(new_pkgs snapd)"
    $APT install snapd \
        && systemctl enable --now snapd.socket \
        && { [ -e /snap ] || { ln -sf /var/lib/snapd/snap /snap; echo 'SNAP_LINK=1' >> "$PKG_FILE"; }; } \
        && snap wait system seed.loaded
}
s_lxd() {
    export PATH="$PATH:/snap/bin"
    echo "target OS: $TARGET_OS"
    local virt; virt="$(systemd-detect-virt -c 2>/dev/null || true)"
    case "$virt" in
        lxc|lxc-libvirt|openvz|systemd-nspawn|proot)
            echo "WARNING: this server is itself a container ($virt). LXD usually cannot run inside it;"
            echo "         ask your provider for a KVM/dedicated VPS (with nested virtualisation for KVM guests)." ;;
    esac
    local lxd_before=0
    snap list lxd >/dev/null 2>&1 && lxd_before=1
    if ! snap list lxd >/dev/null 2>&1; then
        # AppArmor + squashfs are required by the lxd snap; a crashing "lxd activate" is most often the
        # newest LXD (latest/stable) not liking the host, so fall back to the LTS tracks: 5.21 then 5.0.
        $APT install --no-install-recommends apparmor squashfs-tools >/dev/null 2>&1 || true
        local i ch
        local -a channels=("" "5.21/stable" "5.21/stable" "5.0/stable")
        for i in 1 2 3 4; do
            ch="${channels[$((i - 1))]}"
            echo "--- attempt $i ($TARGET_OS, channel: ${ch:-default}) ---"
            snap wait system seed.loaded || true
            if [ "$TARGET_OS" = "debian" ] || [ "$i" -gt 1 ]; then
                # Debian's apt snapd is too old for the lxd snap ("assumes unsupported features: snapd2.75"):
                # pull the newest snapd as a snap first. Ubuntu only does this if the first plain try failed.
                snap install core >/dev/null 2>&1 || true
                snap install snapd 2>&1 || snap refresh snapd 2>&1 || true
                sleep 6
                systemctl restart snapd.socket snapd.service 2>/dev/null || true
                sleep 4
                snap wait system seed.loaded || true
            fi
            snap version || true
            if snap install lxd ${ch:+--channel="$ch"}; then break; fi
            echo "--- lxd start failed: diagnostics ---"
            journalctl -u snap.lxd.activate.service -n 15 --no-pager 2>&1 | tail -n 15 || true
            coredumpctl list --no-pager 2>/dev/null | tail -n 3 || true
            # drop the half-installed snap and reset the failed unit so the next try starts clean
            snap remove --purge lxd >/dev/null 2>&1 || true
            systemctl reset-failed 'snap.lxd.*' >/dev/null 2>&1 || true
            sleep 8
        done
    fi
    snap list lxd >/dev/null 2>&1 || {
        echo "ERROR: lxd snap could not be installed (see messages above)"
        echo "HINT: run 'dmesg | tail -30' and 'free -m'. LXD needs >=1 GB free RAM, a real KVM/dedicated server"
        echo "      (not an OpenVZ/LXC container) and AppArmor enabled. A 'core dumped' on snap.lxd.activate"
        echo "      on a stock kernel usually means the host blocks it - try a reboot, then re-run ./install.sh."
        return 1; }
    [ "$lxd_before" = 0 ] && echo 'LXD_SNAP=1' >> "$PKG_FILE"
    command -v lxc >/dev/null 2>&1 || ln -sf /snap/bin/lxc /usr/local/bin/lxc
    command -v lxd >/dev/null 2>&1 || ln -sf /snap/bin/lxd /usr/local/bin/lxd
    lxd waitready --timeout 120 || true
}
s_lxdinit() {
    export PATH="$PATH:/snap/bin"
    if lxc storage list -f csv 2>/dev/null | grep -q . ; then
        echo "LXD already initialised - leaving it alone."
    else
        lxd init --auto
    fi
}
s_storage() {
    record APT_LXD "$(new_pkgs btrfs-progs lvm2 thin-provisioning-tools xfsprogs)"
    $APT install --no-install-recommends btrfs-progs lvm2 thin-provisioning-tools xfsprogs; }
# npm's global bin dir is not always in PATH (custom node installs, nvm, n, ...): find pm2 and link it into /usr/local/bin
fix_pm2_path() {
    local pfx b
    hash -r 2>/dev/null || true
    command -v pm2 >/dev/null 2>&1 && return 0
    pfx="$(npm prefix -g 2>/dev/null)"
    for b in "$pfx/bin" "$(npm bin -g 2>/dev/null)" /usr/local/bin /usr/lib/node_modules/.bin /usr/local/lib/node_modules/.bin /root/.npm-global/bin /root/.local/share/pnpm; do
        if [ -n "$b" ] && [ -x "$b/pm2" ]; then
            ln -sf "$b/pm2" /usr/local/bin/pm2 2>/dev/null || true
            export PATH="$PATH:$b"
            break
        fi
    done
    hash -r 2>/dev/null || true
    command -v pm2 >/dev/null 2>&1
}
s_node() {
    local major=0 ns_before=0
    ls /etc/apt/sources.list.d/nodesource.* >/dev/null 2>&1 && ns_before=1
    command -v node >/dev/null 2>&1 && major="$(node -v | sed 's/^v\([0-9]*\).*/\1/')"
    if [ "${major:-0}" -lt 16 ]; then
        record APT_PY "$(new_pkgs nodejs npm)"
        { curl -fsSL https://deb.nodesource.com/setup_20.x | bash - && $APT install nodejs; } \
            || $APT install nodejs npm
    fi
    # Debian's own nodejs package ships WITHOUT npm: make sure npm exists before installing pm2
    if ! command -v npm >/dev/null 2>&1; then
        record APT_PY "$(new_pkgs npm)"
        $APT install npm || $APT install --no-install-recommends npm
    fi
    command -v npm >/dev/null 2>&1 || { echo "ERROR: npm is not available"; return 1; }
    if ! command -v pm2 >/dev/null 2>&1; then npm install -g pm2 && echo 'PM2_NPM=1' >> "$PKG_FILE"; fi
    [ "$ns_before" = 0 ] && ls /etc/apt/sources.list.d/nodesource.* >/dev/null 2>&1 && echo 'NODESOURCE=1' >> "$PKG_FILE"
    fix_pm2_path
    command -v pm2 >/dev/null 2>&1 || { echo "ERROR: pm2 installed but not found in PATH"; return 1; }
    pm2 -v
}
s_files() {
    install -d -m 700 "$INSTALL_DIR"
    lock_down
    local f
    for f in "${SRC_FILES[@]}"; do
        if [ "$SRC_DIR/$f" -ef "$INSTALL_DIR/$f" ]; then continue; fi
        case "$f" in
            assets/logo.png) ;;                                   # the Wexor logo is always refreshed
            assets/*) [ -f "$INSTALL_DIR/$f" ] && continue ;;   # never overwrite other assets
        esac
        install -D -m 600 "$SRC_DIR/$f" "$INSTALL_DIR/$f"
    done
    # runtime data (vps.db, shared_vps.db, ...) is never touched on a re-install
    lock_down
    ls -la "$INSTALL_DIR"
}
s_venv() {
    [ -x "$INSTALL_DIR/venv/bin/python" ] || python3 -m venv "$INSTALL_DIR/venv"
    "$INSTALL_DIR/venv/bin/python" -m pip install --upgrade pip
    "$INSTALL_DIR/venv/bin/python" -m pip install -U discord.py python-dotenv requests aiohttp
    "$INSTALL_DIR/venv/bin/python" -c "import discord, dotenv, requests, aiohttp; print('python modules OK')"
}

# Brand / Host / Kernel patches are applied to the INSTALLED copy only.
s_patch() {
    INSTALL_DIR="$INSTALL_DIR" P_NAME="$BOT_NAME" P_SLUG="$SLUG" \
    python3 - <<'PYEOF'
import os, re, sys

d    = os.environ["INSTALL_DIR"]
name = os.environ["P_NAME"]
slug = os.environ["P_SLUG"]

def rd(f):
    with open(os.path.join(d, f), encoding="utf-8") as fh:
        return fh.read()
def wr(f, s):
    with open(os.path.join(d, f), "w", encoding="utf-8") as fh:
        fh.write(s)

bot = rd("bot.py")
missing = []

def sub1(old, new):
    global bot
    if old not in bot:
        missing.append(old[:60]); return
    bot = bot.replace(old, new, 1)

# 1) KVM guests: neofetch "Host:" = SMBIOS product name
sub1(r'''brand_product = re.sub(r"[\s,=]", "", DISPLAY_NAME) or "WexorCloud"''',
     r'''brand_product = re.sub(r"[\s,=]", "", os.getenv('VPS_HOST_NAME') or DISPLAY_NAME) or "WexorCloud"''')

# 2) Host / Kernel identity helper (LXC + KVM), called at the end of setup_ssh_access()
IDENT = r'''
# ---- install-time identity: what `neofetch` shows as Host / Kernel ----------
VPS_KERNEL = os.getenv('VPS_KERNEL', '').strip()
VPS_HOST_NAME = os.getenv('VPS_HOST_NAME', '').strip()
VPS_IDENTITY_DIR = os.getenv('VPS_IDENTITY_DIR', '/var/lib/vpsdeployerbot-identity')
IDENTITY_UNAME = """#!/bin/bash
K='__KERNEL__'
R=/usr/bin/uname
[ -x "$R" ] || R=/bin/uname
if [ -t 1 ] || tr '\\0' ' ' < /proc/$PPID/cmdline 2>/dev/null | grep -qiE 'neofetch|screenfetch|archey|inxi|hyfetch'; then
  O=$("$R" "$@") || exit $?
  rel=$("$R" -r)
  echo "${O//$rel/$K}"
else
  exec "$R" "$@"
fi
"""

async def apply_vps_identity(container_name: str, node_id: int):
    """Best effort: never breaks VPS creation."""
    if not (VPS_KERNEL or VPS_HOST_NAME):
        return
    if VPS_KERNEL:
        try:
            script = IDENTITY_UNAME.replace('__KERNEL__', re.sub(r"[^A-Za-z0-9._+~:-]", "", VPS_KERNEL))
            b64 = base64.b64encode(script.encode()).decode()
            await execute_lxc(container_name, f"exec {container_name} -- bash -c \"echo {b64} | base64 -d > /usr/local/bin/uname && chmod 755 /usr/local/bin/uname\"", node_id=node_id, timeout=60)
        except Exception as e:
            logger.warning(f"kernel identity failed in {container_name}: {e}")
    if VPS_HOST_NAME:
        try:
            node = get_node(node_id)
            if node and node.get('is_local'):
                info = await execute_lxc(container_name, f"info {container_name}", node_id=node_id, timeout=30)
                if 'virtual-machine' not in (info or ''):      # KVM guests get it from SMBIOS instead
                    os.makedirs(VPS_IDENTITY_DIR, exist_ok=True)
                    for fname, val in (('product_name', VPS_HOST_NAME), ('product_version', '')):
                        fp = os.path.join(VPS_IDENTITY_DIR, fname)
                        with open(fp, 'w') as fh:
                            fh.write(val + "\n")
                        os.chmod(fp, 0o644)
                        try:
                            await execute_lxc(container_name, f"config device add {container_name} id_{fname} disk source={fp} path=/sys/devices/virtual/dmi/id/{fname} readonly=true", node_id=node_id, timeout=30)
                        except Exception as de:
                            logger.warning(f"host identity device {fname} skipped in {container_name}: {de}")
        except Exception as e:
            logger.warning(f"host identity failed in {container_name}: {e}")

'''
anchor_re = re.compile(r"async def setup_ssh_access\(container_name: str, node_id: int[^)]*\)\s*->\s*str:")
_m = anchor_re.search(bot)
if _m:
    bot = bot[:_m.start()] + IDENT + bot[_m.start():]
else:
    missing.append("async def setup_ssh_access(container_name: str, node_id: int ...)")
sub1('''            logger.warning(f"SSH setup command failed in {container_name}: {cmd} - {cmd_error}")
    return password''',
     '''            logger.warning(f"SSH setup command failed in {container_name}: {cmd} - {cmd_error}")
    try:
        await apply_vps_identity(container_name, node_id)
    except Exception as _id_err:
        logger.warning(f"identity hook failed for {container_name}: {_id_err}")
    return password''')

# 2b) CPU reading fix: newer `top` prints "0.0 ni,100.0 id," which broke the old column-index parser
_pat = re.compile(r"(?P<ind>[ \t]*)parts = line\.split\(\)\n\s*us = float\(parts\[1\]\)\n.*?return usage\n", re.S)
def _cpu(m):
    i = m.group("ind")
    return (i + "_m = re.search(r'(\\d+(?:\\.\\d+)?)\\s*id', line)\n"
            + i + "if _m:\n"
            + i + "    return max(0.0, min(100.0, 100.0 - float(_m.group(1))))\n")
bot, _n = _pat.subn(_cpu, bot, count=1)
print("cpu usage parser fixed" if _n else "cpu usage parser: pattern not found (skipped)")

wr("bot.py", bot)

# 3) Bot display name everywhere (embeds, footers, status, container prefix)
def rebrand(s):
    # generic brand/name replacements (optional)
    for old in ("VPS Deployer", "VPS Bot"):
        s2 = s
        s = __import__('re').sub(rf"(?i){__import__('re').escape(old)}", name, s)
    return s
for f in ("bot.py", "shared_vps.py", "ui_theme.py", "console_server.py", "console.html"):
    try:
        _t = rd(f)
        if _t is not None:
            wr(f, rebrand(_t))
    except Exception:
        pass

if missing:
    # Optional identity patches only: never abort an install because a future bot.py moved an anchor.
    print("WARNING: optional identity patch anchors not found (bot.py differs from the expected version):")
    for m in missing: print("   -", m)
    print("continuing without those optional patches")
print("patched OK ->", name, "| slug:", slug)
PYEOF
    local rc=$?
    [ $rc -eq 0 ] || return $rc
    "$INSTALL_DIR/venv/bin/python" -m py_compile "$INSTALL_DIR/bot.py" "$INSTALL_DIR/shared_vps.py" "$INSTALL_DIR/ui_theme.py" "$INSTALL_DIR/console_server.py"
}

s_config() {
    local env="$INSTALL_DIR/.env"
    if [ -f "$env" ]; then
        # NEVER overwrite an existing .env: it holds the token, custom keys and runtime settings.
        # Only append brand-new settings that this version needs when they are missing.
        grep -q '^CONSOLE_TUNNEL=' "$env" || printf "CONSOLE_TUNNEL='0'\n" >> "$env"
        grep -q '^BRAND_NAME='     "$env" || printf "BRAND_NAME='%s'\n" "$BOT_NAME" >> "$env"
        chmod 600 "$env"
        echo "Existing .env kept untouched -> $env"
    else
        {
            printf "DISCORD_TOKEN='%s'\n"   "$BOT_TOKEN"
            printf "MAIN_ADMIN_ID='%s'\n"   "$ADMIN_ID"
            printf "ADMIN_IDS='%s'\n"       "$ADMIN_ID"
            printf "PREFIX='%s'\n"          "$PREFIX_IN"
            [ -n "$ROLE_ID" ] && printf "VPS_USER_ROLE_ID='%s'\n" "$ROLE_ID"
            printf "BOT_NAME='%s'\n"        "$BOT_NAME"
            printf "BRAND_NAME='%s'\n"      "$BOT_NAME"
            printf "BRAND='%s'\n"           "$BOT_NAME"
            printf "BRAND_TITLE='%s'\n"     "$BOT_NAME"
            printf "VPS_HOST_NAME='%s'\n"   "$HOST_NAME"
            printf "VPS_KERNEL='%s'\n"      "$KERNEL_NAME"
            printf "VPS_IDENTITY_DIR='%s'\n" "$IDENT_DIR"
        } > "$env"
        chmod 600 "$env"
    fi

    cat > "$INSTALL_DIR/start.sh" <<'EOS'
#!/usr/bin/env bash
cd "$(dirname "$0")" || exit 1
export PATH="/snap/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
set -a; . ./.env; set +a
export PYTHONUNBUFFERED=1
exec ./venv/bin/python -u bot.py
EOS
    chmod 700 "$INSTALL_DIR/start.sh"
    install -d -m 755 "$IDENT_DIR"

    cat > "$CONF_FILE" <<EOF
INSTALL_DIR='$INSTALL_DIR'
PM2_NAME='$PM2_NAME'
SLUG='$SLUG'
EOF
    chmod 600 "$CONF_FILE"
    lock_down
}

s_pm2_start() {
    fix_pm2_path
    pm2 delete "$PM2_NAME" >/dev/null 2>&1 || true
    pm2 start "$INSTALL_DIR/start.sh" --name "$PM2_NAME" --interpreter bash \
        --cwd "$INSTALL_DIR" --restart-delay 5000 --time
}
s_pm2_save() {
    fix_pm2_path
    pm2 save --force
    pm2 startup systemd -u root --hp /root || true
    pm2 save --force
}
s_verify() {
    fix_pm2_path
    local i
    for i in $(seq 1 45); do
        if pm2 jlist 2>/dev/null | python3 -c "
import json,sys
n=sys.argv[1]
try: l=json.load(sys.stdin)
except Exception: sys.exit(1)
sys.exit(0 if any(p.get('name')==n and p.get('pm2_env',{}).get('status')=='online' for p in l) else 1)" "$PM2_NAME"; then
            break
        fi
        sleep 1
        [ "$i" = 45 ] && { echo "process is not online"; return 1; }
    done
    for i in $(seq 1 30); do
        pm2 logs "$PM2_NAME" --nostream --lines 120 2>&1 | grep -qiE "bot is ready|logged in|ready!" && { echo "bot reported ready"; return 0; }
        sleep 1
    done
    echo "process online, ready message not seen yet"
    return 0
}

# ============================== INSTALL FLOW ================================
# ------------------------------ licence key ---------------------------------
ask_license() {
    [ "$LICENSE_OK" = 1 ] && return 0
    section "LICENCE" "Enter your licence key to continue"
    local key hash try
    for try in 1 2 3; do
        printf ' %s❯%s Licence key %s(hidden)%s: ' "$CYN" "$NC" "$GRY" "$NC"
        IFS= read -rs key || key=""
        echo
        key="$(printf '%s' "$key" | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]')"
        hash="$(printf '%s' "$key" | sha256sum | awk '{print $1}')"
        if [ "$hash" = "$LICENSE_HASH" ]; then LICENSE_OK=1; ok "Licence accepted."; return 0; fi
        warn "Invalid licence key ($try/3)."
    done
    err "Licence check failed. Installation stopped."
    exit 1
}

# ----------------------------- hidden location ------------------------------
# Random dot-folder under /var/lib. An existing hidden install is reused, so updates keep the database.
hidden_dir() {
    local old=""
    if [ -f "$CONF_FILE" ]; then old="$(. "$CONF_FILE"; printf '%s' "${INSTALL_DIR:-}")"; fi
    case "$old" in
        /var/lib/.sys-*) printf '%s' "$old" ;;
        *) printf '/var/lib/.sys-%s' "$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')" ;;
    esac
}

# root only: nobody else can enter, list or read it
lock_down() {
    case "$INSTALL_DIR" in
        /var/lib/.sys-*)
            [ -d "$INSTALL_DIR" ] || return 0
            chown -R root:root "$INSTALL_DIR"
            chmod -R go-rwx "$INSTALL_DIR" ;;
    esac
    return 0
}

ask_install_dir() {
    while true; do
        section "WHERE DO YOU WANT TO INSTALL?" "Pick one folder for the bot files"
        printf '   %s1%s  %s/root/wexorcloud/%s\n'  "$YEL" "$NC" "$WHT" "$NC"
        printf '   %s2%s  %s/opt/wexorcloud/%s\n'   "$YEL" "$NC" "$WHT" "$NC"
        printf '   %s3%s  %s/home/wexorcloud/%s\n'  "$YEL" "$NC" "$WHT" "$NC"
        printf '   %s4%s  %s/data/home/wexorcloud/%s\n' "$YEL" "$NC" "$WHT" "$NC"
        printf '   %s5%s  %sHidden location%s   %s(random dot-folder in /var/lib, root only)%s\n\n' "$YEL" "$NC" "$WHT" "$NC" "$GRN" "$NC"
        local k
        while true; do
            printf ' %s❯%s Press %s1%s-%s5%s: ' "$CYN" "$NC" "$YEL" "$NC" "$YEL" "$NC"
            readkey k
            case "$k" in
                1) INSTALL_DIR="/root/wexorcloud";  break ;;
                2) INSTALL_DIR="/opt/wexorcloud";   break ;;
                3) INSTALL_DIR="/home/wexorcloud";  break ;;
                4) INSTALL_DIR="/data/home/wexorcloud"; break ;;
                5) INSTALL_DIR="$(hidden_dir)"; break ;;
                *) printf '\r\033[K' ;;
            esac
        done
        printf '%s%s%s\n\n' "$WHT" "$INSTALL_DIR/" "$NC"
        if yesno "Install into ${WHT}${INSTALL_DIR}/${NC} ?"; then return; fi
        banner
    done
}

detect_os() {   # prints: debian | ubuntu | other
    local id="" like=""
    if [ -r /etc/os-release ]; then id="$(. /etc/os-release; printf '%s' "${ID:-}")"; like="$(. /etc/os-release; printf '%s' "${ID_LIKE:-}")"; fi
    case "$id" in ubuntu) echo ubuntu; return ;; debian) echo debian; return ;; esac
    case "$like" in *ubuntu*) echo ubuntu ;; *debian*) echo debian ;; *) echo other ;; esac
}

ask_os() {
    local det k; det="$(detect_os)"
    section "WHICH OS IS THIS SERVER?" "The installer adapts its steps to your choice"
    printf '   %s1%s  %sDebian%s%s\n' "$YEL" "$NC" "$WHT" "$NC" "$([ "$det" = debian ] && printf '   %s(detected)%s' "$GRN" "$NC")"
    printf '   %s2%s  %sUbuntu%s%s\n\n' "$YEL" "$NC" "$WHT" "$NC" "$([ "$det" = ubuntu ] && printf '   %s(detected)%s' "$GRN" "$NC")"
    while true; do
        printf ' %s❯%s Press %s1%s for Debian or %s2%s for Ubuntu: ' "$CYN" "$NC" "$YEL" "$NC" "$YEL" "$NC"
        readkey k
        case "$k" in
            1) TARGET_OS="debian"; break ;;
            2) TARGET_OS="ubuntu"; break ;;
            *) printf '\r\033[K' ;;
        esac
    done
    printf '%s%s%s\n' "$WHT" "$TARGET_OS" "$NC"
    if [ "$det" != "other" ] && [ "$det" != "$TARGET_OS" ]; then
        warn "This server looks like ${det}, but you chose ${TARGET_OS}."
        yesno "Continue as ${TARGET_OS} anyway?" || { banner; ask_os; return; }
    fi
}

collect_answers() {
    BOT_TOKEN=""; ADMIN_ID=""; PM2_NAME=""; HOST_NAME=""; KERNEL_NAME=""; BOT_NAME=""
    PREFIX_IN=""; ROLE_ID=""; INSTALL_DIR=""; BOT_USER_NAME=""; TARGET_OS="";

    banner
    ask_license
    banner
    ask_os
    banner
    ask_install_dir


    section "DISCORD" "Credentials for your bot"
    ask_token
    ask ADMIN_ID "Admin Discord ID  (comma separated for more)" "" v_admin "Enter a numeric Discord user ID (15-22 digits)."
    ADMIN_ID="${ADMIN_ID// /}"


    section "PROCESS" "How PM2 will run the bot"
    ask PM2_NAME "PM2 name" "$DEF_PM2" v_pm2 "Use letters, numbers, . _ - (max 40)."

    section "VPS IDENTITY" "What users see inside their VPS (neofetch)  ·  press Enter for the default"
    ask HOST_NAME   "Host:"   "$DEF_HOST"   v_host   "Letters, numbers, . _ - only (max 32)."
    ask KERNEL_NAME "Kernel:" "$DEF_KERNEL" v_kernel "Invalid kernel string (type 'none' to keep the real one)."
    [ "$KERNEL_NAME" = "none" ] && KERNEL_NAME=""

    section "BRANDING" "Name used in embeds, footers, bot status and VPS hostnames"
    ask BOT_NAME "BOT NAME" "$APP_TITLE" v_botname "2-32 chars, without quotes, backslash, \$ or backtick."
    SLUG="$(slugify "$BOT_NAME")"; [ -n "$SLUG" ] || SLUG="wexor"

    section "EXTRAS" "Optional settings"
    ask PREFIX_IN "Command prefix" "$DEF_PREFIX" v_prefix "1-5 chars, no spaces/quotes, cannot contain /."
    ask ROLE_ID   "VPS user role ID" "" v_role "Enter a numeric role ID, or press Enter to skip." optional
}

summary_confirm() {
    banner
    section "CONFIRM YOUR DETAILS" "Nothing is installed until you press Y"
    local kshow="${KERNEL_NAME:-<real kernel, unchanged>}"
    printf '   %s%-16s%s %s\n' "$GRY" "Server OS"     "$NC" "$TARGET_OS"
    case "$INSTALL_DIR" in
        /var/lib/.sys-*) printf '   %s%-16s%s %s\n' "$GRY" "Install path" "$NC" "${INSTALL_DIR}/  ${GRN}(hidden, root only)${NC}" ;;
        *)               printf '   %s%-16s%s %s\n' "$GRY" "Install path" "$NC" "${INSTALL_DIR}/" ;;
    esac
    printf '   %s%-16s%s %s\n' "$GRY" "Licence" "$NC" "${GRN}accepted${NC}"
    printf '   %s%-16s%s %s\n' "$GRY" "Bot token"     "$NC" "$(mask "$BOT_TOKEN")${BOT_USER_NAME:+  ($BOT_USER_NAME)}"
    printf '   %s%-16s%s %s\n' "$GRY" "Admin ID(s)"   "$NC" "$ADMIN_ID"
    printf '   %s%-16s%s %s\n' "$GRY" "PM2 name"      "$NC" "$PM2_NAME"
    printf '   %s%-16s%s %s\n' "$GRY" "Host"          "$NC" "$HOST_NAME"
    printf '   %s%-16s%s %s\n' "$GRY" "Kernel"        "$NC" "$kshow"
    printf '   %s%-16s%s %s\n' "$GRY" "Bot name"      "$NC" "$BOT_NAME"
    printf '   %s%-16s%s %s\n' "$GRY" "VPS prefix"    "$NC" "${SLUG}-vps-… / ${SLUG}-kvm-…"
    printf '   %s%-16s%s %s\n' "$GRY" "Command prefix" "$NC" "$PREFIX_IN"
    printf '   %s%-16s%s %s\n' "$GRY" "VPS role ID"   "$NC" "${ROLE_ID:-bot default}"
    printf '   %s%-16s%s %s\n' "$GRY" "Engines"       "$NC" "KVM (LXD VM) · LXC · Shared (proot)"
    if [ -e /dev/kvm ]; then
        printf '   %s%-16s%s %s\n' "$GRY" "/dev/kvm" "$NC" "${GRN}present${NC}"
    else
        printf '   %s%-16s%s %s\n' "$GRY" "/dev/kvm" "$NC" "${YEL}missing - KVM VPS will not start on this host (LXC/Shared still work)${NC}"
    fi
    echo
    yesno "Install ${BOLD}${BOT_NAME}${NC} with these settings?"
}

run_install() {
    : > "$LOG"; chmod 600 "$LOG"
    touch "$PKG_FILE"; chmod 600 "$PKG_FILE"     # never truncated: a re-install keeps the earlier record
    section "INSTALLING" "Log: $LOG"
    STEP_TOTAL=13; STEP_CUR=0
    must "Updating package index"            s_update
    must "Installing base packages + proot"  s_base
    must "Installing snapd"                  s_snapd
    must "Installing LXD (LXC + KVM engine)" s_lxd
    must "Initialising LXD"                  s_lxdinit
    soft "Installing storage helpers"        s_storage
    must "Installing Node.js + PM2"          s_node
    must "Copying bot files"                 s_files
    must "Building Python environment"       s_venv
    must "Applying branding / host / kernel" s_patch
    must "Writing configuration"             s_config
    must "Starting bot in PM2 (${PM2_NAME})" s_pm2_start
    soft "Saving PM2 + enabling boot start"  s_pm2_save
    STEP_TOTAL=14
    soft "Waiting for the bot to come online" s_verify

    # rename the Discord account itself (best effort; Discord limits this to a couple of times per hour)
    if [ "$BOT_USER_NAME" != "$BOT_NAME" ]; then
        local payload
        payload="$(python3 -c 'import json,sys; print(json.dumps({"username": sys.argv[1]}))' "$BOT_NAME")"
        discord_api PATCH /users/@me "$payload"
        if [ "$API_CODE" = "200" ]; then ok "Discord bot username set to ${WHT}${BOT_NAME}${NC}"
        else warn "Could not rename the Discord account (HTTP ${API_CODE:-?}). Embeds still use '${BOT_NAME}'; change the account name in the Developer Portal if you want."; fi
    fi

    if [ -f "$INSTALL_DIR/assets/logo.png" ]; then      # profile picture = local logo (best effort)
        avatar_json="$(python3 -c 'import base64,json,sys; print(json.dumps({"avatar": "data:image/png;base64," + base64.b64encode(open(sys.argv[1],"rb").read()).decode()}))' "$INSTALL_DIR/assets/logo.png")"
        discord_api PATCH /users/@me "$avatar_json"
        if [ "$API_CODE" = "200" ]; then ok "Bot profile picture set to the Wexor Cloud logo"
        else warn "Could not set the bot avatar (HTTP ${API_CODE:-?}); upload assets/logo.png in the Developer Portal if you want."; fi
    else
        info "No logo file bundled (assets/logo.png)  -  set the bot avatar in the Developer Portal if you want one."
    fi
    unset BOT_TOKEN
    rm -rf "$EXTRACT_DIR"
    finish_screen
}

finish_screen() {
    echo; printf '   '; gradient "════════════════════════════════════════════════" 0 1; echo
    printf '   '; gradient "   ${BOT_NAME} IS INSTALLED  ✔" 10 1; echo
    printf '   '; gradient "════════════════════════════════════════════════" 0 1; echo; echo
    printf '   %s%-14s%s %s\n' "$GRY" "Folder"   "$NC" "${INSTALL_DIR}/"
    case "$INSTALL_DIR" in /var/lib/.sys-*) printf '   %s%-14s%s %s\n' "$GRY" "Hidden" "$NC" "root only  (path saved in $CONF_FILE)" ;; esac
    printf '   %s%-14s%s %s\n' "$GRY" "PM2 name" "$NC" "$PM2_NAME"
    printf '   %s%-14s%s %s\n' "$GRY" "Status"   "$NC" "pm2 status"
    printf '   %s%-14s%s %s\n' "$GRY" "Logs"     "$NC" "pm2 logs $PM2_NAME"
    printf '   %s%-14s%s %s\n' "$GRY" "Restart"  "$NC" "pm2 restart $PM2_NAME"
    printf '   %s%-14s%s %s\n' "$GRY" "Config"   "$NC" "${INSTALL_DIR}/.env   (then: pm2 restart $PM2_NAME --update-env)"
    printf '   %s%-14s%s %s\n' "$GRY" "Create VPS" "$NC" "${PREFIX_IN}create <ram_gb> <cpu> <disk_gb> @user [days]   →  Shared / LXC / KVM"
    printf '   %s%-14s%s %s\n' "$GRY" "Uninstall" "$NC" "sudo bash ./install.sh  →  press N"
    echo
    printf '   %sNote:%s Host/Kernel apply to NEW VPS. The kernel shown is a label for tools like neofetch\n' "$YEL" "$NC"
    printf '   %s(uname); a VPS still runs on the real host kernel (LXC) or its own kernel (KVM).%s\n\n' "$GRY" "$NC"
}

install_flow() {
    collect_answers
    if summary_confirm; then
        run_install
        exit 0
    fi
    echo; warn "Cancelled - resetting to the main page..."; nap 1.4
    return 0
}

# ============================== UNINSTALL FLOW ==============================
list_containers() {
    {
        if [ -f "$INSTALL_DIR/vps.db" ]; then
            python3 - "$INSTALL_DIR/vps.db" <<'PYEOF' 2>/dev/null
import sqlite3, sys
try:
    c = sqlite3.connect(sys.argv[1])
    for (n,) in c.execute("select container_name from vps"):
        print(n)
except Exception:
    pass
PYEOF
        fi
        lxc list -f csv -c n 2>/dev/null | grep -E "^${SLUG}-"
    } | sort -u | sed '/^$/d'
}

pool_for() { printf '%s' "${1}-disk" | sed 's/[^A-Za-z0-9-]/-/g' | cut -c1-60; }

u_pm2() {
    fix_pm2_path
    pm2 delete "$PM2_NAME" || true
    pm2 save --force || true
}
u_containers() {
    local c n=0 p
    while read -r c; do
        [ -z "$c" ] && continue
        echo "deleting $c"
        lxc delete -f "$c" && n=$((n + 1))
        lxc storage delete "$(pool_for "$c")" 2>/dev/null || true
    done <<< "$CONTAINERS"
    # leftover dedicated pools of this bot
    lxc storage list -f csv -c n 2>/dev/null | grep -E "^${SLUG}-.*-disk$" | while read -r p; do lxc storage delete "$p" || true; done
    echo "containers removed: $n"
}
kill_shared_procs() {   # proot sessions living in the shared dir (never this installer itself)
    local sig="$1" p
    for p in $(pgrep -f "$SHARED_DIR" 2>/dev/null); do
        [ "$p" = "$$" ] || [ "$p" = "$BASHPID" ] || [ "$p" = "$PPID" ] || kill "$sig" "$p" 2>/dev/null || true
    done
}
u_shared() {
    kill_shared_procs -TERM
    sleep 1
    kill_shared_procs -KILL
    # proot trees can hold read-only dirs
    if [ -d "$SHARED_DIR" ]; then chmod -R u+rwX "$SHARED_DIR" 2>/dev/null; rm -rf "$SHARED_DIR"; fi
    echo done
}
u_files() {
    rm -rf "$IDENT_DIR"
    if [ -n "$INSTALL_DIR" ] && [ "$INSTALL_DIR" != "/" ]; then rm -rf "$INSTALL_DIR"; fi
    rm -f "$CONF_FILE"
    echo done
}

load_manifest() {
    APT_TOOLS=""; APT_PY=""; APT_LXD=""; LXD_SNAP=""; SNAP_LINK=""; NODESOURCE=""; PM2_NPM=""; HAVE_MANIFEST=0
    if [ -f "$PKG_FILE" ]; then
        # shellcheck disable=SC1090
        . "$PKG_FILE"; HAVE_MANIFEST=1
    else   # installed by an older version: no record -> only the LXD snap / PM2 can be removed, never system packages
        LXD_SNAP=1; PM2_NPM=1
    fi
}
uniq_words() { printf '%s\n' "$@" | tr -s ' ' '\n' | sed '/^$/d' | sort -u | tr '\n' ' '; }

# Purge only packages that nothing else on the system depends on (simulated first), so a Proxmox/other
# host never loses its own software. Repeats until the set is stable.
safe_remove() {   # safe_remove pkg...
    local -a cand=() next=(); local p r changed ok
    for p in "$@"; do dpkg -s "$p" >/dev/null 2>&1 && cand+=("$p"); done
    while [ "${#cand[@]}" -gt 0 ]; do
        changed=0; next=()
        for p in "${cand[@]}"; do
            ok=1
            while read -r r; do
                case " ${cand[*]} " in *" $r "*) ;; *) ok=0; echo "keeping $p (still needed by: $r)"; break ;; esac
            done < <(apt-get -s remove "$p" 2>/dev/null | awk '/^Remv/{print $2}')
            if [ "$ok" = 1 ]; then next+=("$p"); else changed=1; fi
        done
        cand=("${next[@]}")
        [ "$changed" = 0 ] && break
    done
    if [ "${#cand[@]}" -gt 0 ]; then
        echo "removing packages: ${cand[*]}"
        apt-get -y purge "${cand[@]}"
    else
        echo "no packages to remove"
    fi
}

u_lxd_stack() {
    export PATH="$PATH:/snap/bin"
    local l s others pk
    if [ "$LXD_SNAP" = 1 ] && snap list lxd >/dev/null 2>&1; then
        snap remove --purge lxd || { sleep 3; snap remove --purge lxd; }
    fi
    for l in /usr/local/bin/lxc /usr/local/bin/lxd; do
        if [ -L "$l" ]; then case "$(readlink "$l")" in /snap/bin/*) rm -f "$l" ;; esac; fi
    done
    pk="$(uniq_words "$APT_LXD" "$APT_TOOLS")"
    if printf ' %s ' "$pk" | grep -q ' snapd '; then
        others="$(snap list 2>/dev/null | awk 'NR>1{print $1}' | grep -vE '^(core[0-9]*|snapd|bare|gnome-.*|gtk-.*|mesa-.*)$')"
        if [ -n "$others" ]; then
            echo "other snaps are installed ($(echo $others)) - keeping snapd"
            pk="$(printf ' %s ' "$pk" | sed 's/ snapd / /')"
        else
            for s in $(snap list 2>/dev/null | awk 'NR>1{print $1}'); do snap remove --purge "$s" >/dev/null 2>&1 || true; done
            for s in $(snap list 2>/dev/null | awk 'NR>1{print $1}'); do snap remove --purge "$s" >/dev/null 2>&1 || true; done
        fi
    fi
    # shellcheck disable=SC2086
    [ -n "${pk// /}" ] && safe_remove $pk
    if [ "$SNAP_LINK" = 1 ] && [ -L /snap ]; then rm -f /snap; fi
    if ! dpkg -s snapd >/dev/null 2>&1; then rm -rf /var/lib/snapd /var/snap /root/snap 2>/dev/null || true; fi
    echo "LXD / LXC stack removed"
}

u_runtime() {
    fix_pm2_path || true
    local keep_node=0 left=0 pk
    if command -v pm2 >/dev/null 2>&1; then
        left="$(pm2 jlist 2>/dev/null | python3 -c 'import json,sys
try: print(len(json.load(sys.stdin)))
except Exception: print(0)' 2>/dev/null || echo 0)"
    fi
    if [ "${left:-0}" -gt 0 ]; then
        echo "$left other PM2 process(es) are running - keeping PM2 and Node.js"
        keep_node=1
    else
        command -v pm2 >/dev/null 2>&1 && { pm2 unstartup systemd >/dev/null 2>&1 || true; pm2 kill || true; }
        systemctl disable --now pm2-root >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/pm2-root.service
        if [ "$PM2_NPM" = 1 ] && command -v npm >/dev/null 2>&1; then npm uninstall -g pm2 || true; fi
        if [ "$PM2_NPM" = 1 ]; then rm -f /usr/local/bin/pm2; rm -rf /root/.pm2; fi
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    pk="$(uniq_words "$APT_PY")"
    if [ "$keep_node" = 1 ]; then pk="$(printf ' %s ' "$pk" | sed 's/ nodejs / /; s/ npm / /')"; fi
    # shellcheck disable=SC2086
    [ -n "${pk// /}" ] && safe_remove $pk
    if [ "$NODESOURCE" = 1 ] && [ "$keep_node" = 0 ]; then
        rm -f /etc/apt/sources.list.d/nodesource.* /etc/apt/keyrings/nodesource.gpg /usr/share/keyrings/nodesource.gpg
        apt-get update -y || true
    fi
    echo "PM2 / Node.js / Python cleanup finished"
}
u_final() { rm -f "$PKG_FILE"; echo done; }

ask12() {   # ask12 VAR  -> 1 (yes) or 2 (no)
    local k
    while true; do
        printf ' %s❯%s Press %s1%s or %s2%s: ' "$CYN" "$NC" "$YEL" "$NC" "$YEL" "$NC"
        readkey k
        case "$k" in 1|2) printf '%s%s%s\n' "$WHT" "$k" "$NC"; printf -v "$1" '%s' "$k"; return ;; *) printf '\r\033[K' ;; esac
    done
}

find_existing() {
    INSTALL_DIR=""; PM2_NAME="$DEF_PM2"; SLUG=""
    if [ -f "$CONF_FILE" ]; then
        # shellcheck disable=SC1090
        . "$CONF_FILE"
    else
        local d
        for d in /root/wexorcloud /opt/wexorcloud /home/wexorcloud /data/home/wexorcloud /var/lib/.sys-*; do
            if [ -f "$d/start.sh" ]; then INSTALL_DIR="$d"; break; fi
        done
        if [ -n "$INSTALL_DIR" ] && [ -f "$INSTALL_DIR/.env" ]; then
            local b; b="$(sed -n "s/^BRAND='\(.*\)'$/\1/p" "$INSTALL_DIR/.env" | head -n1)"
            SLUG="$(slugify "${b:-$APP_TITLE}")"
        fi
    fi
    [ -n "$INSTALL_DIR" ] && [ -d "$INSTALL_DIR" ] && return 0
    return 1
}

uninstall_flow() {
    banner
    section "UNINSTALL" "Removes the bot AND every VPS it created"
    local k
    if ! find_existing; then
        warn "No ${APP_TITLE} installation was found (looked in $CONF_FILE and the standard / hidden folders)."
        echo; printf ' %sPress any key to go back...%s' "$GRY" "$NC"; readkey k; return 0
    fi
    [ -n "${SLUG:-}" ] || SLUG="$(slugify "$APP_TITLE")"
    export PATH="$PATH:/snap/bin"

    CONTAINERS=""; local nct=0
    if command -v lxc >/dev/null 2>&1; then
        CONTAINERS="$(list_containers)"
        [ -n "$CONTAINERS" ] && nct="$(printf '%s\n' "$CONTAINERS" | grep -c .)"
    fi
    local nshared=0
    [ -d "$SHARED_DIR" ] && nshared="$(find "$SHARED_DIR" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)"

    printf '   %sThis will permanently delete:%s\n\n' "$RED" "$NC"
    printf '   %s•%s PM2 process        %s%s%s\n' "$RED" "$NC" "$WHT" "$PM2_NAME" "$NC"
    printf '   %s•%s Bot folder         %s%s/%s  (database, .env, venv)\n' "$RED" "$NC" "$WHT" "$INSTALL_DIR" "$NC"
    printf '   %s•%s KVM + LXC VPS      %s%s%s container(s)/VM(s) and their disks\n' "$RED" "$NC" "$WHT" "$nct" "$NC"
    printf '   %s•%s Shared VPS data    %s%s%s item(s) in %s\n' "$RED" "$NC" "$WHT" "$nshared" "$NC" "$SHARED_DIR"
    if (( nct > 0 )); then
        echo; printf '   %sContainers:%s\n' "$GRY" "$NC"
        printf '%s\n' "$CONTAINERS" | head -n 12 | sed "s/^/     ${GRY}-${NC} /"
        if (( nct > 12 )); then printf '     %s… and %d more%s\n' "$GRY" "$((nct - 12))" "$NC"; fi
    fi
    echo
    load_manifest
    local opt_lxd=2 opt_rt=2 shown

    section "OPTIONAL 1/2  ·  LXD + LXC" "Also uninstall LXD, LXC and everything this installer installed for them?"
    shown="$(uniq_words "$APT_LXD" "$APT_TOOLS")"
    printf '   %s1%s  %sYES%s - remove the LXD snap%s\n' "$YEL" "$NC" "$RED" "$NC" "${shown:+ and the packages the installer added: $shown}"
    printf '   %s2%s  %sNO%s  - keep them\n\n' "$YEL" "$NC" "$GRN" "$NC"
    [ "$HAVE_MANIFEST" = 0 ] && printf '   %sNo install record found (older install): only the LXD snap is removed, system packages stay.%s\n\n' "$GRY" "$NC"
    ask12 opt_lxd

    section "OPTIONAL 2/2  ·  PM2 + PYTHON" "Also uninstall PM2, Node.js and Python?"
    shown="$(uniq_words "$APT_PY")"
    printf '   %s1%s  %sYES%s - remove PM2%s\n' "$YEL" "$NC" "$RED" "$NC" "${shown:+ and the packages the installer added: $shown}"
    printf '   %s2%s  %sNO%s  - keep them\n\n' "$YEL" "$NC" "$GRN" "$NC"
    printf '   %sOnly parts the installer added are removed, and anything other software still needs is kept.%s\n\n' "$GRY" "$NC"
    ask12 opt_rt

    echo; printf '   %sSummary%s\n' "$BOLD" "$NC"
    printf '   %s•%s Bot, its VPSes, Shared data, PM2 process   %sREMOVE%s\n' "$RED" "$NC" "$RED" "$NC"
    if [ "$opt_lxd" = 1 ]; then printf '   %s•%s LXD / LXC + installer packages            %sREMOVE%s\n' "$RED" "$NC" "$RED" "$NC"
    else printf '   %s•%s LXD / LXC + installer packages            %skeep%s\n' "$GRN" "$NC" "$GRN" "$NC"; fi
    if [ "$opt_rt" = 1 ]; then printf '   %s•%s PM2 / Node.js / Python                    %sREMOVE%s\n' "$RED" "$NC" "$RED" "$NC"
    else printf '   %s•%s PM2 / Node.js / Python                    %skeep%s\n' "$GRN" "$NC" "$GRN" "$NC"; fi
    echo
    if ! yesno "Start the uninstall now? ${RED}This cannot be undone${NC}"; then
        echo; warn "Uninstall cancelled - back to the main page..."; nap 1.4; return 0
    fi

    : > "$LOG"; chmod 600 "$LOG"
    echo; STEP_TOTAL=5; STEP_CUR=0
    [ "$opt_lxd" = 1 ] && STEP_TOTAL=$((STEP_TOTAL + 1))
    [ "$opt_rt"  = 1 ] && STEP_TOTAL=$((STEP_TOTAL + 1))
    soft "Stopping and removing PM2 process"  u_pm2
    if command -v lxc >/dev/null 2>&1; then
        soft "Deleting ${nct} KVM/LXC instance(s)" u_containers
    else
        STEP_CUR=$((STEP_CUR + 1))
    fi
    soft "Removing Shared VPS data"           u_shared
    soft "Removing bot files and config"      u_files
    [ "$opt_lxd" = 1 ] && soft "Uninstalling LXD + LXC + installer packages" u_lxd_stack
    [ "$opt_rt"  = 1 ] && soft "Uninstalling PM2 + Node.js + Python"         u_runtime
    soft "Final cleanup"                      u_final

    echo; printf '   '; gradient "════════════════════════════════════════════════" 40 1; echo
    printf '   '; gradient "   ${APP_TITLE} HAS BEEN UNINSTALLED" 40 1; echo
    printf '   '; gradient "════════════════════════════════════════════════" 40 1; echo
    echo; printf '   %sFull log: %s%s\n\n' "$GRY" "$LOG" "$NC"
    exit 0
}

# ================================ MAIN MENU =================================
need_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        err "Please run as root:  sudo bash ./install.sh"; exit 1
    fi
}

preflight() {
    command -v apt-get >/dev/null 2>&1 || { err "This installer needs a Debian/Ubuntu system (apt-get not found)."; exit 1; }
    mkdir -p "$(dirname "$LOG")"
}

have_all_sources() {   # have_all_sources DIR
    local f
    for f in "${SRC_FILES[@]}"; do [ -f "$1/$f" ] || return 1; done
    return 0
}

unzip_to() {   # unzip_to ZIP DEST
    if command -v unzip >/dev/null 2>&1; then
        unzip -o -q "$1" -d "$2"
    else
        python3 - "$1" "$2" <<'PYEOF'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PYEOF
    fi
}

# Files are taken from (1) the folder next to install.sh, else (2) the bundle .zip next to install.sh.
check_sources() {
    local z="" d f
    if have_all_sources "$SCRIPT_DIR"; then SRC_DIR="$SCRIPT_DIR"; return 0; fi

    if   [ -f "$SCRIPT_DIR/$BUNDLE_ZIP_NAME" ]; then z="$SCRIPT_DIR/$BUNDLE_ZIP_NAME"
    else z="$(ls -1t "$SCRIPT_DIR"/*.zip 2>/dev/null | head -n1)"; fi
    if [ -z "$z" ]; then
        err "bot.py and the other files were not found next to install.sh,"
        err "and no ${BUNDLE_ZIP_NAME} is there either. Put the zip in: $SCRIPT_DIR"
        return 1
    fi

    info "Extracting ${WHT}$(basename "$z")${NC} ..."
    rm -rf "$EXTRACT_DIR"; mkdir -p "$EXTRACT_DIR"; chmod 700 "$EXTRACT_DIR"
    if ! unzip_to "$z" "$EXTRACT_DIR"; then err "Could not extract $z"; return 1; fi

    # the files may sit at the top of the zip or inside a sub-folder (e.g. vpsdeployerbot/)
    d="$(dirname "$(find "$EXTRACT_DIR" -type f -name bot.py 2>/dev/null | head -n1)")"
    if [ -n "$d" ] && have_all_sources "$d"; then
        SRC_DIR="$d"; ok "Bundle extracted - using files from the zip"; sleep 1; return 0
    fi
    for f in "${SRC_FILES[@]}"; do
        [ -f "${d:-$EXTRACT_DIR}/$f" ] || err "Missing inside $(basename "$z"): $f"
    done
    return 1
}

# ============================== NODE INSTALL / UNINSTALL ====================
# A NODE is a server that only hosts the VPS (LXD) and is controlled by the bot through node-agent.py.
NODE_DIR="/opt/wexor-node"
NODE_SVC="wexor-node"
NODE_ENV="/etc/wexor-node.env"
NODE_PKGS="/etc/wexornode.pkgs"
NODE_AGENT_SRC=""
NODE_PORT=""; NODE_KEY=""; NODE_ALLOW=""

v_ips() { [[ "$1" =~ ^[0-9a-fA-F:./]+(,[0-9a-fA-F:./]+)*$ ]]; }

find_node_agent() {   # node-agent.py next to install.sh, or inside a bundle .zip next to it
    NODE_AGENT_SRC=""
    if [ -f "$SCRIPT_DIR/node-agent.py" ]; then NODE_AGENT_SRC="$SCRIPT_DIR/node-agent.py"; return 0; fi
    local z f
    for z in "$SCRIPT_DIR"/*.zip; do
        [ -f "$z" ] || continue
        rm -rf "$EXTRACT_DIR"; mkdir -p "$EXTRACT_DIR"; chmod 700 "$EXTRACT_DIR"
        unzip_to "$z" "$EXTRACT_DIR" >/dev/null 2>&1 || continue
        f="$(find "$EXTRACT_DIR" -type f -name node-agent.py 2>/dev/null | head -n1)"
        if [ -n "$f" ]; then NODE_AGENT_SRC="$f"; return 0; fi
    done
    return 1
}

s_nodebase() {
    $APT install --no-install-recommends ca-certificates curl wget python3 procps iproute2 iputils-ping \
        jq tar gzip unzip openssl apparmor squashfs-tools
}

s_nodeagent() {
    install -d -m 700 "$NODE_DIR"
    install -m 700 "$NODE_AGENT_SRC" "$NODE_DIR/node-agent.py"
    install -d -m 755 /var/lib/lxd/isos
    ( umask 077
      printf 'WEXOR_NODE_KEY=%s\nWEXOR_NODE_PORT=%s\nWEXOR_NODE_ALLOW=%s\n' "$NODE_KEY" "$NODE_PORT" "$NODE_ALLOW" > "$NODE_ENV" )
    chmod 600 "$NODE_ENV"
    cat > "/etc/systemd/system/${NODE_SVC}.service" <<UNIT
[Unit]
Description=WEXOR CLOUD node agent
After=network-online.target snap.lxd.daemon.service
Wants=network-online.target

[Service]
Type=simple
User=root
EnvironmentFile=${NODE_ENV}
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin
ExecStart=/usr/bin/python3 ${NODE_DIR}/node-agent.py
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT
    systemctl daemon-reload
    systemctl enable "$NODE_SVC"
    systemctl restart "$NODE_SVC"
}

s_nodefw() {   # open the agent port only when ufw is active (never enables a firewall by itself)
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi '^Status: active'; then
        if [ -n "$NODE_ALLOW" ]; then
            local ip
            for ip in ${NODE_ALLOW//,/ }; do ufw allow proto tcp from "$ip" to any port "$NODE_PORT"; done
        else
            ufw allow "${NODE_PORT}/tcp"
        fi
    else
        echo "ufw is not active - no firewall rule added (open TCP ${NODE_PORT} in your provider panel if needed)."
    fi
}

s_nodeverify() {
    local i
    for i in $(seq 1 20); do
        curl -fsS --max-time 3 "http://127.0.0.1:${NODE_PORT}/api/ping?api_key=${NODE_KEY}" && { echo; break; }
        sleep 1
        [ "$i" = 20 ] && { echo "agent did not answer"; journalctl -u "$NODE_SVC" -n 15 --no-pager; return 1; }
    done
    export PATH="$PATH:/snap/bin"
    curl -fsS --max-time 20 -X POST -H 'Content-Type: application/json' -d '{"command":"lxc version"}' \
        "http://127.0.0.1:${NODE_PORT}/api/execute?api_key=${NODE_KEY}" || return 1
}

node_public_ip() {
    local ip
    ip="$(curl -4 -fsS --max-time 5 https://api.ipify.org 2>/dev/null || true)"
    [[ "$ip" =~ ^[0-9.]+$ ]] || ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
    printf '%s' "${ip:-YOUR_SERVER_IP}"
}

node_finish_screen() {
    local ip; ip="$(node_public_ip)"
    echo; printf '   '; gradient "════════════════════════════════════════════════" 0 1; echo
    printf '   '; gradient "   WEXOR NODE IS INSTALLED  ✔" 10 1; echo
    printf '   '; gradient "════════════════════════════════════════════════" 0 1; echo; echo
    printf '   %s%-12s%s %s\n' "$GRY" "Node URL"  "$NC" "${WHT}http://${ip}:${NODE_PORT}${NC}"
    printf '   %s%-12s%s %s\n' "$GRY" "API key"   "$NC" "${WHT}${NODE_KEY}${NC}"
    printf '   %s%-12s%s %s\n' "$GRY" "Allowed IP" "$NC" "${NODE_ALLOW:-any (API key required)}"
    printf '   %s%-12s%s %s\n' "$GRY" "Service"   "$NC" "systemctl status ${NODE_SVC}"
    printf '   %s%-12s%s %s\n' "$GRY" "Logs"      "$NC" "journalctl -u ${NODE_SVC} -f"
    printf '   %s%-12s%s %s\n' "$GRY" "Config"    "$NC" "${NODE_ENV}   (then: systemctl restart ${NODE_SVC})"
    echo
    printf '   %sAdd it in Discord (main admin):%s\n' "$YEL" "$NC"
    printf '     %s%snode create%s   → name, location, capacity, tags\n' "$WHT" "${PREFIX_IN:-.}" "$NC"
    printf '     URL     → %shttp://%s:%s%s\n' "$WHT" "$ip" "$NODE_PORT" "$NC"
    printf '     API key → %s%s%s\n\n' "$WHT" "$NODE_KEY" "$NC"
    printf '   %sKeep the API key secret: anyone who has it can run commands as root on this server.%s\n\n' "$RED" "$NC"
    local virt; virt="$(systemd-detect-virt -c 2>/dev/null || true)"
    [ -e /dev/kvm ] || printf '   %sNote:%s /dev/kvm is missing - LXC works, KVM virtual machines need nested virtualisation.\n\n' "$YEL" "$NC"
}

node_install_flow() {
    banner
    section "INSTALL NODE" "Turns THIS server into a WEXOR node (LXD + node agent). Run it on the node VPS."
    if ! find_node_agent; then
        err "node-agent.py was not found next to install.sh (${SCRIPT_DIR})."
        err "Upload node-agent.py (or the bundle .zip) into the same folder as install.sh and run again."
        echo; printf ' %sPress any key to go back...%s' "$GRY" "$NC"; local k; readkey k; return 0
    fi
    ok "Found $(basename "$NODE_AGENT_SRC")"
    TARGET_OS="$(detect_os)"; [ "$TARGET_OS" = other ] && TARGET_OS="debian"
    info "Detected OS: ${WHT}${TARGET_OS}${NC}"; echo

    local def_key def_port=8787
    def_key="$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c 32)"
    if [ -f "$NODE_ENV" ]; then   # re-install: keep the earlier key / port as defaults
        def_key="$(sed -n 's/^WEXOR_NODE_KEY=//p' "$NODE_ENV" | head -n1)"; def_key="${def_key:-x}"
        def_port="$(sed -n 's/^WEXOR_NODE_PORT=//p' "$NODE_ENV" | head -n1)"; def_port="${def_port:-8787}"
        warn "An earlier node install was found - its key and port are offered as defaults."
    fi
    ask NODE_PORT  "Agent port"       "$def_port" v_port   "Port must be 1024-65535."
    ask NODE_KEY   "API key (press Enter to use the generated one, or paste the one from the bot)" "$def_key" v_secret "16-80 characters: letters, digits, _ . -"
    ask NODE_ALLOW "Only accept the bot's IP (comma separated, e.g. 1.2.3.4)" "" v_ips "Use IPs/CIDRs separated by commas, e.g. 1.2.3.4,5.6.7.0/24" opt

    echo
    printf '   %sPort%s %s   %sKey%s %s   %sAllowed IP%s %s\n\n' "$GRY" "$NC" "$NODE_PORT" "$GRY" "$NC" "$(mask "$NODE_KEY")" "$GRY" "$NC" "${NODE_ALLOW:-any}"
    yesno "Install the node now?" || { echo; warn "Cancelled."; nap 1.2; return 0; }

    PKG_FILE="$NODE_PKGS"; touch "$PKG_FILE"; chmod 600 "$PKG_FILE"
    : > "$LOG"; chmod 600 "$LOG"
    section "INSTALLING NODE" "Log: $LOG"
    STEP_TOTAL=8; STEP_CUR=0
    must "Updating package index"            s_update
    must "Installing base packages"          s_nodebase
    must "Installing snapd"                  s_snapd
    must "Installing LXD (LXC + KVM engine)" s_lxd
    must "Initialising LXD"                  s_lxdinit
    soft "Installing storage helpers"        s_storage
    must "Installing node agent service"     s_nodeagent
    soft "Opening the agent port (ufw)"      s_nodefw
    STEP_TOTAL=9
    soft "Checking the agent + LXD"          s_nodeverify
    rm -rf "$EXTRACT_DIR"
    node_finish_screen
    exit 0
}

node_uninstall_flow() {
    banner
    section "UNINSTALL NODE" "Removes the node agent from this server"
    local k
    if [ ! -f "/etc/systemd/system/${NODE_SVC}.service" ] && [ ! -d "$NODE_DIR" ]; then
        warn "No WEXOR node agent is installed on this server."
        echo; printf ' %sPress any key to go back...%s' "$GRY" "$NC"; readkey k; return 0
    fi
    printf '   %sThis removes:%s the %s service, %s and %s.\n' "$RED" "$NC" "$NODE_SVC" "$NODE_DIR" "$NODE_ENV"
    printf '   %sLXD and the VPS/containers on this server are NOT touched.%s  (the bot loses control of this node)\n\n' "$GRN" "$NC"
    yesno "Remove the node agent?" || { echo; warn "Cancelled."; nap 1.2; return 0; }
    systemctl disable --now "$NODE_SVC" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/${NODE_SVC}.service" "$NODE_ENV"
    rm -rf "$NODE_DIR"
    systemctl daemon-reload >/dev/null 2>&1 || true
    echo; ok "Node agent removed."
    info "Delete this node in Discord too:  ${PREFIX_IN:-.}node delete <id>"
    echo; printf ' %sPress any key to go back...%s' "$GRY" "$NC"; readkey k
    return 0
}

main_menu() {
    local k
    while true; do
        banner
        printf ' %s┃%s %s1%s  Do you want to %sINSTALL%s the bot?        %s[ press Y ]%s\n' "$MAG" "$NC" "$YEL" "$NC" "$GRN$BOLD" "$NC" "$GRN" "$NC"
        printf ' %s┃%s %s2%s  Do you want to %sUNINSTALL%s everything?   %s[ press N ]%s\n' "$MAG" "$NC" "$YEL" "$NC" "$RED$BOLD" "$NC" "$RED" "$NC"
        printf ' %s┃%s    %sN removes the bot, every KVM/LXC/Shared VPS and all data.%s\n' "$MAG" "$NC" "$GRY" "$NC"
        printf ' %s┃%s %s3%s  Do you want to %sINSTALL A NODE%s on this server? %s[ press 3 ]%s\n' "$MAG" "$NC" "$YEL" "$NC" "$CYN$BOLD" "$NC" "$CYN" "$NC"
        printf ' %s┃%s %s4%s  Do you want to %sUNINSTALL THE NODE%s agent?       %s[ press 4 ]%s\n' "$MAG" "$NC" "$YEL" "$NC" "$YEL$BOLD" "$NC" "$YEL" "$NC"
        printf ' %s┃%s    %sA node is a server that only hosts VPS for the bot (needs node-agent.py).%s\n\n' "$MAG" "$NC" "$GRY" "$NC"
        printf ' %s❯%s Click %sY%s install · %sN%s uninstall · %s3%s node · %s4%s remove node · %sQ%s quit: ' "$CYN" "$NC" "$GRN" "$NC" "$RED" "$NC" "$CYN" "$NC" "$YEL" "$NC" "$GRY" "$NC"
        readkey k
        echo
        case "$k" in
            y|Y|1) if check_sources; then install_flow; else sleep 5; fi ;;
            n|N|2) uninstall_flow ;;
            3)     node_install_flow ;;
            4)     node_uninstall_flow ;;
            q|Q)   echo; info "Bye."; exit 0 ;;
            *)     ;;
        esac
    done
}

main() {
    need_root
    preflight
    case "${1:-}" in
        node)           node_install_flow; exit 0 ;;     # sudo bash install.sh node
        node-uninstall) node_uninstall_flow; exit 0 ;;
    esac
    main_menu
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
