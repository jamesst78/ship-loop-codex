#!/usr/bin/env python3
"""Ship-loop completion-gate reminder — Codex Stop hook.

Port of the Claude Code hook of the same name. Fires a low-noise nudge when a slice's
code was edited but the two most-skipped gate layers — SIMPLIFY and STRUCTURE REVIEW —
show no sign of having actually run.

DETECTION DIFFERS FROM THE CLAUDE VERSION, because the harnesses differ:

  * Claude Code has a first-class `Skill` tool, so "simplify ran" has a real execution
    signature in the transcript. Codex has NO skill-invocation tool — skills are injected
    as instructions — so there is nothing to scrape. Layers therefore self-report via
    markers (see gate-marker.py), and the marker must be NEWER than the last code edit.
  * Edit detection is BETTER here: `patch_apply_end` carries success plus a `changes`
    dict keyed by absolute path, so we know which files changed and whether it landed.

DESIGN RULE THAT DRIVES EVERY TRADE-OFF HERE: a false NEGATIVE (gate stays silent when a
layer was skipped) is invisible and defeats the entire purpose — it is indistinguishable
from a pass. A false POSITIVE merely nags. So when detection is uncertain, err toward
firing. Every "silently exits 0" path below is therefore either provably safe or has a
debug breadcrumb (set CODEX_SHIP_LOOP_GATE_DEBUG=1 to print WHY it stayed silent, to
stderr — stdout is reserved for the block JSON).

SIBLING — KEEP CONCEPTUALLY IN SYNC:
    ~/.claude/scripts/ship-loop-gate-reminder.py   (the Claude Code implementation)
The duplication between the two is DELIBERATE. Sharing a module would make ~/.codex depend
on ~/.claude: uninstalling Claude Code would then crash a hook whose one hard rule is that
it must never disrupt a turn. Two small self-contained scripts beat a cross-tool import.
The cost is drift, so when you change gate policy, open both files. Known deliberate
divergences: (1) .sh/.bash/.zsh count as CODE here; (2) no Codex-review leg, because here
Codex is the AUTHOR and a Codex review of it would be a self-review.

Scope is per-slice: the window resets at every SUCCESSFUL `git commit`. Any parse/IO
problem exits silently (0). Honors stop_hook_active so it never loops.

Known limits (by design, erring toward silence): VERIFY and RUNTIME SMOKE are shell/MCP
work with no clean signature, so they are never blocked on. INDEPENDENT REVIEW is
reported-if-absent but non-blocking (Claude can legitimately be down). Only SIMPLIFY and
STRUCTURE block, because they are always-available skills with no alternate path.
"""
import json
import os
import re
import sys
import subprocess
from datetime import datetime, timezone

# NOTE — DIVERGES from the Claude sibling ON PURPOSE: .sh/.bash/.zsh are NOT here.
# The sibling classes shell scripts as docs; that is wrong for this stack, where the gate's
# own executables (claude-review.sh, check-deps.sh) are shell. An .sh-only slice changes
# real behaviour and must trip the gate. Executable == code.
#
# Extension-less files (Makefile, Dockerfile, and dotfiles like .gitignore/.env) are handled
# by is_code(), NOT by this set: splitext('.gitignore') yields ext '' — putting '.gitignore'
# here would be dead code that never matches. See is_code().
DOC_EXT = {
    ".md", ".markdown", ".mdx", ".json", ".jsonl", ".txt", ".yml", ".yaml",
    ".toml", ".lock", ".ini", ".cfg", ".conf", ".csv", ".log", ".rst",
}
# Extension-less basenames that are configuration/docs, not code. Anything else without an
# extension (Makefile, Dockerfile) is treated as code — deliberately, erring toward firing.
DOC_BASENAMES = {
    ".gitignore", ".gitattributes", ".env", ".editorconfig", ".dockerignore",
    ".npmrc", ".nvmrc", ".prettierrc", ".eslintrc", ".gitmodules",
    "LICENSE", "LICENCE", "NOTICE", "CODEOWNERS",
}

# `git` must be the FIRST word of a command segment — otherwise `echo "run git commit" >> x`
# or `rg "git commit" docs/` would reset the window and disarm the gate for the slice.
# Case is preserved (never .lower() the command): `git -C /repo commit` is the documented
# cross-repo idiom, and lowercasing turns -C into -c so the pattern silently stops matching.
COMMIT_RE = re.compile(
    r"(?:^|[;&|]\s*|\(\s*|&&\s*|\|\|\s*)git(?:\s+-[cC]\s+\S+)*\s+commit\b"
)
DRY_RUN_RE = re.compile(r"--dry-run\b")
CLAUDE_REVIEW_RE = re.compile(r"claude-review|claude\s+-p\b", re.I)
PATCH_PATH_RE = re.compile(r"^\*\*\* (?:Add|Update|Delete) File: (.+)$", re.M)
# Codex normally edits via apply_patch, but it CAN write through the shell (`cat > x.ts`,
# `tee`, `sed -i`) — which emits no patch event and would leave the gate blind. Excluding
# &-prefixed targets keeps `2>&1` from matching.
SHELL_WRITE_RE = re.compile(r"(?:>>?|\btee\s+(?:-a\s+)?)\s*([^\s;|&<>()'\"]+)")
SED_INPLACE_RE = re.compile(r"\bsed\s+(?:-[^\s]*\s+)*-i[^\s]*\s+")
EXIT_CODE_RE = re.compile(r"Process exited with code (\d+)")
# Tolerates any fractional precision and either Z or a numeric offset. Codex is Rust; chrono
# emits variable-precision fractions, and a format this misses would zero every timestamp and
# silently disable the gate for the whole session.
ISO_RE = re.compile(
    r"(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?"
    r"(Z|[+-]\d{2}:?\d{2})?"
)

BLOCKING_LAYERS = (
    ("simplify", "SIMPLIFY (the `simplify` skill)"),
    ("structure", "STRUCTURE REVIEW (the `structural-code-review` skill)"),
)
SIGNAL_CLAUDE_REVIEW = "claude-review"
STATE = os.path.join(os.environ.get("CODEX_HOME", os.path.expanduser("~/.codex")),
                     ".ship-loop-gate", "markers.json")
DEBUG = os.environ.get("CODEX_SHIP_LOOP_GATE_DEBUG") == "1"


def dbg(msg):
    """Explain a silent exit. stderr only — stdout is the block-JSON channel."""
    if DEBUG:
        sys.stderr.write("[ship-loop-gate] %s\n" % msg)


def ts_of(entry):
    """Rollout timestamp -> true epoch seconds. Assumes UTC when no offset is present.

    The UTC handling is load-bearing. A naive datetime's .timestamp() assumes LOCAL time,
    which silently shifts every edit by the machine's UTC offset (e.g. -3h at UTC+0300).
    Markers use time.time() (true epoch), so the two would sit on different time bases and
    the gate would UNDER-fire: a marker written hours before an edit would still count as
    after it. Verified: that exact bug accepted a stale marker in testing.
    """
    raw = entry.get("timestamp")
    if not isinstance(raw, str):
        return 0.0
    m = ISO_RE.match(raw.strip())
    if not m:
        dbg("unparsed timestamp %r — treating as 0" % raw)
        return 0.0
    y, mo, d, h, mi, s, frac, off = m.groups()
    micro = int((frac or "0")[:6].ljust(6, "0"))
    try:
        dt = datetime(int(y), int(mo), int(d), int(h), int(mi), int(s), micro,
                      tzinfo=timezone.utc)
    except Exception:
        return 0.0
    if off and off != "Z":
        sign = 1 if off[0] == "+" else -1
        oh, om = off[1:].replace(":", "")[:2], off[1:].replace(":", "")[2:4]
        dt = dt.timestamp() - sign * (int(oh) * 3600 + int(om or 0) * 60)
        return dt
    return dt.timestamp()


def is_code(path):
    base = os.path.basename(str(path))
    if base in DOC_BASENAMES:
        return False
    ext = os.path.splitext(base)[1].lower()
    if not ext:
        # Makefile, Dockerfile, and unknown dotfiles: no extension. Err toward code.
        return True
    return ext not in DOC_EXT


_root_cache = {}


def _nearest_existing_dir(path):
    """Walk up to the first directory that exists.

    `git -C <dir>` needs a real directory. An edited path may not exist on disk at all —
    most obviously when the patch DELETED it, but also for a freshly-removed subtree. Only
    checking one level up leaves `git -C` failing, and the fallback would then key markers
    by a non-root path that gate-marker.py can never write, blocking the slice forever with
    no way to clear it.
    """
    d = path if os.path.isdir(path) else os.path.dirname(os.path.abspath(path))
    while d and not os.path.isdir(d):
        parent = os.path.dirname(d)
        if parent == d:
            break
        d = parent
    return d or os.path.sep


def repo_root(start):
    key = _nearest_existing_dir(os.path.abspath(str(start)))
    if key in _root_cache:
        return _root_cache[key]
    # realpath BOTH branches: gate-marker.py keys markers off git's own output, and on macOS
    # /tmp is a symlink to /private/tmp — an unresolved fallback would never match a marker.
    root = os.path.realpath(key)
    try:
        out = subprocess.run(["git", "-C", key, "rev-parse", "--show-toplevel"],
                             capture_output=True, text=True, timeout=10)
        if out.returncode == 0 and out.stdout.strip():
            root = os.path.realpath(out.stdout.strip())
    except Exception:
        pass
    _root_cache[key] = root
    return root


def load_markers(root):
    try:
        with open(STATE) as f:
            data = json.load(f)
    except Exception:
        return {}
    # markers.json is keyed by realpath'd root; tolerate either form.
    m = data.get(root) or data.get(os.path.realpath(root)) or {}
    if not isinstance(m, dict):
        return {}
    return {k: float(v) for k, v in m.items() if isinstance(v, (int, float))}


class Window:
    """What the CURRENT slice did. Resets wholesale at each SUCCESSFUL git commit.

    Edits are attributed to the repo that OWNS the edited file, not to the session's cwd.
    Cross-repo fan-out (`-C` into backend + frontend) is an encouraged workflow, and keying
    everything off cwd breaks it both ways: FE work blocked by a missing BE marker, or —
    worse — FE edits silently cleared by a stale BE marker.
    """

    def __init__(self):
        self.reset()

    def reset(self):
        self.edits = {}      # repo root -> latest code-edit epoch
        self.signals = set()

    def note_edit(self, path, when):
        if not is_code(path):
            return
        self.edits[repo_root(path)] = max(self.edits.get(repo_root(path), 0.0), when)

    @property
    def edited_code(self):
        return any(ts > 0 for ts in self.edits.values())


def _command_of(payload):
    """exec_command arguments are a JSON string keyed `cmd` (NOT `command`)."""
    a = payload.get("arguments")
    if isinstance(a, str):
        try:
            a = json.loads(a)
        except Exception:
            return a
    if isinstance(a, dict):
        return str(a.get("cmd") or a.get("command") or "")
    if isinstance(payload.get("input"), str):
        return payload["input"]
    return ""


def _patch_text(payload):
    """apply_patch arrives as custom_tool_call{input:<text>} or function_call{arguments:<json>}."""
    blob = payload.get("input")
    if isinstance(blob, str):
        return blob
    a = payload.get("arguments")
    if isinstance(a, str):
        try:
            a = json.loads(a)   # the fallback's whole reason to exist; must decode
        except Exception:
            return a
    if isinstance(a, dict):
        for k in ("input", "patch", "content"):
            if isinstance(a.get(k), str):
                return a[k]
    return ""


def parse_rollout(path):
    """Read a Codex session rollout -> Window for the current slice.

    The ONLY function coupled to Codex's rollout format. When that format changes, this is
    the one place to edit — policy and wording live elsewhere on purpose.
    """
    win = Window()
    pending_commit = {}   # call_id -> True, awaiting its exit code
    try:
        f = open(path, "r", errors="ignore")
    except Exception:
        dbg("cannot open transcript %s" % path)
        return win

    with f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                ent = json.loads(line)
            except Exception:
                continue
            p = ent.get("payload")
            if not isinstance(p, dict):
                continue

            ptype, name, when = p.get("type"), p.get("name"), ts_of(ent)

            if ptype == "patch_apply_end":
                if p.get("success") is False:
                    continue
                changes = p.get("changes")
                if isinstance(changes, dict):
                    for path_ in changes:
                        win.note_edit(path_, when)

            elif name == "apply_patch":
                for path_ in PATCH_PATH_RE.findall(_patch_text(p)):
                    win.note_edit(path_.strip(), when)

            elif name == "exec_command":
                cmd = _command_of(p)
                if CLAUDE_REVIEW_RE.search(cmd):
                    win.signals.add(SIGNAL_CLAUDE_REVIEW)
                # Shell-written code counts; apply_patch is not Codex's only way to write.
                if not COMMIT_RE.search(cmd):
                    for target in SHELL_WRITE_RE.findall(cmd):
                        win.note_edit(target, when)
                    if SED_INPLACE_RE.search(cmd):
                        for tok in cmd.split():
                            if is_code(tok) and os.path.splitext(tok)[1]:
                                win.note_edit(tok, when)
                # A commit only closes the slice once it SUCCEEDS. A failed commit (pre-commit
                # hook, nothing staged) is precisely when the slice is NOT done.
                elif not DRY_RUN_RE.search(cmd):
                    cid = p.get("call_id")
                    if cid:
                        pending_commit[cid] = True
                    else:
                        win.reset()   # no call_id to correlate; old behaviour

            elif ptype == "function_call_output":
                cid = p.get("call_id")
                if cid in pending_commit:
                    del pending_commit[cid]
                    m = EXIT_CODE_RE.search(str(p.get("output") or ""))
                    if m and m.group(1) == "0":
                        win.reset()   # slice closed -> next window starts fresh
                    else:
                        dbg("git commit did not succeed; window NOT reset")
    return win


def evaluate(win, markers_by_root):
    """-> {root: (blocking, stale)} for every repo with code edits and a missing layer."""
    out = {}
    for root, edit_ts in win.edits.items():
        if edit_ts <= 0:
            continue
        markers = markers_by_root.get(root, {})
        blocking = [label for key, label in BLOCKING_LAYERS
                    if markers.get(key, 0) < edit_ts]
        stale = [key for key, _ in BLOCKING_LAYERS
                 if 0 < markers.get(key, 0) < edit_ts]
        if blocking:
            out[root] = (blocking, stale)
    return out


def build_reason(win, findings):
    multi = len(findings) > 1
    parts = ["Ship-loop gate reminder: this slice edited code but MANDATORY gate layers "
             "show no sign of having run"]
    parts.append(" in %d repos.\n" % len(findings) if multi else ".\n")
    for root, (blocking, stale) in sorted(findings.items()):
        parts.append("- %s: %s\n" % (root, "; ".join(blocking)))
        if stale:
            parts.append("  (%s ran EARLIER but you edited code after — a layer only counts "
                         "if it ran after the last edit, so it must run again.)\n"
                         % ", ".join(stale))
    parts.append(
        "These are the most-skipped layers and are NOT covered by the review layer — "
        "`simplify` actually applies cleanups; `structural-code-review` judges "
        "architecture/boundaries. Both run EVERY slice. "
    )
    if SIGNAL_CLAUDE_REVIEW not in win.signals:
        parts.append(
            "Also not detected: INDEPENDENT REVIEW via the `claude-review` skill. You wrote "
            "this code, so a Codex review of it is a SELF-review — without Claude this slice "
            "has had zero cross-model review. Run it unless Claude is genuinely unavailable, "
            "in which case say so and record it as a residual risk. "
        )
    parts.append(
        "Before ending: run the missing layer(s) for the repo(s) above, record each with "
        "`python3 ~/.codex/hooks/gate-marker.py <simplify|structure> --repo <repo>`, then "
        "re-VERIFY and COMMIT — or state explicitly why a layer is out of scope "
        "(trivial/docs-only change). Do NOT write a marker for a layer you did not run. The "
        "gate runs once per SLICE; a slice is not done until it is green."
    )
    return "".join(parts)


def main():
    try:
        data = json.loads(sys.stdin.read())
    except Exception:
        dbg("stdin was not JSON")
        return 0
    if data.get("stop_hook_active"):
        return 0

    tp = data.get("transcript_path")
    if not tp or not os.path.isfile(tp):
        dbg("no usable transcript_path (%r)" % tp)
        return 0

    win = parse_rollout(tp)
    if not win.edited_code:
        dbg("no code edits detected in this window -> silent")
        return 0

    markers_by_root = {root: load_markers(root) for root in win.edits}
    findings = evaluate(win, markers_by_root)
    if not findings:
        dbg("all layers have fresh markers -> silent")
        return 0

    print(json.dumps({"decision": "block", "reason": build_reason(win, findings)}))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        dbg("crashed: %r" % e)
        sys.exit(0)
