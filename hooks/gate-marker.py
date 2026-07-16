#!/usr/bin/env python3
"""gate-marker.py — record that a ship-loop gate layer actually ran.

Codex has NO `Skill` tool, so unlike Claude Code there is no execution signature in
the transcript to prove "simplify ran". A skill therefore records itself by calling:

    python3 ~/.codex/hooks/gate-marker.py simplify
    python3 ~/.codex/hooks/gate-marker.py structure

The Stop hook (ship-loop-gate.py) compares each marker's timestamp against the most
recent code edit in the current slice. A marker older than the last edit is stale —
you changed code after the layer ran, so the layer must run again.

This is honour-based: a model could write a marker without doing the work. That is the
same failure mode as Claude Code's version (which detects invocation, not quality).
The marker is the only enforcement this loop has — do not write one you did not earn.

Usage: gate-marker.py <simplify|structure> [--repo <path>]
"""
import json
import os
import subprocess
import sys
import time

LAYERS = ("simplify", "structure")
STATE_DIR = os.path.join(os.environ.get("CODEX_HOME", os.path.expanduser("~/.codex")),
                         ".ship-loop-gate")
STATE = os.path.join(STATE_DIR, "markers.json")


def repo_root(start):
    try:
        out = subprocess.run(["git", "-C", start, "rev-parse", "--show-toplevel"],
                             capture_output=True, text=True, timeout=10)
        if out.returncode == 0 and out.stdout.strip():
            return out.stdout.strip()
    except Exception:
        pass
    return os.path.abspath(start)


def main():
    args = [a for a in sys.argv[1:]]
    if not args or args[0] not in LAYERS:
        print("usage: gate-marker.py <%s> [--repo <path>]" % "|".join(LAYERS),
              file=sys.stderr)
        return 2
    layer = args[0]

    start = os.getcwd()
    if "--repo" in args:
        i = args.index("--repo")
        if i + 1 < len(args):
            start = args[i + 1]

    root = repo_root(start)

    try:
        os.makedirs(STATE_DIR, exist_ok=True)
        data = {}
        if os.path.isfile(STATE):
            try:
                with open(STATE) as f:
                    data = json.load(f)
            except Exception:
                data = {}
        if not isinstance(data, dict):
            data = {}
        data.setdefault(root, {})
        if not isinstance(data[root], dict):
            data[root] = {}
        data[root][layer] = time.time()

        tmp = STATE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(data, f, indent=2)
        os.replace(tmp, STATE)
    except Exception as e:
        print("could not record marker: %s" % e, file=sys.stderr)
        return 1

    print("recorded: %s ran for %s" % (layer, root))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        sys.exit(1)
