#!/system/bin/sh
# Boot-time persistence for the Pico entitlement bypass.
# Installed by the host install.sh; patched XMLs live in module/files/.
PKG=com.bytedance.pico.matrix
SP=/data/data/$PKG/shared_prefs
SRC=${0%/*}/files

while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 3

# Re-add the Matrix network block (cloud config sync otherwise reverts the
# patched switches within seconds).
MUID=$(stat -c %u /data/data/$PKG 2>/dev/null)
if [ -n "$MUID" ]; then
    for BIN in iptables ip6tables; do
        $BIN -C OUTPUT -m owner --uid-owner "$MUID" -j DROP 2>/dev/null || \
            $BIN -I OUTPUT -m owner --uid-owner "$MUID" -j DROP 2>/dev/null
    done
fi

# Re-install the patched config with the original owner/SELinux context,
# then restart Matrix (persistent app: force-stop is ignored).
if [ -f "$SRC/matrix_entitlement_config_storage.sp.xml" ] && [ -d "$SP" ]; then
    CTX=$(stat -c %C "$SP/__local_settings_data.sp.xml" 2>/dev/null)
    UG=$(stat -c %u:%g "$SP/__local_settings_data.sp.xml" 2>/dev/null)
    for NAME in __local_settings_data.sp.xml matrix_entitlement_config_storage.sp.xml; do
        [ -f "$SRC/$NAME" ] || continue
        cp "$SRC/$NAME" "$SP/.$NAME.tmp"
        [ -n "$UG" ] && chown "$UG" "$SP/.$NAME.tmp"
        chmod 660 "$SP/.$NAME.tmp"
        [ -n "$CTX" ] && chcon "$CTX" "$SP/.$NAME.tmp" 2>/dev/null
        mv "$SP/.$NAME.tmp" "$SP/$NAME"
    done
    kill -9 "$(pidof "$PKG")" 2>/dev/null
fi
