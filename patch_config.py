#!/usr/bin/env python3
"""Patch Pico Matrix entitlement config XML (SharedPreferences JSON-in-XML).

The entitlement configuration is stored as an escaped JSON string inside
SharedPreferences XML. This flips the launch-check switches from true to
false in every embedded JSON block and optionally adds package names to the
whitelist.

Usage:
    patch_config.py INPUT.xml OUTPUT.xml [pkg1,pkg2,...]

Exits non-zero if no known switch is found (unsupported firmware layout),
so callers never silently install an unpatched file.
"""
import html
import json
import re
import sys

KEYS = [
    "entitlement_check_set_launch_intercept_enable",
    "entitlement_check_before_launch_enable",
    "entitlement_check_after_launch_enable",
    "entitlement_check_last_step_enable",
    "entitlement_check_when_dev_call_enable",
    "entitlement_check_init_enable",
]


def patch(raw: str, whitelist: list[str]) -> tuple[str, int, int]:
    replacements = 0
    for key in KEYS:
        old = f"&quot;{key}&quot;:true"
        new = f"&quot;{key}&quot;:false"
        replacements += raw.count(old)
        raw = raw.replace(old, new)

    wl_hits = 0
    if whitelist:
        old_wl = "&quot;white_list_of_pkg&quot;:[]"
        items = ",".join(f"&quot;{p}&quot;" for p in whitelist)
        new_wl = f"&quot;white_list_of_pkg&quot;:[{items}]"
        wl_hits = raw.count(old_wl)
        raw = raw.replace(old_wl, new_wl)

    # Validate every embedded <string> that carries entitlement JSON.
    for match in re.finditer(r"<string[^>]*>(.*?)</string>", raw, re.S):
        body = match.group(1)
        if "entitlement_check_" in body:
            json.loads(html.unescape(body))

    return raw, replacements, wl_hits


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    whitelist = [p.strip() for p in sys.argv[3].split(",") if p.strip()] if len(sys.argv) > 3 else []

    raw = open(src, encoding="utf-8").read()
    patched, hits, wl_hits = patch(raw, whitelist)

    if hits == 0:
        print("ERROR: no entitlement switch keys found in "
              f"{src}; this firmware may store the config differently.", file=sys.stderr)
        return 1

    with open(dst, "w", encoding="utf-8") as fh:
        fh.write(patched)

    print(f"patched {src} -> {dst}: {hits} switch occurrence(s) disabled"
          + (f", {wl_hits} whitelist block(s) updated" if whitelist else ""))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
