#!/usr/bin/env bash
# Tests for scripts/check-memo.sh. A YAML runtime that is not installed is
# reported as SKIP, and that path is then untested.
set -u

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
check="$root/scripts/check-memo.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

# expect <label> <expected exit> <expected output substring or ""> -- <command...>
expect() {
  local label="$1" want="$2" needle="$3" out got
  shift 4
  out=$("$@" 2>&1)
  got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $label: exit $got, want $want"
    printf '%s\n' "$out" | sed 's/^/    /'
    fail=$((fail + 1))
  elif [ -n "$needle" ] && ! printf '%s' "$out" | grep -q -F -e "$needle"; then
    echo "FAIL $label: output lacks '$needle'"
    printf '%s\n' "$out" | sed 's/^/    /'
    fail=$((fail + 1))
  else
    echo "ok   $label"
    pass=$((pass + 1))
  fi
}

# expect_lacks <label> <expected exit> <output substring that must be absent> -- <command...>
expect_lacks() {
  local label="$1" want="$2" needle="$3" out got
  shift 4
  out=$("$@" 2>&1)
  got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $label: exit $got, want $want"
    printf '%s\n' "$out" | sed 's/^/    /'
    fail=$((fail + 1))
  elif printf '%s' "$out" | grep -q -F -e "$needle"; then
    echo "FAIL $label: output has '$needle'"
    printf '%s\n' "$out" | sed 's/^/    /'
    fail=$((fail + 1))
  else
    echo "ok   $label"
    pass=$((pass + 1))
  fi
}

# expect_hint_lines <label> <expected exit> <line numbers of the "Hint: line N:" lines, comma-separated, "" for none> -- <command...>
expect_hint_lines() {
  local label="$1" want="$2" lines="$3" out got seen
  shift 4
  out=$("$@" 2>&1)
  got=$?
  seen=$(printf '%s\n' "$out" | sed -n 's/^Hint: line \([0-9][0-9]*\):.*/\1/p' | paste -sd, -)
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $label: exit $got, want $want"
    printf '%s\n' "$out" | sed 's/^/    /'
    fail=$((fail + 1))
  elif [ "$seen" != "$lines" ]; then
    echo "FAIL $label: hints on lines '$seen', want '$lines'"
    printf '%s\n' "$out" | sed 's/^/    /'
    fail=$((fail + 1))
  else
    echo "ok   $label"
    pass=$((pass + 1))
  fi
}

# Secret-like strings are assembled here so that no real-looking token sits in the repository.
gh_token="ghp_$(printf 'a%.0s' $(seq 1 36))"
aws_key="AKIA""IOSFODNN7EXAMPLE"

valid_body='task: sample
created: 2026-11-13 10:00
status: open
cwd: /tmp/x
branch: main
head: abc1234
goal: do the thing
done:
  - finished one
next:
  - |
    run: the migration, then check the output
  - second step
decisions:
  - what: use A
    why: simpler
observations:
  - fact: token expiry is 3600 seconds
    inference: caused by X
    basis: unverified'

printf '%s\n' "$valid_body" > "$tmp/valid.yml"
{ printf '%s\n' "$valid_body"; printf 'commands:\n  - export GITHUB_TOKEN=%s\n' "$gh_token"; } > "$tmp/secret-gh.yml"
{ printf '%s\n' "$valid_body"; printf 'commands:\n  - aws configure set key %s\n' "$aws_key"; } > "$tmp/secret-aws.yml"
printf 'task: x\nstatus: open\nnext:\n  - fix the bug: it fails on empty input\n' > "$tmp/hash-item.yml"
printf 'task: x\nstatus: open\ncommands:\n  - yes\n' > "$tmp/bool-item.yml"
printf 'task: x\nstatus: open\ngoal: a: b\n' > "$tmp/syntax-error.yml"
{ printf 'task: x\nstatus: open\ngoal: a: b\ncommands:\n  - export GITHUB_TOKEN=%s\n' "$gh_token"; } > "$tmp/syntax-and-secret.yml"
# A " #" in a plain value starts a YAML comment: the load succeeds and the rest of the line is gone.
printf 'task: x\nstatus: open\nnext:\n  - fix the loop, see issue #123 for the expected behaviour\n' > "$tmp/hash-lost-item.yml"
printf 'task: x\nstatus: open\ngoal: ship it #now\n' > "$tmp/hash-lost-value.yml"
printf 'task: x\nstatus: open\nnext:\n  - |\n    fix the loop, see issue #123 for the expected behaviour\n' > "$tmp/hash-in-block.yml"
printf 'task: x\nstatus: open\nnext:\n  - "fix the loop, see issue #123"\n' > "$tmp/hash-quoted.yml"
printf 'task: x\nstatus: open\ngoal: see https://example.com/page#section\n' > "$tmp/hash-url.yml"
# Finished items belong in the archive (done/<memo file name>), so an open memo that still has some gets a note.
# The first item is a block scalar with a "- " line inside it: only the two top-level items count.
printf 'task: x\nstatus: open\ndone:\n  - |\n    first: line\n    - dash inside the text\n  - second\nnext:\n  - go on\n' > "$tmp/open-with-done.yml"
# Items written at indent 0: the text of a block scalar is indented 2 and starts with "- ", and must not count.
printf 'task: x\nstatus: open\ndone:\n- |\n  - dash inside the text\n- b\nnext:\n  - go on\n' > "$tmp/open-done-indent0.yml"
# A comment at column 0 between two items does not end the list.
printf 'task: x\nstatus: open\ndone:\n  - a\n# a comment\n  - b\nnext:\n  - go on\n' > "$tmp/open-done-comment.yml"
printf 'task: x\nstatus: done\ndone:\n  - finished one\n' > "$tmp/closed-with-done.yml"
printf 'task: x\nstatus: open\nnext:\n  - go on\n' > "$tmp/open-without-done.yml"
printf 'task: x\nstatus: open\ndone: []\nnext:\n  - go on\n' > "$tmp/open-empty-done.yml"
# The archive has no header keys and no status.
printf 'done:\n  - finished one\n  - |\n    finished: two\ndecisions:\n  - what: use A\n    why: simpler\n' > "$tmp/archive.yml"
printf 'done:\n  - finished: one\n' > "$tmp/archive-bad-item.yml"

# Hints: a failed check lists, by line number, the plain values that cause the usual failures. Fixture line
# numbers matter: expect_hint_lines compares them. A syntax error stops the parser at its first error, so
# hint-all.yml has two more problem lines that only the line scan reaches (5 and 6).
printf 'task: x\nstatus: open\ngoal: fix it: soon\n' > "$tmp/hint-colon.yml"
cat > "$tmp/hint-label.yml" <<'EOF'
task: x
status: open
next:
  - fix the bug: it fails on empty input
  - Steps:
      - one: two
commands:
- ls: -la
EOF
cat > "$tmp/hint-all.yml" <<'EOF'
task: x
status: open
goal: a: b
next:
  - fix the loop, see issue #123 for the expected behaviour
  - fix the bug: it fails on empty input
commands:
  - |
    keep: this #as is
  - "quoted: kept # too"
decisions:
  - what: use A
    why: simpler
refs:
  - path: a/b
    note: n
EOF
# A "#" that starts the value (after "key: " or "- ") turns the whole value into a comment: the value is null.
printf 'task: x\nstatus: open\ngoal: #now\nnext:\n  - #123 fix the loop\n' > "$tmp/hint-hash-start.yml"
# A memo that loads: nothing in it is a problem, but every line has the look of one. Block scalars, quoted
# strings (also over two lines), a flow mapping over two lines, a URL with a "#", and the mapping items
# of decisions and refs must not get a hint.
cat > "$tmp/hint-clean.yml" <<'EOF'
task: x
created: 2026-11-13 10:00
status: open
goal: see https://example.com/page#section and ratio 1:2
in_progress:
  - |
    the block keeps: this #and that
    - a dash line: inside
  - "a quoted item: with a colon # and a hash"
  - 'it''s: kept'
next:
  - "a quoted item that
    goes on: over two lines # and keeps both"
  - go on
decisions:
  - what: |
      a block under a mapping key: kept #as is
    why: simpler
  - what: use B
    why: |-
      keep: this
refs:
  - path: scripts/check-memo.sh
    note: the check
  - {path: x/y,
     note: z, other: w}
commands:
  - ls -la
EOF

run_runtime_cases() {
  local rt="$1"
  expect "[$rt] valid memo" 0 "YAML: ok ($rt)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/valid.yml"
  expect "[$rt] list item read as a mapping" 1 "next[0]" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-item.yml"
  expect "[$rt] list item read as a boolean" 1 "commands[0]" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/bool-item.yml"
  expect "[$rt] syntax error" 1 "YAML: FAILED" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/syntax-error.yml"
  expect "[$rt] text lost after ' #' in a list item" 1 "read as a comment" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-lost-item.yml"
  expect "[$rt] text lost after ' #' in a value" 1 "read as a comment" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-lost-value.yml"
  expect "[$rt] ' #' kept in a block scalar" 0 "YAML: ok ($rt)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-in-block.yml"
  expect "[$rt] ' #' kept in a quoted string" 0 "YAML: ok ($rt)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-quoted.yml"
  expect "[$rt] '#' inside a URL is not a comment" 0 "YAML: ok ($rt)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-url.yml"
  expect "[$rt] GitHub token" 2 "GitHub token" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/secret-gh.yml"
  expect "[$rt] AWS access key" 2 "AWS access key ID" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/secret-aws.yml"
  expect "[$rt] YAML failure wins over a secret" 1 "Possible secrets" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/syntax-and-secret.yml"
  expect "[$rt] --keys" 0 "task,created,status,cwd,branch,head,goal,done,next,decisions,observations" -- env RESUME_MEMO_YAML="$rt" "$check" --keys "$tmp/valid.yml"
  expect "[$rt] note: an open memo that still has done items" 0 "Note: done: holds 2 item(s)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/open-with-done.yml"
  expect "[$rt] note: items at indent 0 are counted once each" 0 "Note: done: holds 2 item(s)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/open-done-indent0.yml"
  # The load check reports a column-0 comment as lost text (exit 1); the note still counts both items.
  expect "[$rt] note: a column-0 comment does not end the list" 1 "Note: done: holds 2 item(s)" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/open-done-comment.yml"
  expect "[$rt] note names the archive path rule" 0 "done/<memo file name>" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/open-with-done.yml"
  expect_lacks "[$rt] no note for a finished memo" 0 "Note:" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/closed-with-done.yml"
  expect_lacks "[$rt] no note for an open memo without done" 0 "Note:" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/open-without-done.yml"
  expect_lacks "[$rt] no note for an empty done list" 0 "Note:" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/open-empty-done.yml"
  expect_lacks "[$rt] a valid archive passes without a note" 0 "Note:" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/archive.yml"
  expect "[$rt] an archive item read as a mapping" 1 "done[0]" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/archive-bad-item.yml"
  expect "[$rt] hint: ': ' in a plain value" 1 'Hint: line 3: a plain value contains ": "' -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hint-colon.yml"
  expect "[$rt] hint: ' #' in a plain value" 1 'Hint: line 4: a plain value contains " #"' -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hash-lost-item.yml"
  expect "[$rt] hint: a label in a plain list item" 1 'Hint: line 4: a plain list item starts with a label' -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hint-label.yml"
  # Items at indent 0, a bare "label:", and a nested list that is not an item of the key (line 6) are told apart.
  expect_hint_lines "[$rt] hint: label lines only, at the item indent" 1 "4,5,8" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hint-label.yml"
  expect_hint_lines "[$rt] hint: all three forms in one run, past the first syntax error" 1 "3,5,6" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hint-all.yml"
  expect_hint_lines "[$rt] hint: a value that starts with '#' is a ' #' hint" 1 "3,5" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hint-hash-start.yml"
  expect_hint_lines "[$rt] hint: a memo that loads gets none" 0 "" -- env RESUME_MEMO_YAML="$rt" "$check" "$tmp/hint-clean.yml"
  local f
  for f in hint-clean valid hash-in-block hash-quoted hash-url archive; do
    expect_hint_lines "[$rt] hint: always scans $f.yml and finds nothing" 0 "" -- env RESUME_MEMO_YAML="$rt" RESUME_MEMO_HINTS=always "$check" "$tmp/$f.yml"
  done
}

if command -v ruby >/dev/null 2>&1; then
  run_runtime_cases ruby
else
  echo "SKIP ruby cases: ruby is not installed (that path is untested)"
fi

py="${RESUME_MEMO_PYTHON:-python3}"
if command -v "$py" >/dev/null 2>&1 && "$py" -c 'import yaml' >/dev/null 2>&1; then
  run_runtime_cases python
else
  echo "SKIP python cases: no $py with PyYAML (that path is untested)"
fi

expect "no runtime: valid memo is reported as not checked" 3 "NOT CHECKED" -- env RESUME_MEMO_YAML=none "$check" "$tmp/valid.yml"
expect "no runtime: a secret is still found" 2 "GitHub token" -- env RESUME_MEMO_YAML=none "$check" "$tmp/secret-gh.yml"
expect "no runtime: the done note is still printed" 3 "Note: done: holds 2 item(s)" -- env RESUME_MEMO_YAML=none "$check" "$tmp/open-with-done.yml"
expect "no runtime: --keys" 3 "" -- env RESUME_MEMO_YAML=none "$check" --keys "$tmp/valid.yml"
# The line scan needs no YAML runtime. With no runtime the YAML is not known to fail, so only "always" runs it.
expect_hint_lines "no runtime: no hint unless RESUME_MEMO_HINTS=always" 3 "" -- env RESUME_MEMO_YAML=none "$check" "$tmp/hint-all.yml"
expect_hint_lines "no runtime: a value other than always is ignored" 3 "" -- env RESUME_MEMO_YAML=none RESUME_MEMO_HINTS=never "$check" "$tmp/hint-all.yml"
expect_hint_lines "no runtime: always lists the hints and keeps exit 3" 3 "3,5,6" -- env RESUME_MEMO_YAML=none RESUME_MEMO_HINTS=always "$check" "$tmp/hint-all.yml"
expect_hint_lines "secrets-only: prints no hints" 0 "" -- env RESUME_MEMO_HINTS=always "$check" --secrets-only "$tmp/hint-all.yml"
# --secrets-only scans any text file (a known-issues entry is not YAML) and never loads it as YAML.
printf 'rule: not: valid: yaml\nnote: [unclosed\n' > "$tmp/not-yaml.txt"
printf 'rule: has a secret\nnote: token %s\n' "$gh_token" > "$tmp/not-yaml-secret.txt"
expect "secrets-only: text that is not YAML and has no secret" 0 "" -- "$check" --secrets-only "$tmp/not-yaml.txt"
expect "secrets-only: a GitHub token in text that is not YAML" 2 "GitHub token" -- "$check" --secrets-only "$tmp/not-yaml-secret.txt"
expect "secrets-only: works without a YAML runtime" 2 "GitHub token" -- env RESUME_MEMO_YAML=none "$check" --secrets-only "$tmp/not-yaml-secret.txt"
so_out=$("$check" --secrets-only "$tmp/not-yaml.txt" 2>&1)
if printf '%s' "$so_out" | grep -q -F -e "YAML"; then
  echo "FAIL secrets-only: the output does not mention YAML"
  fail=$((fail + 1))
else
  echo "ok   secrets-only: the output does not mention YAML"
  pass=$((pass + 1))
fi
expect "secrets-only: missing file" 64 "usage" -- "$check" --secrets-only "$tmp/does-not-exist.txt"
expect "usage: no argument" 64 "usage" -- "$check"
expect "usage: missing file" 64 "usage" -- "$check" "$tmp/does-not-exist.yml"

# expect_file <label> <file> <expected content file>: the file must equal the expected content.
expect_file() {
  local label="$1" actual="$2" want="$3"
  if cmp -s "$actual" "$want"; then
    echo "ok   $label"
    pass=$((pass + 1))
  else
    echo "FAIL $label: the file differs from the expected content"
    diff "$want" "$actual" | sed 's/^/    /'
    fail=$((fail + 1))
  fi
}

# --fix: a memo that fails the check gets its plain values single-quoted, on the lines the line scan reports.
# The fix is kept only when the check passes afterwards; otherwise the memo is put back as it was.
run_fix_cases() {
  local rt="$1"
  local d="$tmp/fix-$rt"
  mkdir -p "$d"

  printf 'task: x\nstatus: open\ngoal: fix it: soon\n' > "$d/colon.yml"
  printf 'task: x\nstatus: open\ngoal: '"'"'fix it: soon'"'"'\n' > "$d/colon.want"
  expect "[$rt] --fix: ': ' in a value" 0 "Fixed: line 3" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/colon.yml"
  expect_file "[$rt] --fix: the value is single-quoted and the key is kept" "$d/colon.yml" "$d/colon.want"
  expect "[$rt] --fix: the fixed memo passes the plain check" 0 "YAML: ok ($rt)" -- env RESUME_MEMO_YAML="$rt" "$check" "$d/colon.yml"

  printf 'task: x\nstatus: open\nnext:\n  - fix the bug: it fails on empty input\n  - second step\n' > "$d/label.yml"
  printf 'task: x\nstatus: open\nnext:\n  - '"'"'fix the bug: it fails on empty input'"'"'\n  - second step\n' > "$d/label.want"
  expect "[$rt] --fix: a label in a plain list item" 0 "Fixed: line 4" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/label.yml"
  expect_file "[$rt] --fix: the whole item is quoted" "$d/label.yml" "$d/label.want"

  # A list item with a label and a second ": " gets two hints; the whole item is still the value.
  printf 'task: x\nstatus: open\nnext:\n  - fix the bug: it fails: on empty input\n' > "$d/label2.yml"
  printf 'task: x\nstatus: open\nnext:\n  - '"'"'fix the bug: it fails: on empty input'"'"'\n' > "$d/label2.want"
  expect "[$rt] --fix: a label and a second colon in one item" 0 "Fixed: line 4" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/label2.yml"
  expect_file "[$rt] --fix: the whole item is quoted, not split at the first colon" "$d/label2.yml" "$d/label2.want"

  printf 'task: x\nstatus: open\nnext:\n  - fix the loop, see issue #123 for the expected behaviour\n' > "$d/hash.yml"
  printf 'task: x\nstatus: open\nnext:\n  - '"'"'fix the loop, see issue #123 for the expected behaviour'"'"'\n' > "$d/hash.want"
  expect "[$rt] --fix: ' #' in a plain list item" 0 "Fixed: line 4" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/hash.yml"
  expect_file "[$rt] --fix: the text after ' #' is kept" "$d/hash.yml" "$d/hash.want"

  # A " #" that becomes text is said so, because the writer may have meant a comment. A ": " alone is not announced.
  printf 'task: x\nstatus: open\nnext:\n  - see issue #123 for details\n' > "$d/hash2.yml"
  printf 'task: x\nstatus: open\ngoal: fix it: soon\n' > "$d/colon2.yml"
  expect_lacks "[$rt] --fix: a ': ' fix does not talk about ' #'" 0 "kept as text" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/colon2.yml"
  expect "[$rt] --fix: a ' #' kept as text is announced" 0 "kept as text" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/hash2.yml"
  # A header value is read by its exact text (status decides the done: note): never rewritten, whatever the form.
  printf 'task: x\nstatus: open # keep\nnext:\n  - go on\n' > "$d/header-hash.yml"
  cp "$d/header-hash.yml" "$d/header-hash.want"
  expect "[$rt] --fix: a header value with ' #' is not rewritten" 1 "Fix: not applied. Line(s) 2 hold a header value" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/header-hash.yml"
  expect_file "[$rt] --fix: the header line is left as it was" "$d/header-hash.yml" "$d/header-hash.want"
  # The check's own advice (a | block scalar) would break a header line, so the refusal has to say the opposite.
  expect "[$rt] --fix: the refusal tells the writer to keep a header value on one line" 1 "not as a | block scalar" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/header-hash.yml"
  expect "[$rt] --fix: the refusal lists all six header keys" 1 "(task, status, created, cwd, branch, head)" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/header-hash.yml"
  # The hint of a header line must not advise a | block scalar (status: | would no longer match grep '^status: open');
  # the hint of any other value still does.
  printf 'task: fix a: b\nstatus: open\ngoal: fix a: b\n' > "$d/header-hint.yml"
  expect "[$rt] hint: a header value with ' #' is told to drop the comment" 1 "This is a one-line header value: delete the comment or reword the value." -- env RESUME_MEMO_YAML="$rt" "$check" "$d/header-hash.yml"
  expect "[$rt] hint: a header value is told to stay on one line" 1 "This is a one-line header value: reword it" -- env RESUME_MEMO_YAML="$rt" "$check" "$d/header-hint.yml"
  expect "[$rt] hint: a plain goal still gets the block scalar advice" 1 "line 3: a plain value contains \": \" (or ends with \":\"). YAML reads it as a nested mapping or stops with a syntax error. Write the value" -- env RESUME_MEMO_YAML="$rt" "$check" "$d/header-hint.yml"
  cp "$d/header-hint.yml" "$d/header-hint.want"
  expect "[$rt] --fix: task is a header value too, so the goal line is not fixed either" 1 "Line(s) 1 hold a header value" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/header-hint.yml"
  expect_file "[$rt] --fix: nothing changed in that memo" "$d/header-hint.yml" "$d/header-hint.want"
  printf 'task: x\nstatus: open\ncwd: /a: b\ngoal: fix it: soon\n' > "$d/header-colon.yml"
  cp "$d/header-colon.yml" "$d/header-colon.want"
  expect "[$rt] --fix: a header value with ': ' is not rewritten, and the other lines stay too" 1 "Line(s) 3 hold a header value" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/header-colon.yml"
  expect_file "[$rt] --fix: nothing in that memo changed" "$d/header-colon.yml" "$d/header-colon.want"
  # The same key one level down (a mapping item) is not a header value.
  printf 'task: x\nstatus: open\nrefs:\n  - status: done: yes\n    note: n\n' > "$d/nested-status.yml"
  expect "[$rt] --fix: a nested key named status is fixed" 0 "Fixed: line 4" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/nested-status.yml"

  printf 'task: x\nstatus: open\ngoal: it'"'"'s: odd\n' > "$d/apostrophe.yml"
  printf 'task: x\nstatus: open\ngoal: '"'"'it'"''"'s: odd'"'"'\n' > "$d/apostrophe.want"
  expect "[$rt] --fix: an apostrophe is doubled" 0 "Fixed: line 3" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/apostrophe.yml"
  expect_file "[$rt] --fix: the apostrophe is written as two" "$d/apostrophe.yml" "$d/apostrophe.want"

  # Three problem lines of three forms, with block scalars and quoted values around them that must stay as they are.
  cp "$tmp/hint-all.yml" "$d/all.yml"
  cat > "$d/all.want" <<'EOF'
task: x
status: open
goal: 'a: b'
next:
  - 'fix the loop, see issue #123 for the expected behaviour'
  - 'fix the bug: it fails on empty input'
commands:
  - |
    keep: this #as is
  - "quoted: kept # too"
decisions:
  - what: use A
    why: simpler
refs:
  - path: a/b
    note: n
EOF
  expect "[$rt] --fix: three forms in one run" 0 "Fixed: lines 3,5,6" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/all.yml"
  expect_file "[$rt] --fix: only the reported lines change" "$d/all.yml" "$d/all.want"

  # A mapping item of decisions: only the value after the key is quoted.
  printf 'task: x\nstatus: open\ndecisions:\n  - what: use A: the simple one\n    why: simpler\n' > "$d/mapping.yml"
  printf 'task: x\nstatus: open\ndecisions:\n  - what: '"'"'use A: the simple one'"'"'\n    why: simpler\n' > "$d/mapping.want"
  expect "[$rt] --fix: a value under a mapping item" 0 "Fixed: line 4" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/mapping.yml"
  expect_file "[$rt] --fix: the key of a mapping item is kept" "$d/mapping.yml" "$d/mapping.want"

  # An archive file has the same keys, and no header.
  printf 'done:\n  - finished: one\n' > "$d/archive.yml"
  expect "[$rt] --fix: an archive item" 0 "Fixed: line 2" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/archive.yml"

  # A plain value that goes on over a second line cannot be fixed on its first line alone: put the memo back.
  printf 'task: x\nstatus: open\ngoal: a: b\n  and it goes on\n' > "$d/wrapped.yml"
  cp "$d/wrapped.yml" "$d/wrapped.want"
  expect "[$rt] --fix: a wrapped value is not fixed" 1 "Fix: not applied" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/wrapped.yml"
  expect_file "[$rt] --fix: a fix that does not make the check pass leaves the memo as it was" "$d/wrapped.yml" "$d/wrapped.want"

  # Nothing to fix: a memo that passes is not touched, and says nothing about a fix.
  cp "$tmp/valid.yml" "$d/valid.yml"
  expect_lacks "[$rt] --fix: a valid memo gets no fix" 0 "Fixed" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/valid.yml"
  expect_file "[$rt] --fix: a valid memo is not touched" "$d/valid.yml" "$tmp/valid.yml"

  # A failure that the line scan does not report (a list item that is a boolean) stays a plain failure.
  cp "$tmp/bool-item.yml" "$d/bool.yml"
  expect "[$rt] --fix: a failure without a reported line is left" 1 "commands[0]" -- env RESUME_MEMO_YAML="$rt" "$check" --fix "$d/bool.yml"
  expect_file "[$rt] --fix: that memo is not touched" "$d/bool.yml" "$tmp/bool-item.yml"
}

if command -v ruby >/dev/null 2>&1; then
  run_fix_cases ruby
fi
if command -v "$py" >/dev/null 2>&1 && "$py" -c 'import yaml' >/dev/null 2>&1; then
  run_fix_cases python
fi

# Without a YAML runtime the result cannot be checked, so nothing is changed.
cp "$tmp/syntax-error.yml" "$tmp/fix-none.yml"
expect "no runtime: --fix does not change the memo" 3 "NOT CHECKED" -- env RESUME_MEMO_YAML=none "$check" --fix "$tmp/fix-none.yml"
expect_file "no runtime: --fix leaves the file as it was" "$tmp/fix-none.yml" "$tmp/syntax-error.yml"
expect "--fix: missing file" 64 "usage" -- "$check" --fix "$tmp/does-not-exist.yml"

# Clock times: a memo with a time of day gets one hint with the current time, so a time written from a guess
# can be compared with it. RESUME_MEMO_NOW replaces `date` for the test.
now='2026-12-16 09:52'
printf 'task: x\ncreated: 2026-12-16 09:30\nstatus: open\nin_progress:\n  - started at 09:10, state at 10:05\n' > "$tmp/times.yml"
expect "clock: a time in the memo gets a hint with the current time" 0 "Hint: clock times at lines 2,5 (now: $now)" -- env RESUME_MEMO_NOW="$now" "$check" "$tmp/times.yml"
expect "clock: the hint says where the time should come from" 0 "date" -- env RESUME_MEMO_NOW="$now" "$check" "$tmp/times.yml"
expect_lacks "clock: no hint for a memo without a time" 0 "clock times" -- env RESUME_MEMO_NOW="$now" "$check" "$tmp/open-without-done.yml"
printf 'task: x\nstatus: open\ngoal: see https://example.com:8080/a#b and ratio 1:2, id 12:345, v1.2:30x\n' > "$tmp/no-times.yml"
printf 'task: x\ncreated: 2026-12-16 09:30\ngoal: a: b\n' > "$tmp/syntax-error-time.yml"
expect_lacks "clock: a port, a ratio and a longer number are not times" 0 "clock times" -- env RESUME_MEMO_NOW="$now" "$check" "$tmp/no-times.yml"
expect "clock: the hint does not change the exit code of a failed check" 1 "Hint: clock times at lines 2" -- env RESUME_MEMO_NOW="$now" "$check" "$tmp/syntax-error-time.yml"
expect_lacks "clock: --keys prints no hint" 0 "clock times" -- env RESUME_MEMO_NOW="$now" "$check" --keys "$tmp/times.yml"
expect_lacks "clock: --secrets-only prints no hint" 0 "clock times" -- env RESUME_MEMO_NOW="$now" "$check" --secrets-only "$tmp/times.yml"
expect "clock: the hint is printed without a YAML runtime too" 3 "clock times at lines 2,5" -- env RESUME_MEMO_YAML=none RESUME_MEMO_NOW="$now" "$check" "$tmp/times.yml"
expect "clock: the real clock is used when RESUME_MEMO_NOW is not set" 0 "(now: 20" -- "$check" "$tmp/times.yml"

# Dropped items: a check that passes keeps a copy of the memo, and the next check names every item of that copy
# that is in neither the memo nor its archive.
dropped_tests() {
  local rt="$1" d m a last run
  d="$tmp/dropped-$rt"
  m="$d/20260101-0000-app-x.yml"
  a="$d/done/20260101-0000-app-x.yml"
  last="$d/.last-check/20260101-0000-app-x.yml"
  run=(env RESUME_MEMO_YAML="$rt" "$check" --fix "$m")
  full() {
    cat <<'EOF'
task: x
created: 2026-01-01
status: open
goal: export the orders as csv
in_progress:
  - the csv writer is half done
decisions:
  - what: use the streaming writer for the export
    why: the full table does not fit in memory
  - what: 出力の文字コードは BOM 付きの UTF-8 にする
    why: 依頼主の表計算ソフトが BOM なしを文字化けさせる
observations:
  - fact: the export of 200000 rows took 41 seconds
failed:
  - tried: COPY TO with a local file
    why: the database user has no file permission
next:
  - write the test for the empty table
EOF
  }
  mkdir -p "$d/done"

  full > "$m"
  expect_lacks "$rt dropped: the first check has nothing to compare with" 0 "last checked version" -- "${run[@]}"
  expect_file "$rt dropped: the first check keeps a copy" "$last" "$m"
  expect_lacks "$rt dropped: an unchanged memo gets no note" 0 "last checked version" -- "${run[@]}"

  # The range from in_progress to next was replaced: three keys went with it.
  full | sed '/^decisions:/,/^    why: the database/d' > "$m"
  expect "$rt dropped: keys that went with a replaced range are named" 0 \
    "decisions (lines 8, 10; the whole key is gone), observations (line 13; the whole key is gone), failed (line 15; the whole key is gone)" -- "${run[@]}"
  full > "$tmp/full.yml"
  expect_file "$rt dropped: the earlier version is kept to write back from" "$last.before" "$tmp/full.yml"
  expect_file "$rt dropped: the copy is the memo as it is now" "$last" "$m"
  expect_lacks "$rt dropped: the note is printed once" 0 "last checked version" -- "${run[@]}"

  # One item inside a key.
  full > "$m"
  "${run[@]}" > /dev/null 2>&1
  full | sed '/BOM 付き/,/文字化け/d' > "$m"
  expect "$rt dropped: one item inside a key is named" 0 "Note: 1 item(s) of the last checked version are in neither this memo nor its archive: decisions (line 10)." -- "${run[@]}"

  # A step, a goal or a reference changes with the work: these keys are named only when the whole key is gone.
  extra() { printf 'refs:\n  - path: app/export.rb:42\n    note: the writer\ncommands:\n  - bin/test export\n'; }
  { full; extra; } > "$m"
  "${run[@]}" > /dev/null 2>&1
  { full; extra; } | sed 's/^goal: .*/goal: close the ticket/; s/^  - write the test .*/  - open a pull request/; s/^  - the csv writer .*/  - waiting for CI/; s/^  - bin.test export/  - make lint/' > "$m"
  expect_lacks "$rt dropped: a finished step, a new goal and a new command are not dropped" 0 "last checked version" -- "${run[@]}"
  full | sed 's/^  - write the test .*/  - open a pull request/' > "$m"
  expect "$rt dropped: any key that is gone as a whole is named" 0 \
    "Note: 2 item(s) of the last checked version are in neither this memo nor its archive: refs (line 20; the whole key is gone), commands (line 23; the whole key is gone)." -- "${run[@]}"

  # A key that is still there with nothing in it is not gone.
  full > "$m"
  "${run[@]}" > /dev/null 2>&1
  full | sed 's/^in_progress:/in_progress: []/; /half done/d; s/^next:/next: []/; /write the test/d; /200000 rows/d' > "$m"
  expect "$rt dropped: an emptied key is not reported as gone" 0 \
    "Note: 1 item(s) of the last checked version are in neither this memo nor its archive: observations (line 13)." -- "${run[@]}"

  # A header line is named when it is gone, also when its value is somewhere else in the memo.
  { printf 'branch: main\n'; full; printf 'refs:\n  - note: merged into main\n'; } > "$m"
  "${run[@]}" > /dev/null 2>&1
  { full; printf 'refs:\n  - note: merged into main\n'; } | sed '/^created:/d' > "$m"
  expect "$rt dropped: a header line that is gone is named" 0 \
    "Note: 2 item(s) of the last checked version are in neither this memo nor its archive: branch (line 1; the whole key is gone), created (line 3; the whole key is gone)." -- "${run[@]}"
  full > "$m"
  "${run[@]}" > /dev/null 2>&1
  full | sed '/^status:/d' > "$m"
  expect "$rt dropped: a lost status line is named" 0 \
    "Note: 1 item(s) of the last checked version are in neither this memo nor its archive: status (line 3; the whole key is gone)." -- "${run[@]}"
  expect_file "$rt dropped: the version with the status line is kept" "$last.before" "$tmp/full.yml"

  # Moved to the archive, or reworded.
  full > "$m"
  "${run[@]}" > /dev/null 2>&1
  full | sed '/BOM 付き/,/文字化け/d; /half done/d; /^in_progress:/d' > "$m"
  printf 'done:\n  - the csv writer is done\ndecisions:\n  - what: 出力の文字コードは BOM 付きの UTF-8 にする\n    why: 依頼主の表計算ソフトが BOM なしを文字化けさせる\n' > "$a"
  expect_lacks "$rt dropped: an item in the archive is not dropped" 0 "last checked version" -- "${run[@]}"
  sed 's/took 41 seconds/took 38 seconds after the index was added/' "$m" > "$m.new" && mv "$m.new" "$m"
  expect_lacks "$rt dropped: a reworded item is not dropped" 0 "last checked version" -- "${run[@]}"
  printf 'done: [\n' > "$a"
  sed '/200000 rows/d; /^observations:/d' "$m" > "$m.new" && mv "$m.new" "$m"
  expect "$rt dropped: an archive that does not load counts as empty" 0 "observations (line 9; the whole key is gone)" -- "${run[@]}"
  rm -f "$a"

  # A memo that fails the check, or that holds secret-like text, is not copied.
  full > "$m"
  "${run[@]}" > /dev/null 2>&1
  printf 'task: x\nstatus: open\nnext:\n  - [\n' > "$m"
  expect_lacks "$rt dropped: a memo that does not load is not compared" 1 "last checked version" -- "${run[@]}"
  expect_file "$rt dropped: a memo that does not load does not replace the copy" "$last" "$tmp/full.yml"
  { full | sed '/200000 rows/d; /^observations:/d'; printf 'refs:\n  - note: key AKIA%s\n' "$(printf 'A%.0s' {1..16})"; } > "$m"
  expect_lacks "$rt dropped: a memo with secret-like text is not compared" 2 "last checked version" -- "${run[@]}"
  expect_file "$rt dropped: a memo with secret-like text is not copied" "$last" "$tmp/full.yml"
  full | sed '/200000 rows/d; /^observations:/d' > "$m"
  expect "$rt dropped: the item is still named once the memo passes" 0 "observations (line 13; the whole key is gone)" -- "${run[@]}"

  # A finished memo: compared once more, then nothing is kept.
  full | sed 's/^status: open/status: done/' > "$m"
  expect_lacks "$rt dropped: closing a memo gets no note" 0 "last checked version" -- "${run[@]}"
  expect "$rt dropped: nothing is kept for a finished memo" 1 "" -- test -e "$last"
  expect "$rt dropped: nor its earlier version" 1 "" -- test -e "$last.before"

  # An archive and a file without a status line are not memos; a copy whose memo is gone is removed.
  printf 'done:\n  - a finished step\n' > "$a"
  env RESUME_MEMO_YAML="$rt" "$check" "$a" > /dev/null 2>&1
  expect "$rt dropped: an archive is not copied" 1 "" -- test -e "$d/done/.last-check"
  full > "$m"
  "${run[@]}" > /dev/null 2>&1
  full > "$d/20260102-0000-app-y.yml"
  rm -f "$m"
  env RESUME_MEMO_YAML="$rt" "$check" "$d/20260102-0000-app-y.yml" > /dev/null 2>&1
  expect "$rt dropped: the copy of a deleted memo is removed" 1 "" -- test -e "$last"
  expect "$rt dropped: the copy of the other memo stays" 0 "" -- test -e "$d/.last-check/20260102-0000-app-y.yml"

  # --keys and --secrets-only keep nothing.
  mkdir -p "$d/other"
  full > "$d/other/z.yml"
  env RESUME_MEMO_YAML="$rt" "$check" --keys "$d/other/z.yml" > /dev/null 2>&1
  "$check" --secrets-only "$d/other/z.yml" > /dev/null 2>&1
  expect "$rt dropped: --keys and --secrets-only keep no copy" 1 "" -- test -e "$d/other/.last-check"
}
if command -v ruby > /dev/null 2>&1; then dropped_tests ruby; else echo "SKIP dropped (ruby): not installed"; fi
if "${RESUME_MEMO_PYTHON:-python3}" -c 'import yaml' > /dev/null 2>&1; then dropped_tests python; else echo "SKIP dropped (python): PyYAML not installed"; fi

mkdir -p "$tmp/dropped-none"
printf 'task: x\nstatus: open\nnext:\n  - a step\n' > "$tmp/dropped-none/m.yml"
RESUME_MEMO_YAML=none "$check" "$tmp/dropped-none/m.yml" > /dev/null 2>&1
expect "dropped: without a YAML runtime no copy is kept" 1 "" -- test -e "$tmp/dropped-none/.last-check"

echo "passed: $pass, failed: $fail"
[ "$fail" -eq 0 ]
