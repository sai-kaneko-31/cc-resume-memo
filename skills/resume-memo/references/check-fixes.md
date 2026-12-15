# Fixing exit 1 of the memo check

Moved here verbatim from "Check after writing" in SKILL.md. Read it when `check-memo.sh` exits 1.

Fixing exit 1:

- A syntax error points at a line. The value on it contains `: `, or starts with a symbol. Rewrite that value as a `|` block scalar and run the check again. Only the first error is reported, so repeat until the exit code is 0.
- "is Hash, not a string" means a plain list item contained `: `, so YAML read it as a mapping instead of text. The load still succeeds, but the next session would misread the item. Rewrite the item starting with `- |`. When an item has to contain `: `, write it as `- |` from the start.
- Change only the value when fixing. A replacement that touches the key's `:` breaks keys such as `why:`.
- "read as a comment" means a plain value contained ` #` (for example `see issue #123`), so YAML dropped the rest of the line. The load succeeds, so only this check reports it. Rewrite the value as a `|` block scalar.
- A leading `&x` or `!x` in a plain value is also dropped without an error, and the check does not detect it. Write such values as `|` block scalars from the start.
