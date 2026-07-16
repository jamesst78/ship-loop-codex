---
name: claude-review
description: Run an independent Claude review over local git state — the cross-model half of the ship-loop INDEPENDENT REVIEW gate. Use when a slice needs review by a model that did not write the code, or when asked to get a second opinion / independent review on a diff, branch, or PR. Review-only; it never patches.
---

# Claude Review

## Purpose

Get the current change reviewed by **a different model**. You (Codex) wrote this code.
This skill hands it to Claude, which did not.

This is the mirror image of `/codex-review` in the Claude Code stack: there Claude
implements and Codex reviews. Here Codex implements and Claude reviews. The direction
flips; the principle does not — **the reviewer must never be the model that wrote the
code.**

## Why this layer cannot be skipped or self-substituted

Re-reading your own work reproduces your own misreadings: same model, same priors, same
blind spot. A spun Codex review agent gives you *fresh context* — genuinely useful, no
investment in the approach — but it is **not model diversity**. It shares your failure
modes exactly.

Claude gives you a different blind-spot profile. That is the only reason this gate
catches what a self-review does not. Skipping it means the slice got **zero**
cross-model review, no matter how many Codex reviewers ran.

## Usage

```bash
bash ~/.codex/skills/claude-review/scripts/claude-review.sh [options]
```

| Option | Default | Meaning |
|---|---|---|
| `--scope auto\|working-tree\|branch` | `auto` | `auto` = working-tree if dirty, else branch |
| `--base <ref>` | first of `origin/master`, `origin/main`, `master`, `main` | branch-scope comparison base |
| `--cwd <repo>` | current dir | review a **sibling repo** without leaving this session |
| `--model <alias>` | `opus` | `opus` for depth, `sonnet` to go faster/cheaper |

Common calls:

```bash
# the slice you just implemented (uncommitted)
bash ~/.codex/skills/claude-review/scripts/claude-review.sh --scope working-tree

# the whole branch, PR-style
bash ~/.codex/skills/claude-review/scripts/claude-review.sh --scope branch --base origin/master

# a sibling repo (cross-repo feature) — no need to cd
bash ~/.codex/skills/claude-review/scripts/claude-review.sh --cwd ../frontend
```

To review several repos concurrently, launch each invocation as its own background job.
The script itself always runs in the foreground and blocks until Claude finishes.

## Rules

- **Review-only.** Do not ask it to fix anything. It runs with a read-only tool allowlist
  and cannot patch the tree. You fix what you accept.
- **Return the output verbatim** to the caller — do not paraphrase or summarise away
  findings. Then triage: fix accepted findings, and adversarially verify anything you
  think is a false positive rather than dismissing it because you disagree.
- **A large diff takes minutes.** `-p` buffers and prints once at the end, so no output
  does not mean it is stuck. Give it time before assuming failure.
- **Secrets.** Agent instruction files (`CLAUDE.md`/`AGENTS.md`) often carry real credentials
  for local/QA environments. The prompt already tells the reviewer never to echo secret
  *values* — Codex session rollouts are stored in plaintext under `~/.codex/sessions/`. If
  review output ever contains a live credential, treat that as a bug in this skill and fix
  the prompt.

## If Claude is unavailable

INDEPENDENT REVIEW **degrades; it does not disappear.** Run the spun Codex review agents,
add any other independent reviewer you can reach, and flag **"ran without a second model"**
as an explicit residual risk on the slice. Never let your own re-read stand in for it, and
never quietly drop the layer.

## Notes for whoever maintains this

The script is deliberately written around two traps, both verified the hard way:

- **bash 3.2 (macOS default)** mis-parses a heredoc inside `$( )`. An apostrophe in the
  prompt makes bash block on stdin forever — indistinguishable from a slow model. The
  prompt is built by writing a heredoc straight to a file. Do not "tidy" that back.
- **`--safe-mode` is load-bearing.** Without it a nested `claude -p` inherits this
  machine's Claude Code hooks — including a `SessionEnd` Playwright cleanup that kills
  MCP-controlled Chrome, which would sabotage a parent runtime-smoke pass.
