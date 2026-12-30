#!/usr/bin/env bash
# Removes the Magisk module + firewall rule and restores the original
# Matrix entitlement config from the latest host backup (or a chosen one).
set -euo pipefail

PKG=com.bytedance.pico.matrix
F_ENT=matrix_entitlement_config_storage.sp.xml
F_LOCAL=__local_settings_data.sp.xml
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/pico-entitlement-bypass"

log() { printf '\033[1;35m[pico-bypass]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[pico-bypass] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v adb >/dev/null || die "adb not found."

if [[ -n "${ANDROID_SERIAL:-}" ]]; then SERIAL="$ANDROID_SERIAL"; else
    mapfile -t DEVS < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
    (( ${#DEVS[@]} == 1 )) || die "need exactly one device (or set ANDROID_SERIAL)."
    SERIAL="${DEVS[0]}"
fi
ADB=(adb -s "$SERIAL")
"${ADB[@]}" wait-for-device
"${ADB[@]}" shell su -c id 2>/dev/null | grep -q 'uid=0' || die "root required."

PKG_UID="$("${ADB[@]}" shell su -c "stat -c %u /data/data/$PKG" | tr -d '\r')"

log "removing Magisk module..."
"${ADB[@]}" shell su -c "rm -rf /data/adb/modules/pico_entitlement_bypass" || true

log "removing Matrix network block..."
"${ADB[@]}" shell su -c "
    for BIN in iptables ip6tables; do
        while \$BIN -C OUTPUT -m owner --uid-owner $PKG_UID -j DROP 2>/dev/null; do
            \$BIN -D OUTPUT -m owner --uid-owner $PKG_UID -j DROP 2>/dev/null || break
        done
    done" || true

# --- restore config ----------------------------------------------------------
BK="${1:-}"
if [[ -z "$BK" ]]; then
    BK="$(find "$STATE_DIR/backups" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' 2>/dev/null \
        | sort -rn | head -1 | cut -d' ' -f2- || true)"
fi

if [[ -n "$BK" && -s "$BK/$F_ENT" && -s "$BK/$F_LOCAL" ]]; then
    log "restoring config from $BK"
    STAGE="$(mktemp -d)"
    cp "$BK/$F_ENT" "$BK/$F_LOCAL" "$STAGE/"
    "${ADB[@]}" push "$STAGE" /data/local/tmp/pico-restore >/dev/null
    "${ADB[@]}" shell su -c "
        SP=/data/data/$PKG/shared_prefs;
        for F in $F_ENT $F_LOCAL; do
            UG=\$(stat -c %u:%g \$SP/\$F); CTX=\$(stat -c %C \$SP/\$F);
            cp /data/local/tmp/pico-restore/\$F \$SP/.\$F.tmp;
            chown \$UG \$SP/.\$F.tmp; chmod 660 \$SP/.\$F.tmp;
            chcon \$CTX \$SP/.\$F.tmp 2>/dev/null || true;
            mv \$SP/.\$F.tmp \$SP/\$F;
        done;
        rm -rf /data/local/tmp/pico-restore;
        kill -9 \$(pidof $PKG) 2>/dev/null || true"
    rm -rf "$STAGE"
    log "original config restored and Matrix restarted."
else
    log "no host backup found; removing the block lets Matrix re-sync the"
    log "stock config from the network. Restarting Matrix..."
    "${ADB[@]}" shell su -c "kill -9 \$(pidof $PKG)" || true
fi

cat <<EOF

Uninstalled. The "User doesn't login" wall returns for logged-out VR apps.
The optional Unknown-tab category module (com.picoxr.appmanagerfix) is a
separate Vector module and was left untouched.
EOF
