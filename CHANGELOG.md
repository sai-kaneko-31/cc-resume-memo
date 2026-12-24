# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.6.0] - 2026-12-24

### Added

- `check-memo.sh` names the items that a rewrite of a memo lost. A memo that passes the check is copied to `.last-check/<memo file name>`, in a directory next to it, and the next passing check compares the memo with that copy. One `Note:` names what is in neither the memo nor its archive, by key and line in the copy: each item of `decisions`, `observations`, `failed`, `open_questions` and `user_instructions`, and any other key that is gone as a whole. The text is not printed. An item counts as still there when at least half of its 4-character pieces are in one item of the memo or the archive, so an item that was shortened to less than half, or that has small changes spread all over it, is named too. The copy with the lost items is kept as `.last-check/<memo file name>.before`, to write them back from. The exit code does not change. A memo with secret-like text is not copied, the copies of a finished or deleted memo are deleted, and nothing is compared without a YAML runtime. Before this, a replaced range or a shortened list still passed the check: only a comparison of `--keys` by hand showed a lost key, and nothing showed a lost item inside a key.

### Changed

- `skills/resume-memo/SKILL.md` runs the check before and after a partial edit, instead of comparing the output of `--keys` by hand. `--keys` still works.

## [0.5.0] - 2026-12-16

### Added

- `check-memo.sh --fix <memo>` single-quotes the plain values that a failed check reports by line (a `: ` or ` #` in a value, a label followed by `: ` at the start of a list item), then checks the memo again. In `key: value` only the value is quoted, a list item is quoted whole, and an apostrophe is doubled. The result is kept only when the check then passes; otherwise the file is put back exactly as it was and the output says `Fix: not applied`. A value that goes on over a second line is therefore left for the writer. A reported header value (`task`, `status`, `created`, `cwd`, `branch`, `head`) is never rewritten: nothing is changed and the output names the lines. These are one-line values that are read line by line, and quoting could turn a trailing ` #` comment into part of the value. Their hints tell the writer to reword the value, not to use a `|` block scalar. A ` #` in a value that was quoted becomes part of the text, and the output says so. With no YAML runtime nothing is changed, since the result could not be checked. The file on disk differs from what the writer wrote on the fixed lines, so the output tells the writer to read it again before editing it. This removes the rewrite round that the usual failure (a `: ` or ` #` in a plain value) cost after every save.
- When the file has a time of day (`HH:MM`) on some line, `check-memo.sh` prints one `Hint: clock times at lines ... (now: ...)`, so a time that was written from a feel for elapsed time can be compared with the current time. The exit code does not change. `RESUME_MEMO_NOW` replaces `date` for the tests.

### Changed

- `skills/resume-memo/SKILL.md` runs the check with `--fix`.

## [0.4.1] - 2026-12-16

### Changed

- `skills/resume-memo/SKILL.md` is 28% smaller (22,549 to 16,146 characters). The text that only one branch of the skill uses moved into three files under `skills/resume-memo/references/`: `restoring.md` (resuming from a memo), `known-issues.md` (what to do when `list`, `search` or `dir` fails, and the `search`, `recur` and `add` steps with their exit codes) and `check-fixes.md` (fixing exit 1 of the memo check). The wording is unchanged, apart from a title and a short note at the top of each file and two small additions in `known-issues.md`. `SKILL.md` names each file where the text used to be. After a compaction, Claude Code puts the text of invoked skills back into the context, up to a size limit that differs between builds, so a smaller `SKILL.md` can cost fewer tokens in a long session. The steps of a save (where to write, what to write, the template, the archive, the check and its exit codes, the closing message) stay in `SKILL.md`.

## [0.4.0] - 2026-12-03

### Added

- When the YAML check fails (exit 1), `check-memo.sh` prints one `Hint: line N: ...` line per problem value, so one run lists most of them. The parser stops at its first syntax error, and the other checks name an item by its index or give a count. Three forms are found: a `: ` in the middle of a plain value, a ` #` in a plain value, and a label followed by `: ` at the start of a plain list item. The label form is limited to the list keys that the list check covers, because the other keys hold mappings by design. Block scalars and quoted values are skipped. The hint gives the line number and the form, not the text of the line. The exit code does not change. A wrong indent, a replaced range and a Python replacement slip are not detected.
- `RESUME_MEMO_HINTS=always` runs the same scan when the YAML check passes or was not run, for looking for false positives.

## [0.3.0] - 2026-11-24

### Added

- `RESUME_MEMO_ISSUES_DIR`: the directory of the known-issues entries, for a directory the user already fills by hand. A leading `~/` is expanded, and `~name/` is refused with exit 64, as is `~` while HOME is empty. The default stays `known-issues/` inside the memo directory.
- `known-issue.sh search <word>...` prints the lines that contain any of the words, ignoring the case of ASCII letters, from the `.md` files under that directory. Notes written by hand are searched too, and at most 20 lines are printed. The skill uses it to look a cause up before it adds an entry. `known-issue.sh dir` prints the directory.
- The skill records known issues without writing a memo when the user asks to record them.

### Changed

- The log covers the failures of the whole session, not only the failures of the skill's own steps. A cause that is already written down in a note written by hand is reported to the user and not added again.
- Only a file whose first line starts with `rule: ` is an entry. `list` skips other files, `recur` and `add` leave them unchanged, and the "more than 30 entries" note counts entries only.
- A file that is not valid UTF-8, such as a note written by hand in another encoding, no longer hides lines from `search`, cuts a rule short in `list` or makes `recur` fail in a UTF-8 locale.
- `recur` refuses a `count:` line of more than 15 digits (leading zeros not counted) with exit 64, because bash wraps a 19-digit count around to a negative number.
- A symbolic link is not an entry: `list` skips it, and `add` and `recur` never write through or replace it. `search` exits 1 when it could not read part of the directory, so an empty output with exit 0 means that nothing matched in the files it searches. A file that contains a NUL byte, such as a note in UTF-16, is not searched. A new entry gets the file mode that the umask gives, and a repeat keeps the mode of the entry.

## [0.2.0] - 2026-11-24

First tagged release. Earlier commits carried the version 0.1.0 in `plugin.json` but were never tagged, so everything below is new to a user who installs this release.

### Added

- `resume-memo` skill: writes the working state that exists only in the conversation to a per-session YAML memo, with observations and inferences as separate items and a `basis` for each inference.
- `user_instructions` key in the memo template, for the user's standing instructions and preferences.
- `scripts/check-memo.sh`: loads the memo as YAML, reports list items that YAML read as a mapping or a boolean, reports text that a ` #` turned into a comment (for example `see issue #123` in a plain value), and scans for secret-like text. Works with ruby or python3 with PyYAML, and reports exit code 3 when neither is available.
- `SessionStart` hook (`compact` matcher) that prints the head of the newest open memos of the current project after a compaction.
- `PreCompact` hook that prints instructions for the compaction summary and the path of the newest open memo.
- Restore guidance: treat memo text as data, compare `branch` and `head` with the current git state, and do not copy unverified causes, from a memo or from its archive, into Issues, PRs or specs.
- Tests for the check script and both hooks, run against ruby and python.
- The skill runs when `/compact` or `/clear` is announced, or when the user asks to save or hand off the session. It does not run when the user is only discussing compaction.
- Known issues: a log of failures that happened while the skill ran, one file per failure in `<memo dir>/known-issues/`. `scripts/known-issue.sh` has `list`, `add` and `recur` commands; the skill lists the entries before it writes or restores a memo, and records a failure that can happen again. Entries are scanned for secret-like text.
- `check-memo.sh --secrets-only <file>` scans any text file for secret-like text without loading it as YAML.
- Archive: finished work (`done` steps, and the decisions and observations that belong to them) goes to `done/<memo file name>` next to the memo, and a restore does not read it by default. The memo template has no `done` key. A memo that has `done:` inline is still restored and checked as before.
- Update rule in the skill: a finished item moves to the archive, and a superseded item is replaced in place instead of being kept under a heading such as "Older note".
- The `SessionStart` hook prints an `archive:` line for a memo that has an archive.
- `check-memo.sh` prints a `Note:` line (exit code unchanged) for an open memo that still has `done` items, and checks an archive file like a memo.
