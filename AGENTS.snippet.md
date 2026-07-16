## Implementation workflow — ship-loop

For any non-trivial implementation — a feature, slice, or milestone, in ANY repo — use the
**`ship-loop`** skill and follow its cadence. Do not improvise an ad-hoc process.

**You are the implementer. Claude is the independent reviewer.** That split is the design, not
a detail: a model re-reading its own work reproduces its own blind spots, so the reviewer must
never be the model that wrote the code.

> **⚠️ Vocabulary.** The gated, shippable unit is a **SLICE** (one vertical, independently
> shippable change — one PR). The completion gate runs **once per slice.** `ship-loop`'s
> "phase" ≡ "slice": read every "phase" in that skill as "slice". A `phase-N.md` subsystem
> spec is a *document*, not a unit you gate.

- **Frame before coding (once):** plan and slice the work into vertical, shippable slices, then
  grill the plan with `grill-with-docs` before committing to an approach. For UI work, design
  the system (tokens/components) before building pages.
- **Invoke the sub-skills yourself.** `grill-with-docs`, `grilling`, `domain-modeling`,
  `simplify`, `structural-code-review`, `claude-review`, `frontend-visual-qa` are installed —
  invoke them the moment their step is due. Never simulate a skill inline instead of running it.
- **Gate every slice:** verify → simplify → independent review (spun Codex agents AND Claude)
  → structure review → runtime smoke → commit. At the END OF EACH SLICE, not once at the end.
- **Do not self-certify.** Passing tests plus your own re-read is not proof of correctness.
- **Scale rigor to risk:** a one-line change doesn't need the full gate; a data-driven, billing,
  auth, or user-facing change does.

### The two most-skipped layers — SIMPLIFY and STRUCTURE REVIEW

Run **both**, every slice, as their own passes. They are NOT redundant with the review layer:
`simplify` *applies* cleanups (a review only comments); `structural-code-review` judges
architecture/boundaries/duplication (a correctness review doesn't). Each records that it ran,
as its last step:

```bash
python3 ~/.codex/hooks/gate-marker.py simplify     # after the simplify pass
python3 ~/.codex/hooks/gate-marker.py structure    # after the structural pass
```

Markers are keyed by **repo**; on a cross-repo slice record each repo you touched with
`--repo <path>`. A `Stop` hook blocks the turn when a slice edited code but the markers are
absent. Codex has **no `Skill` tool**, so there is no transcript signature to detect — the
marker *is* the signature. **Never write a marker for a layer you did not actually run.** That
is not gaming a linter; it is disabling the only enforcement this loop has.

If the gate seems not to fire: `CODEX_SHIP_LOOP_GATE_DEBUG=1` prints to stderr why it stayed
silent.

### Independent review = spun Codex agents AND Claude (dual, every slice)

Two reviewers; neither substitutes for the other:

1. **Spun Codex agents.** Fan out review agents via `spawn_agent`, separate from the thread that
   wrote the code, each with a distinct lens. Read-only fan-out, run in parallel, in one batch.
   This buys **fresh context** — real, but *not* model diversity; they share your blind spots.
2. **Claude — mandatory, the ONLY true cross-model review here.** Run `claude-review`. Because
   **you are the author**, a Codex review of your own code is a *self-review*. Skipping Claude
   means the slice got **zero** independent review, however many Codex agents ran. If Claude is
   unavailable, run everything else, add any other reviewer, and record **"ran without a second
   model"** as an explicit residual risk — never let your own re-read stand in for it.

Fold both reviewers' findings into one ranked list, adversarially verify to kill false positives
(Claude false-positives too), fix the high-risk ones, then close the slice.

**Never relay a claim as a result.** "The tests pass" is a claim until you have run them and read
the output. A frontend QA "PASS" with no screenshot paths and no per-check evidence is not a pass.

### Agent orchestration — parallelize the thinking, serialize the writing

Threads are cheap; use many. The hard constraint: **concurrent threads share one working tree
with no locking.**

- **✅ Fan out READ-ONLY analysis freely** (4+ agents, one lens each) → they return findings →
  you merge/dedupe → **ONE writer applies.**
- **❌ Never fan out WRITE agents over the same files.** They clobber; the lenses aren't
  independent (dead code ↔ duplication ↔ branching overlap by construction); and each reads a
  diff the others are mutating, so its analysis is stale before it writes.
- **✅ Fan out WRITES only across disjoint scopes** — different repos, provably disjoint modules,
  or separate git worktrees.

`max_depth = 1` means a spun agent cannot itself spawn — keep fan-out top-level, one batch.

### Frontend work is never self-certified from code

Any UI change must be verified in a real browser — desktop + mobile screenshots, the changed
flow actually driven. Reading source is NOT verification; UI that compiles can still render
broken. Use `frontend-visual-qa`. If something blocks it, say so explicitly — don't skip silently.

Reviews also only see the **git state of the directory you point them at**. Sibling repos are
separate git repos and are **invisible** to a review run from elsewhere — that is why cross-repo
changes silently escape review. Run the independent + structure review against **each changed
repo's own git state** (`claude-review --cwd <repo>`).
