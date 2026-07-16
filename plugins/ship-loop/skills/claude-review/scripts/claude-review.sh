#!/usr/bin/env bash
# claude-review.sh — run an independent Claude review over local git state.
#
# The mirror image of /codex-review in the Claude Code stack: there, Claude is the
# implementer and Codex is the independent reviewer. Here, Codex is the implementer
# and CLAUDE is the independent reviewer. The reviewer must never be the model that
# wrote the code — that is the entire point of this layer.
#
# Review-only: Claude runs with a read-only tool allowlist and cannot patch the tree.
#
# Usage: claude-review.sh [--base <ref>] [--scope auto|working-tree|branch]
#                        [--cwd <repo>] [--model <alias>]
#
# IMPLEMENTATION NOTE (do not "clean this up" back):
#   macOS ships bash 3.2, which mis-parses a heredoc inside $( ). An apostrophe in
#   the prompt text (e.g. "the author's reasoning") makes bash hunt for a closing
#   quote and block on stdin FOREVER — it looks exactly like a slow model. The
#   prompt is therefore built by writing a heredoc straight to a file, never
#   inside a command substitution. Keep it that way.
set -u

BASE=""
SCOPE="auto"
CWD="$PWD"
MODEL="opus"

# `shift 2` with only one arg left is a NO-OP in bash 3.2 (it fails and shifts nothing),
# so the loop re-matches the same $1 forever. Verified: `claude-review.sh --base` spun
# until killed, producing nothing — indistinguishable from the slow-model hang this
# script's header warns about. Every flag must therefore prove it has a value.
need_val() { [ $# -ge 2 ] || { echo "error: $1 requires a value" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --base)   need_val "$@"; BASE="$2"; shift 2 ;;
    --scope)  need_val "$@"; SCOPE="$2"; shift 2 ;;
    --cwd|-C) need_val "$@"; CWD="$2"; shift 2 ;;
    --model)  need_val "$@"; MODEL="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

command -v claude >/dev/null 2>&1 || {
  echo "claude CLI not found. INDEPENDENT REVIEW degrades to single-model —"
  echo "run the spun Codex review agents and flag 'ran without a second model' as a residual risk."
  exit 1
}
cd "$CWD" 2>/dev/null || { echo "no such dir: $CWD" >&2; exit 2; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "not a git repo: $CWD" >&2; exit 2; }
REPO_ROOT="$(git rev-parse --show-toplevel)"

if [ "$SCOPE" = "auto" ]; then
  if [ -n "$(git status --porcelain 2>/dev/null)" ]; then SCOPE="working-tree"; else SCOPE="branch"; fi
fi
if [ -z "$BASE" ]; then
  for c in origin/master origin/main master main develop origin/develop; do
    git rev-parse --verify "$c" >/dev/null 2>&1 && { BASE="$c"; break; }
  done
fi
# An unresolvable base must FAIL LOUDLY. Unvalidated, `git diff "...HEAD"` (empty base) or
# a typo'd ref resolves to an empty diff with rc=0 — so the layer reports "No changes to
# review" and exits 0 having reviewed nothing. A review that silently reviews nothing is
# worse than no review, because it looks like a pass.
if [ "$SCOPE" = "branch" ]; then
  if [ -z "$BASE" ]; then
    echo "error: could not resolve a base ref (tried origin/master, origin/main, master, main, develop)." >&2
    echo "       Pass one explicitly: --base <ref>. Refusing to 'review' an empty diff." >&2
    exit 2
  fi
  git rev-parse --verify "$BASE" >/dev/null 2>&1 || {
    echo "error: base ref '$BASE' does not exist. Refusing to 'review' an empty diff." >&2
    exit 2
  }
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-review.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT INT TERM

DIFF_FILE="$WORK/review.diff"
case "$SCOPE" in
  working-tree) git diff HEAD > "$DIFF_FILE" 2>/dev/null; git diff HEAD --stat > "$WORK/stat.txt" 2>/dev/null ;;
  branch)       git diff "${BASE}...HEAD" > "$DIFF_FILE" 2>/dev/null; git diff "${BASE}...HEAD" --stat > "$WORK/stat.txt" 2>/dev/null ;;
  *) echo "bad scope: $SCOPE" >&2; exit 2 ;;
esac

# UNTRACKED FILES ARE NOT IN `git diff HEAD`. Codex's `*** Add File:` leaves a new file
# untracked until something stages it, while `git status --porcelain` counts it — so
# --scope auto picks working-tree and then sends an EMPTY diff. Verified: an add-only
# slice printed "No changes to review" and exited 0, meaning a brand-new file reached
# production having never been seen by the independent reviewer. Append each untracked
# file as a real diff. --no-index is used deliberately: it does not touch the index, so
# reviewing never mutates the user's git state (`git add -N` would).
if [ "$SCOPE" = "working-tree" ]; then
  untracked_n=0
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    [ -f "$u" ] || continue   # skip dirs/symlink targets that vanished
    git diff --no-index --binary -- /dev/null "$u" >> "$DIFF_FILE" 2>/dev/null || true
    untracked_n=$((untracked_n + 1))
  done <<EOF
$(git ls-files --others --exclude-standard 2>/dev/null)
EOF
  if [ "$untracked_n" -gt 0 ]; then
    printf '\n%s untracked file(s) included:\n' "$untracked_n" >> "$WORK/stat.txt"
    git ls-files --others --exclude-standard >> "$WORK/stat.txt" 2>/dev/null
  fi
fi

if [ ! -s "$DIFF_FILE" ]; then
  echo "No changes to review (scope=$SCOPE, base=$BASE, cwd=$REPO_ROOT)."
  echo "  (checked tracked edits AND untracked files — the tree really is clean)"
  exit 0
fi

# The diff goes to a FILE that Claude reads, not into argv: an 80KB diff through a
# shell argument is fragile, and reading it as a file lets the reviewer re-read hunks.
PROMPT_FILE="$WORK/prompt.txt"
cat > "$PROMPT_FILE" <<EOF
You are an INDEPENDENT reviewer. Another model (Codex/GPT) wrote this code; you did
not. Your value here is precisely that you do not share its blind spots — read the
diff on its own terms and do not assume the author reasoning was sound.

Repo:  $REPO_ROOT
Scope: $SCOPE (base: $BASE)
Diff:  $DIFF_FILE   <- Read this file first. It is the change under review.
Stat:  $WORK/stat.txt

Default to a code-review mindset: prioritise bugs, risks, behavioural regressions,
and missing tests. Findings are the primary output.

SECRETS: this repo CLAUDE.md / AGENTS.md may contain real QA credentials. Read them
for context, but NEVER echo a credential, token, key, or password into your findings.
Your output is captured into Codex session logs, stored in plaintext on disk. Refer to
a secret by name ("the QA login in CLAUDE.md"), never by value. If the diff itself
introduces a hardcoded secret, THAT is a finding: report it by file:line without
quoting the value.

Do this:
1. Read $DIFF_FILE.
2. If $REPO_ROOT/CLAUDE.md or $REPO_ROOT/AGENTS.md exists, Read it for project
   conventions and domain rules. They are NOT auto-loaded in this session.
3. Read the changed files around each hunk for real context — a diff alone lies.
4. Report findings ordered by severity, each with file:line, what breaks, and a
   concrete failure scenario (inputs/state -> wrong output). If you cannot state a
   failure scenario, it is a nit, not a finding — label it as such or drop it.
5. Cover: correctness, regressions, missing or weak tests, docs-vs-code drift,
   security and data boundaries, and user-facing behaviour.
6. If you find nothing real, say so explicitly and name the residual risks and
   testing gaps. Do not manufacture findings to look thorough.

Do NOT restructure, reformat, or nitpick style — a separate simplify pass and a
separate structural pass already own those. Do not fix anything; you are review-only.
EOF

# Review-only is enforced by the tool allowlist (no Edit/Write/Bash), NOT by
# --permission-mode plan: plan mode wants an approval to exit that -p cannot give.
# --safe-mode isolates the reviewer from this machine's Claude Code customizations, so
# the parent's SessionEnd playwright cleanup and ship-loop Stop gate never fire inside
# a review. Auth, model selection, built-in tools and permissions still work normally.
claude -p "$(cat "$PROMPT_FILE")" \
  --model "$MODEL" \
  --safe-mode \
  --add-dir "$WORK" \
  --allowedTools "Read" "Grep" "Glob"
rc=$?
exit $rc
