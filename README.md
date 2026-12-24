# cc-resume-memo

A Claude Code plugin that writes the working state which exists only in the conversation to a per-session YAML memo, so a fresh session can continue from the file alone.

`/compact` summarizes a conversation and `/clear` discards it. How a decision was reached, what was investigated and what failed can be lost or distorted either way. The `resume-memo` skill saves that state to a file before you run either one, and a session that reads the file can pick the work up again.

## What goes into a memo

- Decisions and the reasons for them ("why B and not A"), and approaches that were tried and failed.
- Observations (commands run, their output) as separate items from the inferences drawn from them. Each inference carries a `basis`, and an inference from a single observation is marked `unverified`.
- Open questions, the user's standing instructions, and numbered next steps.
- Not file contents, diffs, or secrets. Those can be recovered from disk or git, or should not be written at all.

```yaml
task: fix csv export
created: 2026-11-13 10:00
status: open
cwd: /work/myapp
branch: fix/csv-export
head: 1a2b3c4
goal: Fix the CSV export that drops the last row
decisions:
  - what: stream the rows instead of building the whole file in memory
    why: the failing export is 2 GB
    rejected: raising the memory limit
observations:
  - fact: export of 10 rows returns 9 rows
    inference: off-by-one in the batch loop
    basis: unverified
next:
  - add a failing test for the 10-row case
  - fix the batch loop in app/exports/csv.rb:42
```

## Install

```
/plugin marketplace add sai-kaneko-31/cc-resume-memo
/plugin install resume-memo@cc-resume-memo
```

## Use

Ask in plain words ("save the session state before I compact"), or run the skill directly with `/resume-memo:resume-memo`. Claude writes the memo, checks it, and tells you the path and a sentence to paste into the next session:

```
Read <full path> and resume the work
```

The skill does not run when you are only talking about compaction. It runs when you announce `/compact` or `/clear`, or ask to save or hand off the session.

Memos are written to `~/.claude/resume-memos/<YYYYMMDD-HHMM>-<project>-<task-slug>.yml`. Set `RESUME_MEMO_DIR` to use another directory. The hooks read the same variable.

## Known issues

The skill keeps a log of the failures that happened in a session, so that a later session can avoid them. It is separate from the memos: a memo is the state of one session, an entry is what to do differently next time.

- One file per failure: `<slug>.md` in one directory. A file has a one-line `rule:`, a `case:` and a `prevention:`, plus `count`, `first_seen` and `last_seen`. A repeat of the same cause adds to the count and appends a `recurrence:` line instead of creating a second file.
- The directory is `known-issues/` inside the memo directory (`~/.claude/resume-memos/known-issues` by default). Set `RESUME_MEMO_ISSUES_DIR` to use another one, for example a directory you already fill by hand. A leading `~/` is expanded; `~name/` is refused with exit 64, and so is `~` while HOME is empty, so write the full path. `scripts/known-issue.sh dir` prints the directory in use.
- The skill records failures of the whole session when you announce `/compact` or `/clear` or ask it to save, and also when you ask it to record known issues without a memo. When it resumes from a memo that turns out to have misled it, it records that too. It records a failure that has a general cause and that one step would prevent. It skips a bug fix that the commit history shows, anything that belongs to one session only, and a slip with no general cause, such as a mistyped path.
- Before it records, the skill runs `scripts/known-issue.sh search <words>`, which prints the lines that contain one of the words, ignoring the case of ASCII letters, from the `.md` files in the directory and its subdirectories, up to 20 lines. It does not read a symbolic link inside the directory or a file that contains a NUL byte, such as a note in UTF-16. A cause that is already written down is counted on its entry, or, if it is in a note you wrote by hand, left alone and reported to you.
- Only regular files whose first line starts with `rule: ` are entries. A symbolic link is not one. Other files in the directory, such as notes you wrote by hand, are never listed, counted or changed.
- Before writing a memo, and before relying on one in a restore, the skill runs `scripts/known-issue.sh list`. It prints one line per entry, the most repeated first, at most 20 entries and then a `(+N more ...)` line, and nothing when there are no entries. To read the rule lines in another session, run `rg -U -H --no-heading --no-ignore --max-depth 1 --glob '*.md' --glob '!.*' '\Arule: [^\n]*' <directory>`. The `\A` anchors the pattern to the first line of a file, so a `rule: ` line in the middle of a note written by hand is not shown. Given the directory rather than `*.md`, rg does not follow a symbolic link inside it, so a link is not shown either, and `--glob '!.*'` leaves out hidden files, which `list` does not show.
- Entries are scanned for secret-like text before they are written, with the same patterns as the memo check. It is a safety net, not a guarantee. When an entry has been moved into your `CLAUDE.md` or into the skill's text, delete its file.

## The archive

A restore reads the whole memo, so finished items would cost tokens in every restore. Finished work goes to a second file that a restore does not read by default: `~/.claude/resume-memos/done/<same file name>`. That is the `done` steps, and the decisions and observations that belong to them. A memo then holds only what is needed to continue. That is what is in progress, what is next, the open questions, and the decisions and observations that those items still depend on.

- The `done/` directory is not matched by the pattern the hooks and the restore command use, so an archive is never listed as a memo.
- Each update moves what has just been finished into the archive. A superseded item is replaced in place, not kept under "Older note".
- The SessionStart hook prints the path of a memo's archive when one exists. The skill opens it only when you ask what was done, when a next step points at finished work, or before it adds items to it.
- A memo written before the archive existed keeps `done:` inline and restores as before. `check-memo.sh` prints a `Note:` for an open memo that still has `done` items, so they are moved when the memo is next updated.

## Hooks

- `SessionStart` with the `compact` matcher: after a compaction, prints the head (task, created, cwd, branch, head, goal) of the newest three open memos of the current project. Claude can then read the one that matches. A memo that has an archive also gets an `archive:` line with its path.
- `PreCompact`: prints instructions for the compaction summary, and the path of the newest open memo. The Claude Code hooks reference says a PreCompact hook's stdout is used as instructions for the summary. This plugin's effect on summaries has not been measured.

## The check script

`scripts/check-memo.sh <memo>` runs after a memo is written.

- It loads the YAML, and reports list items that YAML read as something other than text (a plain item containing `: ` becomes a mapping, and a bare `yes` becomes a boolean). The load succeeds in both cases, so only this check catches them.
- It scans for secret-like text (private key headers, GitHub, Slack and AWS keys, URLs with credentials, bearer tokens, `key=value` assignments) and names the pattern and the line, not the value. It is a safety net, not a guarantee.
- Exit codes: 0 ok, 1 YAML problem, 2 secret-like text, 3 YAML not checked because neither ruby nor python3 with PyYAML is installed.
- `--secrets-only <file>` scans any text file for secret-like text and does not load it as YAML (exit 0, 2 for secret-like text, or 64 when the file is missing). `known-issue.sh` uses it on the entries it writes.
- A `Note:` line never changes the exit code. An open memo that still has `done` items gets one.
- It names what a rewrite lost. A memo that passes the check is copied to `.last-check/` next to it, and the next passing check prints one `Note:` that names, by key and line, the items of that copy that are in neither the memo nor its archive. The items of `decisions`, `observations`, `failed`, `open_questions` and `user_instructions` are compared one by one. Any other key is named only when the whole key is gone, because steps, references and the goal change with the work. An item counts as still there when at least half of its 4-character pieces are in one item of the memo or the archive. So one changed word in a long item is not reported. An item that was shortened to less than half is, and so is one with small changes spread all over it, even when most of its characters are the same. The copy that still has the lost items stays as `.last-check/<memo file name>.before` until the next loss.
- The copies hold the same text as the memo and stay on your machine. A memo with secret-like text is not copied. The copies of a finished memo (`status: done`) are deleted at its last check, except a `.before` copy which that check has just made, and the copies of a deleted memo are deleted the next time any memo in that directory passes the check. You can delete `.last-check/` at any time: the next check then has nothing to compare with.
- When the YAML check fails (exit 1), a line scan prints `Hint: line N: ...` for each plain value with a `: ` or a ` #` in the middle. The parser stops at its first error, so one run shows most of the problem values.
- The scan also hints a plain list item that starts with `label: ` under `done`, `in_progress`, `next`, `open_questions`, `commands` or `user_instructions`.
- `--fix <memo>` single-quotes the values that scan reports, then checks again. It keeps the result only when the check passes; otherwise it puts the file back as it was and prints `Fix: not applied`. A value that goes on over a second line is left as it was. A reported header value (`task`, `status`, `created`, `cwd`, `branch`, `head`) is never rewritten: nothing is changed and the output names the lines. These are one-line values that are read line by line, and quoting could turn a trailing ` #` comment into part of the value. Their hints tell the writer to reword the value, not to use a `|` block scalar. A ` #` in a value that was quoted becomes part of the text, and the output says so. With no YAML runtime nothing is changed.
- A line `Hint: clock times at lines ... (now: ...)` appears when the file has a time of day (`HH:MM`). It shows the current time next to those lines, so a time that was written from a guess can be spotted. The exit code does not change.
- A hint gives the line number and the form, not the text of the line. It never changes the exit code. The scan skips block scalars, quoted values, quoted keys and a line that continues a wrapped value, and it cannot see a wrong indent.
- `RESUME_MEMO_HINTS=always` runs the line scan also when the YAML check passes or was not run, to look for false positives.
- It also checks an archive file (no header keys, no `status`).

## Requirements

- bash. Native Windows is not supported (WSL should work; it has not been tried).
- git with `rev-parse --path-format=absolute` for worktree-aware project names (tested with git 2.56.0). If that command fails, the scripts use the directory name as the project name; this fallback is not covered by the tests.
- For the YAML check: ruby, or python3 with PyYAML. Without either, the check still scans for secrets and the closing message says the YAML was not checked.

## Tests

```bash
bash tests/run.sh
shellcheck --severity=warning scripts/*.sh tests/*.sh
claude plugin validate .
```

The suite ran against Ruby 2.6.10 (the macOS system Ruby) and Python with PyYAML 6.0.3. A path whose runtime is missing is reported as `SKIP` and is untested.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT. See [LICENSE](LICENSE).
