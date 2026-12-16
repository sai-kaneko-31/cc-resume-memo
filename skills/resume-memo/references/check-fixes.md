# Fixing exit 1 of the memo check

Moved here verbatim from "Check after writing" in SKILL.md. Read it when `check-memo.sh` exits 1.

`--fix` has already single-quoted the plain values that the line scan reported, when that made the check pass. A ` #` inside a value it quoted is now part of the text, not a comment: delete it by hand if it was meant as a comment. Exit 1 after `--fix` means one of three things. The output says `Fix: not applied` because a value goes on over a second line. The output says `Fix: not applied` and names a line that holds a header value (`status`, `created`, `cwd`, `branch` or `head`): nothing in the memo was changed, not even the other reported lines. Or the failure is not one that the scan reports (a list item that is a boolean, a wrong indent). Fix these by hand, using the list below. For a header value do not use a `|` block scalar: `status` is matched as the line `status: open` by `check-memo.sh` and `lib-find-memos.sh`, and the other header lines are printed as they are when a session starts, so a `|` would hide the value. Take the ` #` comment or the `: ` out of the value instead.

Fixing exit 1:

- A syntax error points at a line. The value on it contains `: `, or starts with a symbol. Rewrite that value as a `|` block scalar and run the check again. Only the first error is reported, so repeat until the exit code is 0.
- "is Hash, not a string" means a plain list item contained `: `, so YAML read it as a mapping instead of text. The load still succeeds, but the next session would misread the item. Rewrite the item starting with `- |`. When an item has to contain `: `, write it as `- |` from the start.
- Change only the value when fixing. A replacement that touches the key's `:` breaks keys such as `why:`.
- "read as a comment" means a plain value contained ` #` (for example `see issue #123`), so YAML dropped the rest of the line. The load succeeds, so only this check reports it. Rewrite the value as a `|` block scalar.
- A leading `&x` or `!x` in a plain value is also dropped without an error, and the check does not detect it. Write such values as `|` block scalars from the start.
