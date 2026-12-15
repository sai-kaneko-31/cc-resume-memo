# Known issues: failures and recording

Moved here from "Known issues" in SKILL.md. Apart from this note, the title and the two headings, the text is as it was, except for two new pieces: the first sentence under "When list, search or dir fails" and the pointer in exit 64 below. "Closing message" is a section of SKILL.md. "All three" below means the three conditions in the "Recording" paragraph of "Known issues" there.

## When list, search or dir fails

`list`, `search` or `dir` exited with something other than 0, and its empty output means nothing.

Exit 1 on `list` is a temporary directory that could not be made (set TMPDIR to a writable directory). Exit 64 is a usage error (`search` without a word, a bad `--max`) or a bad `RESUME_MEMO_ISSUES_DIR` (it starts with `~` and a user name, or with `~` while HOME is empty); the message says which. Fix the command and run it again. You cannot change the user's setting, so when the setting is bad, do without the known issues in this run and tell the user. In a save, say it in item 4 of "Closing message". In a restore, which has no closing message, say it in your first reply, and go on with the work. In a run that only records known issues, stop there, because nothing can be recorded, and say it in item 4.

## Recording: search, then recur or add

When all three hold, find out whether the cause is already written down. Run `"${CLAUDE_PLUGIN_ROOT}/scripts/known-issue.sh" search <word> <word>` with two or three words of the cause. It reads the `.md` files of the directory, subdirectories too, notes written by hand included. A note in another kind of file, or a symbolic link, is not searched. It prints `path:line:text` for each line that contains any of the words, ignoring the case of ASCII letters. After 20 lines it prints `(+N more matching lines)`: search again with a more specific word, because the line you need may be cut off. It exits 0 and prints nothing when no line matches. It exits 1 when it could not read part of the directory: then its matches may be incomplete. Run it once more. If it still exits 1, use the hits it printed, let the bullets below decide (with no hit, you add the entry, although the cause may be in the part that could not be read), and tell the user that the lookup was incomplete (item 4 of "Closing message"). Then take the first of these that applies:

- An entry has the same cause. That is a file in the `list` output, or another file directly in the directory (not in a subdirectory) whose first line starts with `rule: `. `list` stops at 20 entries, and `search` does not say which hit is an entry, so check with `head -n 1 <file>`. The slug is the file name without `.md`. Run `"${CLAUDE_PLUGIN_ROOT}/scripts/known-issue.sh" recur <slug> "<one line: what happened this time>"`. If it exits 5, the file is not an entry: take the next bullet.
- A note written by hand has the same cause: do not add an entry. Tell the user which file, as a candidate to move into their CLAUDE.md.
- Nothing has this cause: run `"${CLAUDE_PLUGIN_ROOT}/scripts/known-issue.sh" add <slug>` with the entry on stdin, in a quoted heredoc (`<<'EOF'`):

```
rule: <one line, at most 200 characters: what to do or avoid>
case: <what happened, with the exact error text or value>
prevention: <the step to do differently>
```

The slug starts with a lowercase letter or digit, then has lowercase letters, digits and hyphens, at most 64 characters in all. An example is `colon-in-plain-item`. The script adds the `count`, `first_seen` and `last_seen` lines. Exit codes of `add` and `recur`:

- 0: done. A line that starts with `Note:` after `add` means there are more than 30 entries. Tell the user, as the line says. Do not delete entries yourself.
- 1: nothing was saved. The message says why: no temporary directory (set TMPDIR to a writable directory), no write access to the entry directory (the one that `dir` prints, which is not always the memo directory), or the secret scan did not run. Fix that and run it again. Do not drop the record without telling the user.
- 2: secret-like text was found and nothing was written. Keep the variable name and drop the value. The scan also refuses a phrase that only looks like an assignment, such as `secret: environment-variable-values`: reword it and run it again.
- 4: `add` found a file with this slug. The message says whether it is an entry, a symbolic link or a note written by hand. For an entry with the same cause, use `recur`. Otherwise choose another slug. The file is not changed.
- 5: `recur` found no entry with this slug. A note written by hand or a symbolic link with that name counts as none, and is not changed.
- 64: usage error. The message says what is wrong, for example a bad `RESUME_MEMO_ISSUES_DIR` (see "When list, search or dir fails" above), a bad slug, a rule or note over 200 characters, a note with a newline, a blank rule or note, an entry without the `rule:` first line, a `case:` line or a `prevention:` line, or an entry that has `count:`, `first_seen:`, `last_seen:` or `recurrence:` lines of its own.
