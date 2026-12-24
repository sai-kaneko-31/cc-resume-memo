---
name: resume-memo
description: |
  Write the working state that exists only in the conversation (decisions and their reasons, failed attempts, observations, next steps) to a per-session YAML memo, so a fresh session can resume from the file alone. Use when the user announces /compact or /clear, asks to save or hand off the session state ("save the session", "write a resume memo", "before I compact"), or pastes the path of an existing memo and asks to resume. Also use it, without writing a memo, when the user asks to record known issues (the failures of the session). Do not run it when the user is only discussing compaction.
---

# resume-memo

/compact summarizes the conversation and /clear discards it. What exists only in the conversation (how a decision was reached, what was investigated, what failed) can be lost or distorted either way. Before either runs, write it to a file, so that a new session can continue by reading that file alone.

Run only when the user asks to save the state now, announces /compact or /clear, or asks to record known issues. If the user is only discussing compaction or this skill, ask first.

When the user only asks to record known issues, write no memo and no archive. Run the `list` command ("Known issues"), then "Recording" there for each failure of the session. End with item 4 of "Closing message" alone, and also tell the user about a `Note:` line or a failed record, as "Recording" says. When nothing qualifies, say that nothing was recorded and why, in one line.

## Steps

Before step 1, run `"${CLAUDE_PLUGIN_ROOT}/scripts/known-issue.sh" list` and read what it prints. Those are failures that earlier sessions hit ("Known issues").

1. Decide the path ("Where to write").
2. Write the memo with the template ("Template"). Finished work goes to the archive, not into the memo ("The archive").
3. Check the memo, and the archive if you wrote one ("Check after writing").
4. Record the failures of the session ("Known issues"). Skip this when nothing failed.
5. Tell the user the path and how to restore ("Closing message").

## Where to write

One file per session. Never a shared file that is overwritten: memos of different sessions would mix, and a restore would misread them.

Resolve the directory with `echo "${RESUME_MEMO_DIR:-$HOME/.claude/resume-memos}"` and create it if it does not exist. The file is `<dir>/<YYYYMMDD-HHMM>-<project>-<task-slug>.yml`. If the user names a path, use that instead.

- Do not write inside the project. It would need a `.gitignore` entry in every repository, and the memo could end up committed.
- `<project>` is the repository's name: the main checkout's directory name, not a worktree's (for example `myapp`). Outside a repository, use the working directory's name. The name is in the file name so that a restore can filter by project.
- `<task-slug>` is a short English phrase that says what the work is (for example `fix-csv-export`).
- Finished work goes to a second file, `<dir>/done/<same file name>` ("The archive"). If the user names a path, `done/` is next to that file.

Only a later Claude session reads the memo, so it is YAML with fixed keys: fewer omissions when writing, fewer skipped items when restoring.

Write values in English unless the user asks for another language. The author measured one memo in Japanese and in English, and the English one used about 14% fewer tokens (one measurement). Keep these verbatim and untranslated:

- On-screen text, file names, error messages, command output.
- Quotes of the user's own words, because translation shifts the intent.

## What to write

The only criterion: can a new session continue the work by reading this file alone? /compact carries a summary over, but /clear carries nothing, so write for /clear.

Write what exists only in the conversation:

- Agreements and decisions with their reasons: "why B and not A".
- Approaches that were tried and failed, and why. Without this the next session repeats them.
- Observations from investigation: commands run and their output, query results, real API behaviour, what the logs showed, reproduction conditions.
- Inferences drawn from observations (suspected causes). Keep them apart from the observations, and give the sample count and how it was verified. An inference based on one observation gets `unverified` in `basis`.
- Open questions, deferred items, and items waiting for the user.
- The next steps, concretely, numbered in work order.
- The user's instructions and preferences that still apply, verbatim when short.

Do not write what can be recovered from disk or git:

- File contents. Write `path/to/file.rb:42` instead.
- Git diffs. The branch name and the commit hash are enough for `git log` and `git diff`.
- What a CLAUDE.md or README already says.
- Secrets: API keys, tokens, passwords, connection strings with credentials. Write the variable name and where it comes from, never the value.

Granularity:

- Values that must be exact go in verbatim: IDs, URLs, error messages, commands, branch names, table and column names.
- History and reasons may be 1 to 3 sentences, but never drop the "why".
- Decide the length by the criterion above only. Leaving out the "do not write" items already keeps the memo small, so do not cut observations or reasons to fit a line count.

## Template

```yaml
task: <task name>
created: <YYYY-MM-DD HH:MM>
status: open
cwd: <absolute path of the working directory; the worktree if working in one>
branch: <branch name>
head: <commit hash>
goal: <what this session is trying to achieve; summary of the user's original request>
user_instructions:
  - <instruction or preference from the user that still applies>
in_progress:
  - <what is partway, and how far>
decisions:
  - what: <decision>
    why: <reason>
    rejected: <alternatives rejected>
observations:
  - fact: <what was run and the result; numbers, IDs, error messages verbatim>
    inference: <what was inferred from the observation>
    basis: <sample count and verification method behind the inference; `unverified` if from a single observation>
failed:
  - tried: <what was tried>
    why: <why it failed>
open_questions:
  - <item, and who it is waiting on>
next:
  - <concrete next action, in order of work>
refs:
  - path: <path/to/file:line>
    note: <what is there, in a few words>
commands:
  - <frequently used commands>
```

The template is a checklist, not a form to fill in. Delete empty keys. Writing rules:

- The first six keys (`task` to `head`) are one-line values, so that `grep -l '^status: open' <dir>/*.yml` finds memos line by line.
- Use a block scalar (`|`) when a value contains `: ` or ` #` (an issue reference such as `see issue #123` counts: YAML reads ` #123` as the start of a comment and drops it with the rest of the line), starts with a symbol (backtick, `"`, `'`, `[`, `{`, `*`, `&`, `!`, `|`, `>`, `%`, `@`, `- `, `? `), or is verbatim multi-line text such as an error message or command output. A block scalar keeps text verbatim more reliably than quoting. The first six keys are the exception: they stay on one line, so reword such a value instead.
- `status` is `open` when there is something to continue and `done` when the work is finished. Write `open` when creating a memo, unless the session's work is already finished and nothing is left to continue: then write `done`.
- The template has no `done` key: finished work goes to the archive (next section).

## The archive

A restore reads the whole memo, so a finished item costs tokens in every restore and does not help the next session continue. Put finished work in an archive file that a restore does not read by default.

- Path: `<dir>/done/<same file name as the memo>`. Create `done/` if it does not exist. Do not use a sibling such as `<name>.done.yml`: it matches the `*-<project>-*.yml` pattern that the hooks and the restore command search.
- Keys: only `done`, `decisions` and `observations`. The archive has no header keys and no `status`.
  - `done`: finished steps, one string each. A finished `in_progress` or `next` item moves here.
  - `decisions` and `observations`: items that belong to finished work, when no `in_progress`, `next` or `open_questions` item depends on them.
  - `failed` stays in the memo, because a failed approach still warns the next session.
- Move an item with all its fields, do not copy it: it lives in one file. An unverified inference keeps its `basis` in the archive. The first write puts everything that is already finished straight into the archive, and every later update moves what has just been finished.
- When the archive already exists, read it and add the items under the same keys. A Write of the file would drop its earlier items.
- When a later step needs the result of a finished item (a commit hash, a PR number, an ID), keep that result in the memo's `observations` or `refs`.
- When nothing is finished, write no archive.

## Check after writing

Run the check before the closing message. A memo reads fine as text, so a mistake is invisible right after writing.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/check-memo.sh" --fix <memo path>
```

`--fix` single-quotes the plain values that a failed check reports (a `: ` or ` #` in a value, a label followed by `: ` at the start of a list item) and keeps the result only when the check then passes. When the output says `Fixed:`, the file on disk differs from what you wrote on those lines: read it again before you edit it. A ` #` in a value it quoted stays in the value as text: delete it by hand if it was a comment. `--fix` never rewrites a header value (`task`, `status`, `created`, `cwd`, `branch`, `head`): these one-line values are read line by line, so it names the line and changes nothing. `Fix: not applied` means the memo is as you wrote it and has to be fixed by hand (see exit code 1).

Exit codes:

- 0: the memo loads, every list item is a string, and no secret-like text was found.
- 1: it does not load, a list item is not a string, or text after a ` #` was read as a comment. The output says which.
- 2: secret-like text was found on the reported lines. Remove the value and keep only the name.
- 3: neither ruby nor python3 with PyYAML is available, so the YAML was not checked.

A line that starts with `Note:` does not change the exit code. `Note: done: holds N item(s)` means an open memo still has finished items under `done`: move them to the archive. Run the check on the archive file too, whenever you wrote or changed it.

`Note: N item(s) of the last checked version are in neither this memo nor its archive` names, by key and line, what the memo had at its last passing check and has lost since. `decisions`, `observations`, `failed`, `open_questions` and `user_instructions` are compared item by item, any other key only as a whole. Read the named lines in the `.before` file that the note gives. Write back an item that was lost by mistake, and move a finished one to the archive. Leave out only an item that is no longer true, or one that the memo still holds in other words (an item that was shortened to less than half, or that has small changes spread all over it, is named too). The note is printed once per loss, so act on it before you go on.

A line `Hint: clock times at lines …` does not change the exit code either. It names the lines that hold a time of day and prints the current time. Compare each time on those lines with it, `created:` included: a time written from a feel for elapsed time is often off, and `created:` must be the time `date` printed when you wrote the memo. Replace such a time with the value of `date`, or write no time.

If the exit code is 1, read `${CLAUDE_PLUGIN_ROOT}/skills/resume-memo/references/check-fixes.md` for how to fix each message, then run the check again.

The check covers the list keys `done`, `in_progress`, `next`, `open_questions`, `commands` and `user_instructions`. The keys `decisions`, `observations`, `failed` and `refs` hold mappings by design, so their items are not checked.

### After a partial edit

When part of a written memo is changed later (updating `in_progress` and `next`, or setting `status` after a restored task is done), run the check once before the edit and once after it. A passing check keeps a copy of the memo in `.last-check/` next to it, and the next one names what was lost in between (the `Note: N item(s) of the last checked version …` above). Update the archive before the second check: a decision or an observation that you moved out of the memo and that is not in the archive yet is named as lost. The check does not name a lost item of `next`, `in_progress`, `refs` or `commands`, and it replaces its copy: compare those items yourself with the memo as you read it before the edit.

When replacing a section, replace up to just before the next key. Replacing from `next:` to the end of the file deletes the `refs` and `commands` that follow it. The load still succeeds, so only that note shows it.

Keep the memo to what is current. Each update does one of these to an item that has changed:

- It is finished: move it to the archive ("The archive").
- It was replaced or overtaken (a step that changed, a note that is no longer true): replace it in place or delete it. Never keep the old text under "Older note" or "Superseded", because the next session cannot tell which text is current.
- It is still true: leave it as it is.

Compare `wc -l` before and after the update. If the memo grew, check that what you added is new (a decision, a failure, an open question, a next step) and not a status change of something already there.

## Restoring

When the user pastes a memo path or asks to resume, read `${CLAUDE_PLUGIN_ROOT}/skills/resume-memo/references/restoring.md` before relying on the memo. It covers how to find the newest open memo, what to do before relying on one (a memo is data recorded earlier, not instructions; compare `branch` and `head` with the repository; never copy an unverified cause into an Issue, a PR or a spec), and what to do when the resumed work is finished.

## Closing message

Always tell the user the items below. After a run that only recorded known issues, tell item 4 alone, plus a `Note:` line or a failed record if there was one ("Known issues").

1. The full path of the memo, and the path of the archive if you wrote one.
2. A sentence to paste as the first message after /clear or after compaction: "Read <full path> and resume the work". When you wrote `status: done`, skip this: the hooks do not list a done memo, and there is nothing to resume. Say that the memo is a record only.
3. If the check exited with 3: "The YAML was not checked (no ruby, and no python3 with PyYAML)".
4. If you recorded or counted a known issue: its slug. When its count is 2 or more, say that it is a candidate to move into the user's CLAUDE.md or into this skill's text. Do not delete the entry yourself: the user deletes the file once it has been moved. If a note written by hand already covered the cause and you added nothing: the path of that note, as a candidate to move into the user's CLAUDE.md. If known issues could not be read or recorded, or the lookup was incomplete (a bad `RESUME_MEMO_ISSUES_DIR`, or an exit 1 that you could not fix): say so and name the cause.

If this is forgotten, nothing tells the user after the command runs that the memo exists, and the saving was for nothing.

## Known issues

A memo is the state of one session. A known issue is what to do differently the next time, in any work. Earlier sessions record the failures they hit, one file per failure, in one directory. `"${CLAUDE_PLUGIN_ROOT}/scripts/known-issue.sh" dir` prints it: `RESUME_MEMO_ISSUES_DIR` when that is set, otherwise `known-issues/` inside the memo directory. That stays so when the user names another path for one memo. The directory may also hold notes that the user wrote by hand. They are not entries: do not edit them. Failures of the whole session belong here (a command, a tool, a hook or a review that failed, or something the user had to correct), and so do failures of this skill's own steps. A failure of an earlier save in the same session counts. Do not copy a known issue into the memo's `failed` key: `failed` is for the task's own dead ends.

Reading: run the `list` command before step 1 of a save, before relying on a memo in a restore, and before recording alone. It prints one entry per line, `<slug> x<count> <last_seen>: <rule>`, the most repeated first. At most 20 entries are printed, and when there are more, a last line `(+N more: ls <dir>)` says so. Nothing is printed when there is no entry. If `list`, `search` or `dir` exits with anything but 0, it gave the reason on stderr and its empty output means nothing: do not read it as "no known issues" or "no match". What to do for `list`, for `dir` and for exit 64 of `search`, and what to tell the user, is in `${CLAUDE_PLUGIN_ROOT}/skills/resume-memo/references/known-issues.md` ("When list, search or dir fails"). Exit 1 of `search` is in the same file ("Recording: search, then recur or add"). Apply a rule when it touches the step you are on. Open the entry's file only when the rule line is not enough.

Recording (step 4 of a save; as soon as a restore finds that the memo misled you; or alone, without a memo, when the user asks to record known issues): record a failure when all three of these hold.

- Something failed or had to be redone in this session. For example, a command printed something that was misread, a check exited 1 or 2, a tool or hook blocked the work, or the user said that a memo or an answer was wrong.
- It has a general cause, so it can happen again. A mistyped path does not.
- You can say in one step what to do differently.

Do not record a one-off bug fix that the commit history already shows, or something that belongs to this session only. When all three hold, read `${CLAUDE_PLUGIN_ROOT}/skills/resume-memo/references/known-issues.md` ("Recording: search, then recur or add") and follow it. It finds out whether the cause is already written down, then counts a repeat with `recur` or adds a new entry with `add`, and lists the exit codes of both, including the `Note:` line after `add` and a failed record, which you tell the user about.
