#!/system/bin/sh
# Runs ON the headset as root. Installs patched config, firewall rule and
# the Magisk persistence module. Invoked by the host install.sh.
#
# Args: PKG UID F_ENT F_LOCAL
set -e

PKG=$1
PUID=$2
F_ENT=$3
F_LOCAL=$4

SP=/data/data/$PKG/shared_prefs
STAGE=/data/local/tmp/pico-ent-stage
MOD=/data/adb/modules/pico_entitlement_bypass

install_xml() {
    SRC=$1
    NAME=$2
    DST=$SP/$NAME
    UG=$(stat -c %u:%g "$DST")
    CTX=$(stat -c %C "$DST")
    cp "$SRC" "$DST.tmp"
    chown "$UG" "$DST.tmp"
    chmod 660 "$DST.tmp"
    chcon "$CTX" "$DST.tmp" 2>/dev/null || true
    mv "$DST.tmp" "$DST"
}

echo "[device] installing patched config..."
install_xml "$STAGE/$F_ENT" "$F_ENT"
install_xml "$STAGE/$F_LOCAL" "$F_LOCAL"

echo "[device] adding Matrix network block (uid $PUID)..."
for BIN in iptables ip6tables; do
    while $BIN -C OUTPUT -m owner --uid-owner "$PUID" -j DROP 2>/dev/null; do
        $BIN -D OUTPUT -m owner --uid-owner "$PUID" -j DROP 2>/dev/null || break
    done
    $BIN -I OUTPUT -m owner --uid-owner "$PUID" -j DROP 2>/dev/null || \
        echo "[device] warning: $BIN rule not added"
done

echo "[device] installing Magisk module..."
mkdir -p "$MOD/files"
cp /data/local/tmp/pico-ent-module/module.prop "$MOD/module.prop"
cp /data/local/tmp/pico-ent-module/service.sh "$MOD/service.sh"
chmod 755 "$MOD/service.sh"
cp "$STAGE/$F_ENT" "$MOD/files/$F_ENT"
cp "$STAGE/$F_LOCAL" "$MOD/files/$F_LOCAL"
chmod 644 "$MOD/files/"*.xml 2>/dev/null || true

# Matrix is a persistent app: `am force-stop` is ignored, kill it and let it
# respawn so it reloads the patched files.
echo "[device] restarting Matrix..."
kill -9 "$(pidof "$PKG")" 2>/dev/null || true

echo DEVICE_INSTALL_OK
