#!/usr/bin/env bash
# install.sh — install the parts of ship-loop that a Codex PLUGIN cannot carry.
#
# WHY THIS EXISTS: `codex plugin add ship-loop` installs the SKILLS and nothing else.
# Codex plugin manifests accept only { id, name, version, description, skills, apps,
# mcpServers, interface, author, homepage, repository, license, keywords } — there is no
# `hooks` field, and the `plugin_hooks` feature flag is `removed`. So the Stop hook — the
# only thing that actually ENFORCES the gate — has to be installed here.
#
# This script is deliberately conservative with files you own:
#   * ~/.codex/hooks.json  -> MERGED, never overwritten (you may already have hooks)
#   * ~/.codex/AGENTS.md   -> APPENDED once, idempotently, between markers
#   * ~/.codex/config.toml -> only appends [agents] if absent; backs up first
#
# Usage:
#   ./install.sh            # install / update
#   ./install.sh --dry-run  # show what would change, touch nothing
#   ./install.sh --uninstall
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
DRY=0
UNINSTALL=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --uninstall) UNINSTALL=1 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown arg: $a" >&2; exit 2 ;;
  esac
done

say()  { printf '  %s\n' "$1"; }
run()  { if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "$*"; else eval "$@"; fi; }

BEGIN="<!-- BEGIN ship-loop (managed by ship-loop-codex install.sh) -->"
END="<!-- END ship-loop -->"

echo "ship-loop installer"
echo "==================="
say "CODEX_HOME: $CODEX_HOME"
[ "$DRY" = 1 ] && say "DRY RUN — nothing will be written"
echo

command -v python3 >/dev/null 2>&1 || { echo "error: python3 is required (the hooks are python)." >&2; exit 1; }

if [ "$UNINSTALL" = 1 ]; then
  echo "Uninstalling:"
  # Deregister BEFORE deleting the script: a hooks.json entry pointing at a missing file
  # would make Codex try to run a hook that no longer exists on every Stop.
  if [ -f "$CODEX_HOME/hooks.json" ] && [ "$DRY" = 0 ]; then
    python3 - "$CODEX_HOME/hooks.json" <<'PY'
import json, os, sys
path = sys.argv[1]
try:
    with open(path) as f:
        data = json.load(f)
except Exception:
    print("  !! hooks.json unreadable — remove the ship-loop-gate Stop entry by hand.")
    raise SystemExit(0)
stop = data.get("hooks", {}).get("Stop", [])
kept_groups, removed = [], 0
for group in stop:
    kept = [h for h in group.get("hooks", []) if "ship-loop-gate.py" not in str(h.get("command", ""))]
    removed += len(group.get("hooks", [])) - len(kept)
    if kept:
        group["hooks"] = kept
        kept_groups.append(group)
if stop:
    data["hooks"]["Stop"] = kept_groups
    if not kept_groups:
        del data["hooks"]["Stop"]
    if not data.get("hooks"):
        data.pop("hooks", None)
tmp = path + ".tmp"
with open(tmp, "w") as f:
    json.dump(data, f, indent=2); f.write("\n")
os.replace(tmp, path)
left = sum(len(g.get("hooks", [])) for g in kept_groups)
print("  deregistered the Stop hook (removed %d; kept %d other Stop hook(s))" % (removed, left))
PY
  elif [ "$DRY" = 1 ]; then
    say "[dry-run] would deregister the Stop hook from hooks.json"
  fi
  run "rm -f '$CODEX_HOME/hooks/ship-loop-gate.py' '$CODEX_HOME/hooks/gate-marker.py'"
  if [ -f "$CODEX_HOME/AGENTS.md" ] && [ "$DRY" = 0 ]; then
    python3 - "$CODEX_HOME/AGENTS.md" "$BEGIN" "$END" <<'PY'
import re, sys
target, begin, end = sys.argv[1:4]
s = open(target).read()
s2 = re.sub(r"\n?" + re.escape(begin) + r".*?" + re.escape(end) + r"\n?", "", s, flags=re.S)
open(target, "w").write(s2)
print("  removed the AGENTS.md block (your own content untouched)")
PY
  fi
  say "Removed hooks + the AGENTS.md block."
  say "Left alone: config.toml [agents], your markers, and the skills"
  say "            (remove those with: codex plugin remove ship-loop)."
  exit 0
fi

# ---------------------------------------------------------------- 1. hooks (the gate)
echo "1. Hooks — the enforcement layer (a plugin cannot ship these)"
run "mkdir -p '$CODEX_HOME/hooks'"
run "cp '$HERE/hooks/ship-loop-gate.py' '$CODEX_HOME/hooks/ship-loop-gate.py'"
run "cp '$HERE/hooks/gate-marker.py'    '$CODEX_HOME/hooks/gate-marker.py'"
run "chmod +x '$CODEX_HOME/hooks/ship-loop-gate.py' '$CODEX_HOME/hooks/gate-marker.py'"
say "installed ship-loop-gate.py + gate-marker.py"

# MERGE into hooks.json rather than clobbering: the user may already run other Stop hooks.
if [ "$DRY" = 1 ]; then
  say "[dry-run] would merge the Stop entry into $CODEX_HOME/hooks.json"
else
  python3 - "$CODEX_HOME/hooks.json" <<'PY'
import json, os, sys
path = sys.argv[1]
cmd = 'python3 "$HOME/.codex/hooks/ship-loop-gate.py"'
entry = {"type": "command", "command": cmd, "timeout": 30,
         "statusMessage": "checking ship-loop gate"}

data = {}
if os.path.isfile(path):
    try:
        with open(path) as f:
            data = json.load(f)
    except Exception:
        print("  !! existing hooks.json is not valid JSON — not touching it.")
        print("     Add this Stop hook by hand: %s" % cmd)
        raise SystemExit(0)
if not isinstance(data, dict):
    data = {}
hooks = data.setdefault("hooks", {})
stop = hooks.setdefault("Stop", [])

# Idempotent: replace our entry if present, never duplicate it, never drop a sibling hook.
found = False
for group in stop:
    for h in group.get("hooks", []):
        if "ship-loop-gate.py" in str(h.get("command", "")):
            h.update(entry)
            found = True
if not found:
    stop.append({"hooks": [entry]})

os.makedirs(os.path.dirname(path), exist_ok=True)
tmp = path + ".tmp"
with open(tmp, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
os.replace(tmp, path)
others = sum(len(g.get("hooks", [])) for g in stop) - 1
print("  merged Stop hook into hooks.json" + (" (preserved %d other Stop hook(s))" % others if others > 0 else ""))
PY
fi

# ---------------------------------------------------------------- 2. AGENTS.md
echo
echo "2. AGENTS.md — the standing rule (without it the loop is available, not guaranteed)"
if [ "$DRY" = 1 ]; then
  say "[dry-run] would append the ship-loop block to $CODEX_HOME/AGENTS.md"
elif [ -f "$CODEX_HOME/AGENTS.md" ] && grep -q "BEGIN ship-loop" "$CODEX_HOME/AGENTS.md" 2>/dev/null; then
  python3 - "$CODEX_HOME/AGENTS.md" "$HERE/AGENTS.snippet.md" "$BEGIN" "$END" <<'PY'
import re, sys
target, snippet, begin, end = sys.argv[1:5]
s = open(target).read()
block = begin + "\n" + open(snippet).read().rstrip() + "\n" + end
s = re.sub(re.escape(begin) + r".*?" + re.escape(end), block, s, flags=re.S)
open(target, "w").write(s)
print("  updated the existing ship-loop block (your own AGENTS.md content untouched)")
PY
else
  touch "$CODEX_HOME/AGENTS.md"
  { printf '\n%s\n' "$BEGIN"; cat "$HERE/AGENTS.snippet.md"; printf '%s\n' "$END"; } >> "$CODEX_HOME/AGENTS.md"
  say "appended the ship-loop block to AGENTS.md"
fi

# ---------------------------------------------------------------- 3. config
echo
echo "3. config.toml — agent fan-out limits"
CFG="$CODEX_HOME/config.toml"
if [ -f "$CFG" ] && grep -q '^\[agents\]' "$CFG" 2>/dev/null; then
  say "[agents] already present — leaving your config alone"
elif [ "$DRY" = 1 ]; then
  say "[dry-run] would append [agents] max_threads=8 to config.toml"
else
  [ -f "$CFG" ] && cp "$CFG" "$CFG.bak-ship-loop"
  cat >> "$CFG" <<'EOF'

# ship-loop fan-out. SIMPLIFY runs 4 cleanup agents concurrently and INDEPENDENT REVIEW
# runs several lenses in parallel; the default max_threads=6 makes those queue.
# max_depth=1 (default) means a spun agent cannot itself spawn — keep fan-out top-level.
[agents]
max_threads = 8
max_depth = 1
EOF
  say "appended [agents] (backup: config.toml.bak-ship-loop)"
fi

# ---------------------------------------------------------------- 4. reviewer
echo
echo "4. The independent reviewer"
if command -v claude >/dev/null 2>&1; then
  say "claude CLI found: $(command -v claude)"
else
  say "!! claude CLI NOT found."
  say "   The independent-review layer is the POINT of this loop — without a second model,"
  say "   a Codex review of Codex's own code is a self-review. Install Claude Code, or run"
  say "   the loop knowing every slice carries 'ran without a second model' as a risk."
fi

echo
echo "Done."
echo
echo "NEXT — the gate does nothing until you trust it:"
echo "  Open Codex in a repo. It will offer to review and trust the new Stop hook at startup."
echo "  Approve it. '/hooks' shows trust state. Trust is keyed to the script's HASH, so it"
echo "  re-prompts after every update — that is expected, not a bug."
echo
echo "Verify anytime:  bash \$CODEX_HOME/skills/ship-loop/scripts/check-deps.sh"
echo "Debug a silent gate:  CODEX_SHIP_LOOP_GATE_DEBUG=1"
