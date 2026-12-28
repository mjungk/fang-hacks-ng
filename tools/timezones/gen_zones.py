#!/usr/bin/env python3
"""Generate the timezone dropdown data (bootstrap/www/zones.inc) for the
Fang-Hacks web UI.

Each line is:  display name | POSIX TZ string | fallback IANA name

The camera's C library (uClibc 0.9.32) reads a *POSIX* TZ rule from /etc/TZ
(it has no /usr/share/zoneinfo database), so for every IANA zone we build a
classic-parseable POSIX string from the TZif footer (e.g. Europe/Berlin ->
CET-1CEST,M3.5.0,M10.5.0/3).

Some zones carry quoted / <+03> style abbreviations (mostly fixed-offset
zones that no longer observe DST, like Asia/Yerevan). uClibc 0.9.32 does not
understand them, so those are rewritten to a plain letter token; the offset
math is unaffected.

Sorted by zone name (the web UI groups them by region), UTC last. Usage:

    python3 gen_zones.py > ../../bootstrap/www/zones.inc
"""
import os
import re
import sys

ZONE_TAB = "/usr/share/zoneinfo/zone.tab"
DIR = "/usr/share/zoneinfo/"


def read_footer(path):
    """Return the POSIX TZ rule stored in a compiled TZif file (the bytes
    after the last NUL-terminated data block), or None."""
    try:
        data = open(path, "rb").read()
    except OSError:
        return None
    data = data.rstrip(b"\n")
    idx = data.rfind(b"\n")
    if idx < 0:
        return None
    return data[idx + 1:].decode("utf-8", "replace").strip()


def normalize(posix):
    """Turn a modern tzdata POSIX rule that may use <+04> / <-03> / quoted
    abbreviations into something the old uClibc parser accepts.  Numbers and
    transition rules are left untouched."""
    if not posix:
        return None

    def fix(m):
        token = m.group(1) or m.group(2) or m.group(3)
        if not token:
            return m.group(0)
        sign = "+" if m.group(1) or m.group(2) else "-"
        # Drop <+nn[:nn]> completely and use a plain token
        return "UTO" if sign == "+" else "PLM"

    # <+04> / <-03> / <-0330> style
    p = re.sub(r"<([+-]\d{2}(?::?\d{2})?)>", lambda m: fix(m), posix)
    # double-quoted abbreviation "SOMENAME"
    p = re.sub(r'"([A-Za-z0-9+]+)"', r"\1", p)
    if "<" in p or '"' in p:
        return None
    return p


def main():
    zones = []
    for line in open(ZONE_TAB):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        zone_id = parts[2]
        path = DIR + zone_id
        if not os.path.exists(path):
            continue
        posix = normalize(read_footer(path))
        zones.append((zone_id, posix))

    zones.sort()
    zones.append(("UTC", "UTC0"))

    out = []
    for zone_id, posix in zones:
        if not posix:
            # No rule on record: keep the IANA id only; the web UI falls
            # back to a fixed offset placeholder.
            posix = ""
        out.append("%s|%s" % (zone_id, posix))
    sys.stdout.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
