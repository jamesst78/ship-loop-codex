---
name: ship-loop
description: "Claude Code shipping loop: enumerate the problem space and grill the plan, design the system (for UI work), implement, then run a definition-of-done gate (verify → simplify → independent review → structure review → runtime smoke → commit) before calling work complete. On first use it detects and offers to install the Claude Code tools each stage needs — the Codex review plugin, grill-with-docs, structural-code-review, frontend-visual-qa. Use when starting or finishing a meaningful unit of implementation work: a phase, feature slice, or milestone."
---

# Ship Loop

## Purpose

A repeatable loop for shipping a unit of work correctly, not just plausibly. It
front-loads thinking (enumerate the problem space, grill the plan), separates
design from implementation, and ends with a **definition-of-done gate** where
each layer catches a class of failure the cheaper layers miss.

The gate is not optional polish. Passing tests and a self-review is not proof the
work is correct — the author shares their own blind spots. Do not self-certify;
run the gate.

## Vocabulary — what "phase" means here (read first)

This skill's unit of work is a **phase**, and it uses "phase" and "feature slice"
interchangeably. In a repo that follows a Feature-Planning SOP — a `SLICES.md` build
plan plus `phase-N.md` subsystem-spec docs — **the gated unit is a
SLICE**, and you must read every "phase" in this skill as **"slice":**

- **Slice** = the vertical, independently-shippable unit of work (one `SLICES.md`
  entry, one PR). **The completion gate runs once per slice** — that is exactly what
  "gate every phase" below means.
- **`phase-N.md`** = a horizontal *subsystem spec document* ("how one layer works"). It
  is a spec you write, **not** a unit you gate. There is no "run the gate per
  `phase-N.md`."

So throughout this skill, **"phase" = the shippable slice the gate runs on** — never a
`phase-N.md` spec doc. Mapping the two is the single mistake that makes the reviewer
lose the thread and silently drop the gate. (Repos with no such SOP just read "phase"
as its plain meaning: a small, independently gate-able unit of work.)

## Which tool powers each stage (Codex as the main agent)

**You (Codex) are the implementer.** The independent-review layer is **Claude**,
reached via the `claude-review` skill — that is this loop's whole point: the
reviewer must not be the model that wrote the code. A model re-reading its own
work reproduces its own blind spots; a different model does not share them.

Every stage's tool is already installed under `$CODEX_HOME/skills/`:

| Tool | Powers stage | Notes |
|------|--------------|-------|
| `grill-with-docs` | Pre-flight (grill the plan) | wraps `grilling` + `domain-modeling` |
| `simplify` | Simplify | fans out 4 cleanup agents via `spawn_agent`, then applies fixes |
| `claude-review` | Independent review (the **other model**) | shells out to `claude -p`; review-only |
| `structural-code-review` | Structure review | architecture / boundaries / duplication |
| `frontend-visual-qa` | Runtime smoke (UI work) | desktop + mobile screenshots |
| project's own commands | Verify | lint / typecheck / test — no skill needed |

Run the read-only probe if anything looks missing:

```bash
bash <skill-dir>/scripts/check-deps.sh
```

Missing pieces **downgrade automation; they never remove a gate layer.** If a tool
isn't available, that stage runs by hand against `phase-checklist.md` and you say
so — no stage is silently skipped. Independent review is the one exception that
can't be self-substituted: if Claude is unavailable, run an explicit adversarial
pass, add any other independent reviewer, and flag "ran without a second model" as
a residual risk. Never let re-reading your own work stand in for it. See
[`reference/setup.md`](reference/setup.md) §7 for the exact behavior.

## Make It Run Every Time

This skill is **model-invoked** — Codex reads its description and decides whether
to load it. That makes the workflow *available*, not *guaranteed*. Two layers make
it reliable, and both are already in place on this machine:

1. **`~/.codex/AGENTS.md`** — always loaded, every session, every project. It
   carries the standing rule to frame-first and gate every slice. The rule
   guarantees the workflow is invoked; this skill supplies the detail.
2. **The `Stop` hook** (`~/.codex/hooks.json` → `ship-loop-gate.py`) — hard
   enforcement. If a slice edited code but SIMPLIFY or STRUCTURE REVIEW show no
   sign of having run, the hook blocks the turn from ending and says which layer
   is missing.

The hook detects SIMPLIFY and STRUCTURE REVIEW by **marker**, not by word match:
each skill records that it ran by calling

```bash
python3 ~/.codex/hooks/gate-marker.py <simplify|structure>
```

as its last step. Codex has no `Skill` tool, so there is no transcript signature to
scrape — the marker *is* the signature. Do not write a marker for a layer you did
not actually run; that defeats the only enforcement this loop has.

## How It Runs

Two parts: a **one-time framing pass** up front, then a **per-phase loop**. The
completion gate fires at the end of **every phase** — not once at the very end. The
shape is:

```
FRAME ONCE:   plan + slice into phases (= slices)  →  grill the plan  →  (UI) design the system
THEN, PER PHASE = PER SLICE (repeat):   pre-flight  →  implement  →  GATE → green  →  commit  →  next slice
FINALLY, PRs UP:   draft PRs (all repos)  →  full-pass review: Claude + Codex on every PR end-to-end  →  merge
```

### Up front — frame the work (once per effort)

Do this before any phase starts, and only redo it if the plan materially changes:

1. **Plan and slice.** Break the effort into phases / feature slices small enough
   that each one can pass the gate on its own.
2. **Grill the plan.** Pressure-test the approach against the project's own docs and
   domain language with `grill-with-docs` — terminology, invariants, documented
   decisions — before committing to an approach. **Invoke it now via the Skill tool**
   (`skill: grill-with-docs`). It is model-invocable — you do not need the user to type
   `/grill-with-docs`, and calling it from inside ship-loop is expected: a skill
   invoking another skill is allowed, and `grill-with-docs` is a *different* skill, so
   the "don't invoke a skill that is already running" rule does not apply. Do **not**
   simulate the grilling inline; run the actual skill. (It chains into `/grilling` and
   `/domain-modeling`, which are model-invocable too.)
3. **Design the system (UI work only).** Separate design-system creation from page
   implementation so screens come from a shared visual language, not improvised one
   at a time: collect references → generate tokens/components → refine until
   approved → share into the project → build pages from the system. Do this once;
   individual pages are then built phase by phase. Skip entirely for non-UI work.

### Per phase (= per slice) — repeat until the effort is done

For each phase — i.e. each **slice** from the plan (one `SLICES.md` entry):

1. **Pre-flight that phase.** Map the problem space for *this* phase so review rounds
   don't discover missing cases one at a time. Pick the artifacts that fit (decision
   table, state-machine table, field/input inventory, invariant list) and write
   **adversarial test stubs** for the empty, malformed, duplicate, boundary,
   authorization, tenancy, idempotency, concurrency, and partial-failure cases. If a
   surface is multi-axis, split enumeration across agents and merge their findings.
   Re-grill by invoking the `grill-with-docs` skill (Skill tool — it is model-invocable
   from within ship-loop) if the phase introduces new domain decisions.
2. **Implement.** Build against the pre-flight checklist (and the approved design
   system for UI). Run mechanical checks (VERIFY) after every meaningful change —
   never let the implementation drift while lint/typecheck/tests are red.
3. **Run the completion gate to green.** Before calling the phase done, run the full
   gate in [`reference/phase-checklist.md`](reference/phase-checklist.md):

   ```
   VERIFY → SIMPLIFY → INDEPENDENT REVIEW (Claude AND Codex) → STRUCTURE REVIEW → RUNTIME SMOKE → COMMIT HYGIENE
   ```

   Read that file **at the moment of use** — don't work from memory — and follow
   every step in order, including the loops back to Implement on failure.
   **Independent review is a dual pass:** before Codex sees the change, spin an
   independent Claude review agent (`/code-review` and/or a review subagent, separate
   from the author) to review *and* verify it — *then* run `/codex-review`. Both are
   mandatory; neither substitutes for the other.
4. **Commit, then start the next phase.** A clean gate + commit closes the phase; the
   next phase begins again at Pre-flight.

### Finally — once the PRs are drafted and up (whole effort)

The per-phase gate runs on local git, one slice at a time. It is **not** a substitute for a
review of the *assembled* change set. Once every phase has shipped and the PRs are drafted and
up across all affected repos, run a **full-pass review of the complete end-to-end PRs on every
repo, using BOTH Claude and Codex** — neither substitutes for the other:

- **Codex pass:** fan out `spawn_agent` review agents across the affected repos — one bounded
  repo + lens each — then synthesize cross-repo (contract drift, aspect seams, duplication).
  Read-only fan-out: they report, you merge, one writer applies.
- **Claude pass (especially this one):** the `claude-review` skill on **each repo's full PR
  diff** — `gh pr checkout <n>` in that repo first, then target it with `--cwd <repo>` (a
  reviewer only sees the git state you point it at). Repeat for every affected repo. The
  per-slice passes saw slices; this one sees the whole feature assembled, end-to-end.
- Fold all findings into one ranked list, adversarially verify to kill false positives, fix the
  high-risk ones, and only then merge. No PR set merges on a single reviewer.

If you have a cross-repo PR-review skill installed (an org overlay may add one), use it to
drive the discovery + synthesis half — it does not replace the Claude pass.

## When To Use

- Starting a non-trivial implementation: run Pre-flight (and Design for UI) first.
- Finishing a phase, feature slice, milestone, or implementation batch: run the
  completion gate before reporting done.
- Once the PRs are drafted and up: run the PR-stage full-pass — spun Codex review agents
  **and** `claude-review` on every repo's complete PR, end-to-end, before merge.
- Setting up a new machine or project: run setup once so the stages are tooled.

For a one-line copy edit or a throwaway spike, this is overkill — scale the rigor to
the risk. When in doubt, run more of the gate, and state what you scoped and why.
