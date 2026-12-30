# pico-entitlement-bypass

No-account root bypass for the Pico 4 / Neo3 **"User doesn't login"** wall that
force-closes sideloaded VR apps (Wolvic, ALVR, OpenXR games, …) from the stock
library.

After rooting a Pico 4 and staying logged out of a Pico account, tapping a
sideloaded **VR/3D app** in the normal library shows a Matrix login dialog and
the app is killed about 60 ms after it starts. 2D apps keep working, and
launching the same activity from `adb shell am start` also works. This repo
disables the system entitlement check that causes it — no Pico account needed.

> **Status:** tested on a Pico 4 (`A8110` / `Phoenix_ovs`), Pico OS **5.13.3**,
> Android 10, Magisk + Zygisk/Vector. The underlying bug has been reported on
> firmware 5.7.0+ (see [ALVR#3291](https://github.com/alvr-org/ALVR/issues/3291)
> and [ALVR#1777](https://github.com/alvr-org/ALVR/issues/1777)). Firmware
> updates may rename the config keys — the installer fails loudly instead of
> silently installing an unpatched file.

---

## Quick start

On a Linux/macOS host with `adb` and `python3`:

```bash
git clone https://github.com/fitzypopper/pico-entitlement-bypass.git
cd pico-entitlement-bypass
./install.sh
```

With multiple devices connected:

```bash
ANDROID_SERIAL=PA8… ./install.sh
```

Optional: also add packages to Matrix's entitlement whitelist while patching:

```bash
WHITELIST="com.igalia.wolvic,alvr.client.stable" ./install.sh
```

Then put on the headset and launch the app from the normal library.

Check state any time:

```bash
./status.sh
```

Undo everything:

```bash
./uninstall.sh            # restores the latest backup
./uninstall.sh /path/to/backup-dir
```

---

## Requirements

- Pico 4, Pico 4 Pro/Enterprise, or Neo3 on a firmware with this check
- **Root via Magisk** (`su` works over adb). Rooting itself is out of scope;
  the community tool is
  [chaixshot/more-picohaxx-tool](https://github.com/chaixshot/more-picohaxx-tool)
  (Windows; bootloader unlock wipes the headset).
- Host: `adb`, `python3`, bash. Works on Linux and macOS; on Windows use WSL
  with `adb` (or run the steps manually — see below).

---

## What actually causes the wall

Verified with `logcat`, decompiled `AppManager.apk` and Matrix's own config:

1. The stock launcher `com.pvr.appmanager` (2.9.5) is **not** the gate. Its
   `StartControl` has the overseas branch hardcoded and launches a plain
   `ACTION_MAIN` intent. The log line `start , isCN = true` is a misleading
   hardcoded string in the direct-launch branch.
2. **`com.bytedance.pico.matrix`** (Pico account/entitlement app, persistent
   system app, protected from `pm disable`) performs the kill:
   `ActivityManager: Force stopping <pkg> ... from pid <matrix>` followed by
   `com.bytedance.pico.matrix/.entitlement.ui.OldEntitlementDialogWithGoLogin`.
3. Matrix reads its entitlement policy from SharedPreferences:
   - `/data/data/com.bytedance.pico.matrix/shared_prefs/matrix_entitlement_config_storage.sp.xml`
     (derived config)
   - `/data/data/com.bytedance.pico.matrix/shared_prefs/__local_settings_data.sp.xml`
     (settings-SDK source cache, multiple blocks)
4. The policy JSON contains six launch-check switches, all `true` by default:
   `entitlement_check_set_launch_intercept_enable`,
   `..._before_launch_enable`, `..._after_launch_enable`,
   `..._last_step_enable`, `..._when_dev_call_enable`,
   `..._init_enable`.
   `skip_login_check_by_2d` is `true` — which is exactly why 2D apps survive.
5. Matrix re-fetches this policy from the network and rewrites the XML within
   seconds, so flipping the file alone does not stick.

`pm disable-user com.pvr.verify` does **not** help — Matrix kills the app
itself.

---

## What the installer changes

1. **Backs up** both original XMLs to
   `~/.local/state/pico-entitlement-bypass/backups/<timestamp>/` and to
   `/data/local/tmp/pico-ent-backup/` on the headset.
2. **Patches** every embedded JSON block in both XMLs: the six switches become
   `false` (and optionally fills `white_list_of_pkg`). The embedded JSON is
   parsed and validated before anything is pushed.
3. **Installs the patched files** with the original owner, mode (`660`) and
   SELinux context, then restarts Matrix (it is persistent: `am force-stop` is
   ignored, so the script uses `kill -9` and lets it respawn).
4. **Blocks Matrix network** with an `iptables`/`ip6tables` owner rule for its
   UID, so cloud sync cannot revert the policy. This only affects Matrix's
   account/store/social traffic — not games or streaming apps.
5. **Installs a Magisk module** `pico_entitlement_bypass` whose `service.sh`
   re-applies the firewall rule and the patched config after every boot.

The optional "Unknown sources" **tab/category** in the library is a separate
cosmetic issue. This fix does not depend on it; if you also want sideloaded
apps moved into the regular list, use
[PICO_AppManagerFix](https://github.com/hhhbwc/pico-unknown-source-remover)
with LSPosed/Vector (scope: `com.pvr.appmanager`).

---

## Verification

While tapping an app in the library:

```bash
adb logcat -v time | grep -E 'StartControl|Force stopping|OldEntitlement'
```

- Before: app process starts → Matrix force-stops it within ~70 ms → login
  dialog.
- After: `StartControl Start ... isGame=true`, the app keeps running, no
  `Force stopping`, no dialog.

`./status.sh` shows the module, firewall rule and current switch values.

---

## Uninstall

`./uninstall.sh` removes the Magisk module and firewall rules and restores the
newest backed-up XMLs (correct owner/context), then restarts Matrix. Without a
backup it simply unblocks Matrix network, after which Matrix re-syncs the
stock policy.

---

## Troubleshooting

- **Installer says "no entitlement switch keys found":** the firmware changed
  the config format. Open an issue with your `ro.build.display.id` and the
  relevant Matrix SharedPreferences file names (redact account data).
- **Patch reverts after a few seconds:** the Matrix UID firewall rule is
  missing. Check `./status.sh`; on some builds `iptables` owner match needs
  the rule in the `OUTPUT` chain (the script does this). A reboot re-runs the
  Magisk `service.sh`.
- **Patch works until reboot, then the wall returns:** verify the Magisk module
  is enabled in the Magisk app and that `service.sh` is executable; check
  Magisk logs for `pico_entitlement_bypass`.
- **A specific app still gets killed:** add it with
  `WHITELIST="pkg1,pkg2" ./install.sh`, or check whether the app bundles the
  Pico entitlement SDK itself (the OS-level fix covers the Matrix path).
- **Pico account/store features wanted:** this blocks Matrix network. Run
  `./uninstall.sh` and sign in with a Pico account instead — that is the
  official path and also clears the wall.

---

## Manual / no-bash overview

The script only automates root file edits. The manual recipe is:

1. `adb shell su -c 'cp /data/data/com.bytedance.pico.matrix/shared_prefs/__local_settings_data.sp.xml /sdcard/'`
   (and the `matrix_entitlement_config_storage.sp.xml`).
2. Replace every `"entitlement_check_*_enable":true` with `false` in the
   escaped JSON.
3. Copy the files back preserving owner `10111:10111`, mode `660` and the
   original SELinux context (`chcon`).
4. `su -c 'iptables -I OUTPUT -m owner --uid-owner 10111 -j DROP'`.
5. `su -c 'kill -9 $(pidof com.bytedance.pico.matrix)'`.

The UID is `10111` on the tested device but always derive it with
`stat -c %u /data/data/com.bytedance.pico.matrix`.

---

## Credits / references

- [ALVR#3291 — "User doesn't login" on Pico 4 Ultra](https://github.com/alvr-org/ALVR/issues/3291)
- [ALVR#1777 — Disable user entitlement check for offline PICO](https://github.com/alvr-org/ALVR/issues/1777)
- [chaixshot/more-picohaxx-tool](https://github.com/chaixshot/more-picohaxx-tool) — bootloader unlock/root tooling
- [hhh bwc/pico-unknown-source-remover](https://github.com/hhhbwc/pico-unknown-source-remover) — library category module
- Pico developer docs on entitlement checks (store-published apps only)

## Disclaimer

This modifies a system app's data and firewall rules on hardware you own.
Rooting and system modification carry brick/warranty risk; keep the backups
the installer creates. This project is not affiliated with or endorsed by
Pico/ByteDance. Use at your own risk.
