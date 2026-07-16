# Completion Gate — definition of done

A unit of work is **not done** until this flow has run to green. Treat it as the
definition of done, not optional polish. Each layer catches the cheapest class of
failure it can: mechanical checks first, then simplification, independent review,
structure review, runtime verification, and commit hygiene.

This gate fires at the end of **every phase**, not once at the end of the whole
effort. The framing pass (plan + grill + design the system) happens up front in
`SKILL.md`; each phase then runs Pre-flight → Implement → this gate → commit.

Read this at the moment of use, not from memory. Follow every step in order,
including the loops. Do not self-certify — the author shares their own blind spots,
which is exactly what the independent layers exist to catch.

Each stage names the tool that powers it and the manual fallback when that tool
isn't installed (see `setup.md`). Use the project's actual commands — replace
examples like `pnpm test` with the local equivalents.

**You are Codex, the implementer.** The independent-review layer is Claude, via the
`claude-review` skill. The reviewer must never be the model that wrote the code.

```mermaid
flowchart TD
  PF["0 · PRE-FLIGHT<br/>enumerate decisions · states · inputs · invariants<br/>grill the plan · write adversarial test stubs"] --> IMP["Implement"]
  IMP --> V{"VERIFY<br/>lint · typecheck · tests · install checks"}
  V -- fail --> IMP
  V -- pass --> S["1 · SIMPLIFY<br/>remove needless complexity"]
  S --> R["2 · INDEPENDENT REVIEW — DUAL<br/>spun Codex agents AND Claude (claude -p)<br/>correctness · tests · docs/spec · security"]
  R -- findings --> FR["fix findings → re-verify"]
  FR --> R
  R -- clean --> ST["3 · STRUCTURE REVIEW<br/>boundaries · duplication · abstractions"]
  ST -- findings --> FS["fix findings → re-verify"]
  FS --> ST
  ST -- clean --> SM["4 · RUNTIME SMOKE<br/>boot real app + exercise real flow"]
  SM -- fail --> IMP
  SM -- pass --> C["5 · COMMIT HYGIENE<br/>status · secrets · artifacts · commit"]
```

## VERIFY

> **Tool:** the project's own lint/typecheck/test commands, run directly. There is no native verify skill in Codex — run the real commands and read the real output.

Run mechanical checks after every meaningful change:

```bash
pnpm lint
pnpm typecheck
pnpm test
```

Add the equivalent checks for the stack: formatter, typecheck/compile, unit and
integration tests, coverage thresholds for risky pure logic, dependency/install
checks, generated-code checks. **Do not move deeper while mechanical checks are red.**

## 0 · PRE-FLIGHT

> **Tool:** `grill-with-docs` to pressure-test the plan against project docs/decisions. **Fallback:** grill manually against the docs, schemas, and ADRs you have.

Before implementation, enumerate the problem space — this prevents review rounds
from discovering missing cases one at a time. Pick the artifacts that fit:

- **Decision table** — classification, branching, permission, routing, handling
  logic. List input axes and expected outcome for every meaningful combination.
- **State-machine table** — lifecycles, jobs, queues, workflows, external calls,
  retries, crash recovery. List states, meanings, transitions, invalid transitions.
- **Field / input inventory** — forms, API payloads, provider calls, DB writes,
  exports, imports, generated files. List every field, source, validation rule,
  sink, and failure behavior.
- **Invariant list** — constraints from the plan, docs, product requirements,
  ADRs, schemas, and existing behavior.
- **Adversarial test stubs** — failing tests / checklist items for empty,
  malformed, duplicate, boundary, authorization, tenancy, idempotency, concurrency,
  and partial-failure cases.

If a surface is multi-axis, split enumeration across multiple reviewers/agents
before coding, then merge their findings into one implementation checklist.

## 1 · SIMPLIFY

> **Tool:** the `simplify` skill (fans out 4 cleanup agents via `spawn_agent`, then applies the fixes). **Fallback:** manual review for the items below. **Last step:** `python3 ~/.codex/hooks/gate-marker.py simplify`.

**Not optional, and not redundant with the review layer.** `simplify` *applies*
cleanups — it changes code; a review only comments. Run it as its own pass every
slice, even after the independent review. This is one of the two most-skipped layers
(along with STRUCTURE REVIEW); skipping it because "review probably covered it" is the
exact failure to avoid.

Run the simplification pass, then re-run VERIFY. Look for:

- unnecessary abstractions
- duplicated logic
- slow or wasteful work
- hard-to-read branching
- unused code and dead paths
- easier ways to express the same behavior

## 2 · INDEPENDENT REVIEW — DUAL: spun Codex agents AND Claude

> **Tool:** independent **Codex** review agents (`spawn_agent`, separate from the thread that wrote the code) **AND** the `claude-review` skill (`claude -p`, a genuinely different model) — two reviewers, two blind-spot profiles. **Fallback:** if Claude is unavailable, still run the spun Codex agents, add any other independent reviewer (another agent, model, or person), and flag "ran without a second model" as a residual risk.

This is **not** a single pass. Every change / phase / slice is reviewed by **both** spun
Codex reviewers **and** Claude before it can close — neither substitutes for the other.

**Why both, and why Claude specifically.** You wrote this code. Re-reading your own work
reproduces your own misreadings — same model, same priors, same blind spot. A spun Codex
agent buys you *fresh context* (no investment in the approach), which is real but is not
model diversity. Claude buys you a **different blind-spot profile**, which is the thing
the gate actually exists for. That is why the Claude leg is mandatory, not a bonus.

1. **Spun Codex agents first.** *Before* handing the diff to Claude, fan out independent
   review agents via `spawn_agent` — separate from the thread that wrote the code, so the
   reviewer does not inherit the author's context — and have them review **and** verify the
   change. Give each agent a distinct lens rather than N identical reviewers; run them in
   parallel, in one batch. Cover what an independent pass covers:
   - an adversarial test author or reviewer
   - a docs/spec consistency review
   - a code review from another agent (not the author re-reading their own work)
   - a security or data-boundary review for sensitive surfaces
   - a product behavior review for user-facing flows
2. **Then Claude.** Run the `claude-review` skill (a different model) on the same change.
   It is review-only — it returns findings, it does not patch. Fix what you accept yourself.

Fold **both** reviewers' findings into one list, adversarially verify to kill false
positives (Claude false-positives too), fix every accepted finding, re-run VERIFY, and
repeat until clean or remaining findings are explicitly deferred. If review loops keep
surfacing the same class of issue, stop patching one instance at a time — audit the whole
class and fix it in one pass.

## 3 · STRUCTURE REVIEW

> **Tool:** the `structural-code-review` skill. **Fallback:** manual structural pass on the checks below. **Last step:** `python3 ~/.codex/hooks/gate-marker.py structure`.

**Not optional, and not covered by correctness/independent review.** This layer judges
*architecture* — boundaries, ownership, duplication, oversized files/functions, leaky
abstractions — which a bug-focused review (Codex or Claude) does not. Run
`structural-code-review` as its own pass every slice. It is the second of the two
most-skipped layers (with SIMPLIFY); run it explicitly, don't fold it into a review.

Run a structural maintainability pass, then re-run VERIFY. Check:

- boundaries and ownership
- duplicated operational logic
- large files, large functions, overgrown components
- abstractions that do not pay for themselves
- domain rules leaking into generic helpers
- services/helpers reaching into state they should not own
- branching that should be replaced by a clearer model

Refactor only when it materially improves maintainability.

## 4 · RUNTIME SMOKE

> **Tool:** `frontend-visual-qa` for UI (desktop + mobile screenshots, state coverage, keyboard paths) · boot the app and exercise it directly. **Fallback:** boot the app and drive the flows by hand.

Tests are not enough. Boot the actual app/service in the closest practical local
environment and exercise:

- the main happy path
- at least one realistic failure path
- malformed or missing inputs
- invalid or missing auth when relevant
- duplicate or boundary values
- any external integration, DB write, queue, file, or generated artifact touched

For frontend work, include real-browser checks at desktop and mobile widths. For
backend work, include real requests/commands against a running service when
possible. Record any skipped smoke checks and why.

## 5 · COMMIT HYGIENE

> **Tool:** git. **Fallback:** none — always do this.

Before committing:

- review `git status`
- inspect the diff
- exclude generated artifacts that should not be committed
- check for secrets, tokens, env files, private data, and local-only paths
- ensure docs, tests, migrations, and generated types are included when needed
- commit only after the gate passes or explicit deferrals are recorded
