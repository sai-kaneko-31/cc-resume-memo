# Fixing exit 1 of the memo check

Moved here verbatim from "Check after writing" in SKILL.md. Read it when `check-memo.sh` exits 1.

`--fix` has already single-quoted the plain values that the line scan reported, when that made the check pass. A ` #` inside a value it quoted is now part of the text, not a comment: delete it by hand if it was meant as a comment. Exit 1 after `--fix` means one of two things. The output says `Fix: not applied`: quoting did not make the check pass (for example a value goes on over a second line, or the memo has another error), or a reported line holds a header value, and then nothing in the memo was changed, not even the other reported lines. Or the failure is not one that the scan reports (a list item that is a boolean, a wrong indent). Fix these by hand, using the list below.

A header value (`task`, `status`, `created`, `cwd`, `branch`, `head`) is a one-line value that is read line by line: `grep '^status: open'` finds the open memos, and the session-start hook prints the line. Quoting could turn a trailing ` #` comment into part of the value, so `--fix` leaves it to you. Reword it so that it has no `: ` and no ` #`, and do not write it as a `|` block scalar: the line would no longer hold the value. This overrides the `|` advice in the list below.

Fixing exit 1:

- A syntax error points at a line. The value on it contains `: `, or starts with a symbol. Rewrite that value as a `|` block scalar and run the check again. Only the first error is reported, so repeat until the exit code is 0.
- "is Hash, not a string" means a plain list item contained `: `, so YAML read it as a mapping instead of text. The load still succeeds, but the next session would misread the item. Rewrite the item starting with `- |`. When an item has to contain `: `, write it as `- |` from the start.
- Change only the value when fixing. A replacement that touches the key's `:` breaks keys such as `why:`.
- "read as a comment" means a plain value contained ` #` (for example `see issue #123`), so YAML dropped the rest of the line. The load succeeds, so only this check reports it. Rewrite the value as a `|` block scalar.
- A leading `&x` or `!x` in a plain value is also dropped without an error, and the check does not detect it. Write such values as `|` block scalars from the start.
