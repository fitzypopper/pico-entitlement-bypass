#!/usr/bin/env bash
# Show the current state of the bypass on the connected headset.
set -euo pipefail
PKG=com.bytedance.pico.matrix
F_ENT=matrix_entitlement_config_storage.sp.xml

if [[ -n "${ANDROID_SERIAL:-}" ]]; then SERIAL="$ANDROID_SERIAL"; else
    SERIAL="$(adb devices | awk 'NR>1 && $2=="device" {print $1; exit}')"
fi
[[ -n "$SERIAL" ]] || { echo "no device"; exit 1; }
A=(adb -s "$SERIAL")

UID_PKG="$("${A[@]}" shell su -c "stat -c %u /data/data/$PKG" 2>/dev/null | tr -d '\r')"
echo "Matrix uid      : ${UID_PKG:-?}"
echo "Matrix pid      : $("${A[@]}" shell pidof "$PKG" | tr -d '\r')"

if "${A[@]}" shell su -c "[ -d /data/adb/modules/pico_entitlement_bypass ]"; then
    echo "Magisk module   : installed"
else
    echo "Magisk module   : NOT installed"
fi

if "${A[@]}" shell su -c "iptables -C OUTPUT -m owner --uid-owner $UID_PKG -j DROP" 2>/dev/null; then
    echo "Network block   : ACTIVE"
else
    echo "Network block   : absent"
fi

echo "Entitlement cfg :"
"${A[@]}" shell su -c "grep -o 'entitlement_check_[a-z_]*enable&quot;:[a-z]*' \
    /data/data/$PKG/shared_prefs/$F_ENT 2>/dev/null | sed 's/&quot;/\"/g' | sort -u" || true
