---
name: simplify
description: Review the changed code for reuse, simplification, efficiency, and altitude cleanups, then apply the fixes. Quality only — it does not hunt for bugs. Use as the SIMPLIFY layer of the ship-loop gate, once per slice, after VERIFY passes and before the independent review.
---

# Simplify

## Purpose

Improve the quality of the changed code without changing its behavior. Review it for
**reuse**, **simplification**, **efficiency**, and **altitude**, then fix what you find.

**This is not a bug hunt.** Correctness is the independent review's job (`claude-review`
plus spun Codex reviewers). If you notice a real bug, note it and hand it to that layer —
do not turn this pass into a debugging session.

**This layer applies changes.** That is what separates it from every review layer: a review
comments, `simplify` edits. This is why "the review probably covered it" is never a reason
to skip it — the review does not, and cannot, do this.

## Scope

Default to the current slice's diff:

```bash
git diff HEAD          # uncommitted work
git diff <base>...HEAD # the slice/branch
```

If the caller named a target, use that instead. Do not wander outside the reviewed diff —
a cleanup that requires changes well outside it is a finding to report, not to apply.

## Phase 1 — Review (4 cleanup agents in parallel)

Fan out **4 independent review agents** via `spawn_agent`, in a **single batch** so they
run concurrently. Each gets the diff and exactly one of the four angles below. Running them
as one agent with four checklists is not the same thing — the point is four independent
readings that do not contaminate each other.

Each agent returns findings as a flat list, each with:
- `file` and `line`
- a one-line `summary` of the defect
- the concrete **cost** — what is duplicated, wasted, or made harder to maintain

Prefer a few high-conviction findings over a long list of nits. An agent that finds nothing
should say so rather than manufacture work.

### The four angles

**Reuse** — this code reimplements something that already exists. Look for a helper,
utility, type, constant, or pattern already in the repo that does this job; near-duplicate
logic that should be one function; a hand-rolled version of something the framework or
stdlib already provides. The cost is divergence: two copies drift, and the next reader
cannot tell which is authoritative.

**Simplification** — this code is more complicated than the problem requires. Look for
abstractions that do not pay for themselves, indirection with one caller, branching that a
better data shape would erase, dead paths and unused exports, state that could be derived,
nesting that inverts to an early return. The cost is comprehension: every needless concept
is one more thing the next reader must hold.

**Efficiency** — this code does more work than it needs to. Look for repeated work that
could be hoisted, N+1 queries and per-item round trips, scans that should be lookups,
re-computation of stable values, data fetched and discarded. Judge it against realistic
input sizes for this codebase — do not micro-optimize a 10-element loop. The cost is real
latency or spend, so state which.

**Altitude** — this code sits at the wrong level. Look for domain rules leaking into
generic helpers, low-level detail exposed in a high-level function, a function doing work
that belongs to its caller (or vice versa), a module reaching into state it does not own,
naming that describes the mechanism instead of the intent. The cost is boundaries: wrong
altitude is how modules grow tangled.

## Phase 2 — Apply the fixes

Wait for all four agents. Then:

1. **Dedup** findings that point at the same line or the same underlying mechanism — the
   four angles overlap by design, and the same cleanup will often be reported twice.
2. **Fix each remaining finding directly.** This layer edits code.
3. **Skip** any finding whose fix would change intended behavior, require changes well
   outside the reviewed diff, or that you judge to be a false positive. Note the skip and
   move on — do not argue with it at length.
4. **Re-run VERIFY** (the project's lint/typecheck/test commands). Behavior must be
   unchanged; if a test goes red, you changed behavior — revert that fix.

Finish with a brief summary of what was fixed and what was skipped, or confirm the code was
already clean. "Already clean" is a legitimate outcome and better than inventing churn.

## Last step — record that this layer ran

```bash
python3 ~/.codex/hooks/gate-marker.py simplify
```

The ship-loop Stop hook has no other way to see that SIMPLIFY ran — Codex has no `Skill`
tool, so there is no transcript signature to detect. **Only write this marker if you
actually ran the pass.** Writing it otherwise disables the only enforcement the gate has.
