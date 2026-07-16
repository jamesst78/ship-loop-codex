# ship-loop for Codex

A shipping loop for [Codex](https://github.com/openai/codex): frame and grill the plan,
implement, then run a **definition-of-done gate** before calling work complete.

> ### Credit — this is a port, not an original
> The loop, and most of the skills in it, are **[@mstfash](https://github.com/mstfash)'s work**:
> **https://github.com/mstfash/skills**. Go there first — that's the upstream and the original
> thinking.
>
> His `ship-loop` runs **Claude as the implementer and Codex as the independent reviewer**.
> **This repo is the same loop with the roles swapped: Codex implements, Claude reviews.** The
> principle is his and it's unchanged — *the reviewer must never be the model that wrote the
> code* — only the direction is flipped, for people who drive from the Codex app.
>
> Ported from upstream, adapted to Codex's primitives: `ship-loop`, `grill-with-docs`,
> `grilling`, `domain-modeling`, `structural-code-review`, `frontend-visual-qa`.
> New here (because Codex has no equivalent): `simplify`, `claude-review`, and the Stop-hook gate.

```
FRAME ONCE:  plan + slice  →  grill the plan  →  (UI) design the system
PER SLICE:   pre-flight  →  implement  →  GATE → green  →  commit  →  next slice

GATE:  verify → simplify → independent review (Codex agents ‖ Claude) → structure review
       → runtime smoke → commit
```

## The one idea

**The reviewer must never be the model that wrote the code.**

When a model misreads an API contract, asking it to re-check its own work reproduces the same
misreading — same weights, same priors, same blind spot. A *different* model doesn't share that
blind spot; it has its own, somewhere else.

So this loop is a **diversity mechanism, not a quality ranking**. Codex implements; **Claude
reviews**, via the `claude-review` skill (`claude -p`). Spawning a fresh Codex agent to review
Codex's code buys you *fresh context* — genuinely useful, no investment in the approach — but it
is **not** model diversity. That's why the Claude leg is mandatory rather than a bonus.

(If you drive from Claude Code instead, invert it: Claude implements, Codex reviews. Same loop,
same principle, roles swapped.)

## Install

```bash
# 1. skills
codex plugin marketplace add jamesst78/ship-loop-codex
codex plugin add ship-loop@ship-loop-codex     # <plugin>@<marketplace> — the bare name errors

# 2. the gate  ← REQUIRED; a plugin cannot ship hooks
git clone https://github.com/jamesst78/ship-loop-codex && cd ship-loop-codex
./install.sh          # --dry-run to preview, --uninstall to remove
```

### Why two steps?

Because Codex plugin manifests accept only
`{id, name, version, description, skills, apps, mcpServers, interface, author, homepage,
repository, license, keywords}` — **there is no `hooks` field**, and the `plugin_hooks` feature
flag is `removed`. `codex plugin add` installs the *skills*; the Stop hook that actually
**enforces** the gate has to come from `install.sh`.

`install.sh` is conservative with files you own: it **merges** into an existing `hooks.json`
(never clobbers other Stop hooks), appends to `AGENTS.md` between markers (idempotent, your own
content untouched), backs up `config.toml` before appending `[agents]`, and `--uninstall`
deregisters cleanly rather than orphaning a reference.

### Then trust the hook — it does nothing until you do

Open Codex in a repo; at startup it offers to review and trust the new Stop hook. Approve it.
`/hooks` shows trust state. **Trust is keyed to the script's hash**, so it re-prompts after every
update — expected, not a bug.

## What's in it

| Skill | Gate stage |
|---|---|
| `ship-loop` | the loop itself + `reference/phase-checklist.md` |
| `grill-with-docs` (+ `grilling`, `domain-modeling`) | pre-flight — grill the plan |
| `simplify` | SIMPLIFY — fans out 4 cleanup agents, then applies the fixes |
| `claude-review` | INDEPENDENT REVIEW — the other model |
| `structural-code-review` | STRUCTURE REVIEW — architecture, boundaries, duplication |
| `frontend-visual-qa` | RUNTIME SMOKE for UI |

Plus `hooks/ship-loop-gate.py` (the Stop gate) and `hooks/gate-marker.py`.

## How the gate knows a layer ran

Codex has **no `Skill` tool**, so unlike Claude Code there's no execution signature in the
transcript to scrape. Layers self-report:

```bash
python3 ~/.codex/hooks/gate-marker.py simplify     # last step of the simplify pass
python3 ~/.codex/hooks/gate-marker.py structure    # last step of the structural pass
```

The gate reads the session rollout for real code edits (`patch_apply_end`, `apply_patch`, and
shell writes), and blocks if a marker is missing **or older than the last edit**. Markers are
keyed by repo, so cross-repo work needs `--repo <path>`. The window resets at each **successful**
`git commit`.

This is honour-based: a model could write a marker without doing the work — the same failure mode
as Claude Code's version, which detects invocation rather than quality. It's the only enforcement
the loop has; don't game it.

**Debugging a silent gate:** `CODEX_SHIP_LOOP_GATE_DEBUG=1` prints to stderr *why* it stayed
silent. Every historical bug in this hook shared one property — silent failure, indistinguishable
from a pass — so it explains itself now.

## Requirements

- Codex CLI with `hooks` and `multi_agent` stable (verified on 0.142–0.144)
- `python3` (the hooks)
- **Claude Code** on `PATH` for `claude-review`. Without it the independent layer degrades to
  single-model, and every slice carries *"ran without a second model"* as a residual risk.

## Verify

```bash
bash ~/.codex/skills/ship-loop/scripts/check-deps.sh
```

## Notes for maintainers

Two things are load-bearing and must not be "tidied" away — both were found the hard way:

- **`claude-review.sh` builds its prompt by writing a heredoc to a file**, never
  `$(cat <<EOF ...)`. macOS ships bash 3.2, which mis-parses a heredoc inside command
  substitution: an apostrophe makes bash hunt for a closing quote and block on stdin *forever*,
  looking exactly like a slow model.
- **`ts_of()` keeps UTC explicit.** Rollout timestamps are UTC; a naive `.timestamp()` assumes
  local time and skews the gate by your UTC offset, so a marker written *hours before* an edit
  still counts as after it — the gate under-fires, silently.

## Credit & license

The loop and most of these skills originate with **[@mstfash](https://github.com/mstfash)** —
**https://github.com/mstfash/skills**. This repo is a Codex port with the reviewer/implementer
roles inverted; the design is his. If you use this, look at the upstream too.

MIT — see [LICENSE](LICENSE).
