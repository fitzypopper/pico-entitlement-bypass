#!/usr/bin/env bash
# Host-side installer for the Pico Matrix entitlement-launch bypass.
# Requirements: adb, python3, a rooted Pico 4/Neo3 with Magisk (su).
set -euo pipefail

PKG=com.bytedance.pico.matrix
F_ENT=matrix_entitlement_config_storage.sp.xml
F_LOCAL=__local_settings_data.sp.xml
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/pico-entitlement-bypass"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$STATE_DIR/backups/$TS"
STAGE_HOST="$(mktemp -d)"
trap 'rm -rf "$STAGE_HOST"' EXIT

log() { printf '\033[1;35m[pico-bypass]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[pico-bypass] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v adb >/dev/null || die "adb not found (install Android platform-tools)."
command -v python3 >/dev/null || die "python3 not found."

# --- select device ---------------------------------------------------------
if [[ -n "${ANDROID_SERIAL:-}" ]]; then
    SERIAL="$ANDROID_SERIAL"
else
    mapfile -t DEVS < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
    if (( ${#DEVS[@]} == 0 )); then
        die "no authorized device in 'adb devices'."
    elif (( ${#DEVS[@]} > 1 )); then
        die "multiple devices connected (${DEVS[*]}). Set ANDROID_SERIAL=<serial>."
    fi
    SERIAL="${DEVS[0]}"
fi
ADB=(adb -s "$SERIAL")
log "device: $SERIAL"
"${ADB[@]}" wait-for-device

"${ADB[@]}" shell su -c id 2>/dev/null | grep -q 'uid=0' \
    || die "Magisk root (su) not available on the headset."

# --- basic compatibility info ----------------------------------------------
MODEL="$("${ADB[@]}" shell getprop ro.product.model | tr -d '\r')"
FW="$("${ADB[@]}" shell getprop ro.build.display.id | tr -d '\r')"
log "model=$MODEL firmware=$FW"

PKG_UID="$("${ADB[@]}" shell su -c "stat -c %u /data/data/$PKG" | tr -d '\r')"
[[ "$PKG_UID" =~ ^[0-9]+$ ]] || die "could not resolve $PKG uid (is Matrix present?)"
log "$PKG uid=$PKG_UID"

# --- backup originals (device + host) --------------------------------------
mkdir -p "$BK"
log "backing up original config to $BK"
"${ADB[@]}" shell su -c "mkdir -p /data/local/tmp/pico-ent-backup && \
    cp /data/data/$PKG/shared_prefs/$F_ENT \
       /data/data/$PKG/shared_prefs/$F_LOCAL \
       /data/local/tmp/pico-ent-backup/ 2>/dev/null; \
    chmod 644 /data/local/tmp/pico-ent-backup/*" || true
"${ADB[@]}" pull "/data/local/tmp/pico-ent-backup/$F_ENT"   "$BK/" >/dev/null 2>&1 || true
"${ADB[@]}" pull "/data/local/tmp/pico-ent-backup/$F_LOCAL" "$BK/" >/dev/null 2>&1 || true
[[ -s "$BK/$F_ENT" && -s "$BK/$F_LOCAL" ]] \
    || die "failed to back up the original config (root/cat issue?). Nothing changed."

# --- patch on host ----------------------------------------------------------
WHITELIST="${WHITELIST:-}"
python3 "$REPO_DIR/patch_config.py" "$BK/$F_ENT"   "$STAGE_HOST/$F_ENT"   "$WHITELIST"
python3 "$REPO_DIR/patch_config.py" "$BK/$F_LOCAL" "$STAGE_HOST/$F_LOCAL" "$WHITELIST"
cp "$REPO_DIR/device_install.sh" "$STAGE_HOST/device_install.sh"

# --- push + run as root ------------------------------------------------------
log "staging patched files..."
"${ADB[@]}" shell rm -rf /data/local/tmp/pico-ent-stage /data/local/tmp/pico-ent-module
"${ADB[@]}" push "$STAGE_HOST" /data/local/tmp/pico-ent-stage >/dev/null
"${ADB[@]}" push "$REPO_DIR/module" /data/local/tmp/pico-ent-module >/dev/null

log "applying patch on device..."
"${ADB[@]}" shell su -c "sh /data/local/tmp/pico-ent-stage/device_install.sh \
    '$PKG' '$PKG_UID' '$F_ENT' '$F_LOCAL'"

# --- verify ------------------------------------------------------------------
sleep 5
log "verifying..."
if "${ADB[@]}" shell su -c "grep -q 'entitlement_check_before_launch_enable&quot;:false' \
        /data/data/$PKG/shared_prefs/$F_ENT"; then
    log "entitlement switches are OFF in the active config."
else
    die "config did not stick. Matrix may have re-synced; check the README troubleshooting."
fi

if "${ADB[@]}" shell su -c "iptables -C OUTPUT -m owner --uid-owner $PKG_UID -j DROP" 2>/dev/null; then
    log "Matrix network block is active (uid $PKG_UID)."
else
    log "WARNING: iptables rule missing; cloud sync may revert the patch after reboot."
fi

"${ADB[@]}" shell rm -rf /data/local/tmp/pico-ent-stage /data/local/tmp/pico-ent-module

cat <<EOF

$(printf '\033[1;32m')SUCCESS$(printf '\033[0m') — now put on the headset and launch a sideloaded VR app
from the normal library. It should open without the "User doesn't login" dialog.

  • Original config backup : $BK
  • On-device backup       : /data/local/tmp/pico-ent-backup
  • Persistence module     : /data/adb/modules/pico_entitlement_bypass
  • Matrix network         : blocked for uid $PKG_UID (re-added at boot by the module)

To undo everything:  ./uninstall.sh
EOF
