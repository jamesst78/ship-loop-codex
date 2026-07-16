#!/usr/bin/env bash
# check-deps.sh — read-only probe for the ship-loop stack in Codex.
# Reports what powers each gate stage. Makes NO changes — safe to run anytime.
set -u

CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
SKILLS="${CODEX_HOME}/skills"
ok=0
missing=0

say() { printf '  %-26s %s\n' "$1" "$2"; }

probe_skill() {
  if [ -f "${SKILLS}/$1/SKILL.md" ]; then
    say "$1" "[OK]      $2"
    ok=$((ok + 1))
  else
    say "$1" "[MISSING] $2 runs by hand"
    missing=$((missing + 1))
  fi
}

echo "ship-loop dependency check (Codex)"
echo "=================================="
echo "CODEX_HOME: ${CODEX_HOME}"
echo
echo "Skills:"
probe_skill ship-loop              "the loop itself"
probe_skill grill-with-docs        "pre-flight / grill"
probe_skill grilling               "grill-with-docs dependency"
probe_skill domain-modeling        "grill-with-docs dependency"
probe_skill simplify               "SIMPLIFY"
probe_skill claude-review          "INDEPENDENT REVIEW (other model)"
probe_skill structural-code-review "STRUCTURE REVIEW"
probe_skill frontend-visual-qa     "RUNTIME SMOKE (UI)"

echo
echo "Independent reviewer (the other model):"
if command -v claude >/dev/null 2>&1; then
  say "claude CLI" "[OK]      $(command -v claude)"
  ok=$((ok + 1))
else
  say "claude CLI" "[MISSING] review degrades to single-model -> flag residual risk"
  missing=$((missing + 1))
fi

echo
echo "Enforcement:"
if [ -s "${CODEX_HOME}/AGENTS.md" ]; then
  say "AGENTS.md" "[OK]      standing rule loaded every session"
  ok=$((ok + 1))
else
  say "AGENTS.md" "[MISSING] loop is available but not guaranteed"
  missing=$((missing + 1))
fi
for f in hooks.json hooks/ship-loop-gate.py hooks/gate-marker.py; do
  if [ -f "${CODEX_HOME}/${f}" ]; then
    say "$f" "[OK]"
    ok=$((ok + 1))
  else
    say "$f" "[MISSING] gate enforcement degraded"
    missing=$((missing + 1))
  fi
done

echo
echo "  VERIFY stage: the project's own lint/typecheck/test commands (nothing to install)."
echo
echo "present: ${ok}   missing: ${missing}"
if [ "$missing" -gt 0 ]; then
  echo "Missing pieces downgrade automation; they never remove a gate layer. See reference/setup.md."
fi
echo "Hook trust: if the gate stops firing, run /hooks and confirm it is trusted + enabled."
exit 0
