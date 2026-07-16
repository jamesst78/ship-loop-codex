# Setup — ship-loop in Codex

This setup path is for **Codex as the main agent**, with **Claude as the independent
reviewer**. That role split is the point of the loop, not an implementation detail: the
reviewer must not be the model that wrote the code, because a model re-reading its own
work reproduces its own blind spots.

Everything below is already installed on this machine. This file is the map for a new
machine, and the reference for what each piece does.

## 1. What powers each stage

| Tool | Powers stage | Where it lives |
|------|--------------|----------------|
| `grill-with-docs` | Pre-flight (grill the plan) | `$CODEX_HOME/skills/grill-with-docs/` |
| `simplify` | Simplify | `$CODEX_HOME/skills/simplify/` |
| `claude-review` | Independent review (**the other model**) | `$CODEX_HOME/skills/claude-review/` |
| `structural-code-review` | Structure review | `$CODEX_HOME/skills/structural-code-review/` |
| `frontend-visual-qa` | Runtime smoke (UI work) | `$CODEX_HOME/skills/frontend-visual-qa/` |
| project's own commands | Verify | the repo — no skill needed |

Supporting skills: `grilling`, `domain-modeling` (both invoked by `grill-with-docs`).

## 2. Probe

```bash
bash <skill-dir>/scripts/check-deps.sh
```

Read-only. Reports which skills, hooks, and the `claude` CLI are present.

## 3. The enforcement layer

Two pieces, both outside this skill:

- **`~/.codex/AGENTS.md`** — always loaded, every session. Carries the standing rule to
  frame-first and gate every slice. Without it, this skill is *available* but not
  *guaranteed*.
- **`~/.codex/hooks.json` → `~/.codex/hooks/ship-loop-gate.py`** — a `Stop` hook. If a
  slice edited code but SIMPLIFY or STRUCTURE REVIEW show no sign of having run, it
  blocks the turn from ending.

**Hook trust:** Codex hashes each hook command and requires explicit approval the first
time it sees it — and again after any edit. If the gate silently stops firing, that is the
first thing to check: run `/hooks` and confirm it is trusted and enabled.

## 4. How the gate detects a skipped layer

Codex has **no `Skill` tool**, so there is no transcript signature for "simplify ran" the
way there is in Claude Code. The gate uses a hybrid:

- **Code edited?** — read from the session rollout: `apply_patch` calls, filtered to real
  code (docs/config-only edits never trigger the gate).
- **Layer ran?** — a marker, written by the skill itself as its final step:

  ```bash
  python3 ~/.codex/hooks/gate-marker.py <simplify|structure>
  ```

- **Window** — resets at every `git commit`, so a long multi-slice session is judged on
  the current slice only.

The marker is the weak link by design: a model could write one without doing the work.
That is the same failure mode as Claude Code's version (which detects invocation, not
quality). Do not exploit it — it is the only enforcement this loop has.

## 5. Agent orchestration settings

The loop leans on `spawn_agent` fan-out (SIMPLIFY runs 4 agents; INDEPENDENT REVIEW runs
several lenses in parallel). Relevant `~/.codex/config.toml` keys:

```toml
[agents]
max_threads = 8   # default 6 — raise it if fan-out is queueing
max_depth = 1     # subagents cannot spawn subagents
```

`max_depth = 1` means a spun review agent cannot itself fan out. Keep fan-out at the top
level, one batch at a time.

## 6. Claude as the reviewer

`claude-review` shells out to the `claude` CLI in print mode. It needs `claude` on PATH and
an authenticated session. It is **review-only** — it returns findings and does not patch.
You fix what you accept.

## 7. Degradation rules

Missing pieces **downgrade automation; they never remove a gate layer.**

- **A skill is missing** → that stage runs by hand against `phase-checklist.md`, and you say
  so. No stage is silently skipped.
- **`claude` unavailable** → INDEPENDENT REVIEW still runs, but degrades from dual to
  single. Run the spun Codex review agents, add any other independent reviewer you can
  reach, and flag **"ran without a second model"** as a residual risk on the slice.
- **The one thing that is never acceptable:** substituting your own re-read of your own
  work for the independent layer. Fresh context is not model diversity.
