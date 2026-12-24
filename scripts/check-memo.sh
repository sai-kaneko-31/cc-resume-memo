#!/usr/bin/env bash
# Check a resume memo right after writing it.
#
#   check-memo.sh <memo.yml>          load check, list-item check, secret scan
#   check-memo.sh --fix <memo.yml>    the same, and first single-quote the plain values a failed check
#                                     reports by line (see "Fix" below)
#   check-memo.sh --keys <memo.yml>   print the top-level keys, comma-separated
#   check-memo.sh --secrets-only <file>   secret scan only, for text that is not YAML
#
# Exit codes
#   0   loads as YAML, every list item is a string, no secret-like text found
#       (--secrets-only: no secret-like text found; the file is not loaded as YAML)
#   1   does not load as YAML, a list item is not a string, or text after a " #" was read as a comment
#   2   secret-like text found (the output names the pattern and the line, not the value)
#   3   neither ruby nor python3 with PyYAML is available: the YAML was NOT checked
#   64  usage error
#
# Notes (printed as "Note: ...", they never change the exit code)
#   An open memo that still has items under "done:" gets a note: finished items
#   belong in the archive (done/<memo file name>), not in the memo a restore reads.
#   The check is line-based, so it also runs when no YAML runtime is available.
#
# Hints (printed as "Hint: line N: ...", they never change the exit code)
#   When the YAML check fails (exit 1), a line scan lists every plain value that
#   causes the usual failures with its line number, so one run shows most of them. The
#   parser stops at its first syntax error, the list check names an item by its
#   index, and the " #" check gives a count. The scan reports three forms:
#     - a ": " in the middle of a plain value
#     - a " #" in a plain value (the rest of the line is read as a comment)
#     - a label followed by ": " at the start of a plain list item of done,
#       in_progress, next, open_questions, commands or user_instructions
#       (YAML reads the item as a mapping). The other keys hold mappings by design.
#   It skips block scalars (|, >), quoted values and quoted keys, and a line that
#   continues a wrapped plain value. It prints the line number and the form,
#   never the text of the line. It cannot see a wrong indent, a replaced range
#   or a Python replacement slip.
#
# Fix (--fix)
#   Only when the YAML check fails and the line scan reports lines. Each reported
#   plain value is rewritten as a single-quoted string ("a: b" becomes 'a: b', an
#   apostrophe is doubled; in "key: value" only the value is quoted, a list item is
#   quoted whole). The result is kept only when the YAML check then passes; otherwise
#   the file is put back exactly as it was and "Fix: not applied" is printed. A value that
#   goes on over a second line therefore stays as it was. With no YAML runtime nothing is
#   changed, since the result could not be checked. A reported line that holds a header value
#   (task, status, created, cwd, branch, head: one-line values read line by line, where
#   quoting could turn a trailing comment into part of the value) is never rewritten: nothing
#   is changed and the output names the lines. Their hints say to reword the value, not to
#   write a "|" block scalar. A " #" in a fixed value becomes part of the text, and the output
#   says so. The file on disk differs from what the writer wrote on the fixed lines, so it
#   must be read again before the next edit.
#
# Clock times (a Hint, never changes the exit code)
#   When the file has a time of day (HH:MM) on some line, one hint prints those line
#   numbers and the current time: a time written from a feel for elapsed time is often
#   off, and the current time next to it shows that at once. RESUME_MEMO_NOW replaces
#   `date '+%F %H:%M'` (for the tests).
#
# Dropped items (a Note, never changes the exit code)
#   A memo that passes (exit 0) is copied to .last-check/<memo file name>, in a directory next to it.
#   The next passing check compares the memo with that copy and names what is in neither the memo nor
#   its archive, by key and line in the copy: each item of the keys in $kept_keys, and any other key
#   that is gone as a whole (a key with nothing in it is still there). It never prints the text. An
#   item counts as still there when at least half of its 4-character pieces are in one item of the
#   memo or the archive, so an item that was shortened to less than half, or that has small changes
#   spread all over it, is named too. When an item is reported, the copy it was in is kept as
#   .last-check/<memo file name>.before, to write the item back from, and the next check compares
#   with the memo as it is now: each loss is reported once.
#   Only a file with a "status:" line is a memo, or one that had the line at its last check. A memo
#   with secret-like text is never copied. A "status: done" memo is compared once more and its copies
#   are deleted, except a .before copy that this last comparison just made. Copies whose memo no
#   longer exists are deleted.
#
# The same script checks an archive file (no header keys, no status).
#
# Environment (mainly for the tests)
#   RESUME_MEMO_YAML    ruby | python | none    force the YAML runtime
#   RESUME_MEMO_PYTHON  python executable to use instead of python3
#   RESUME_MEMO_HINTS   always    run the line scan also when the YAML check passes
#                                 or was not run (to look for false positives)

set -u

mode=check
fix=0
if [ "${1:-}" = "--keys" ]; then
  mode=keys
  shift
elif [ "${1:-}" = "--secrets-only" ]; then
  mode=secrets
  shift
elif [ "${1:-}" = "--fix" ]; then
  fix=1
  shift
fi
file="${1:-}"
if [ -z "$file" ] || [ ! -f "$file" ]; then
  echo "usage: check-memo.sh [--keys|--secrets-only|--fix] <memo.yml>" >&2
  exit 64
fi

py="${RESUME_MEMO_PYTHON:-python3}"

# Keys whose value is a list of plain items. The other list keys (decisions,
# observations, failed, refs) hold mappings by design, so they are not checked.
list_keys="done in_progress next open_questions commands user_instructions"
# The one-line header values of a memo (the first six keys of the template). They are read line by
# line (grep '^status: open', the session-start hook prints the lines), so --fix leaves them alone
# and their hints do not advise a "|" block scalar.
header_keys="task status created cwd branch head"
# The keys whose items stay true while the work goes on, so a missing item is worth a look. Steps
# (in_progress, next), refs, commands and the goal are replaced in normal use.
kept_keys="decisions observations failed open_questions user_instructions"

ruby_check() {
  # shellcheck disable=SC2086
  ruby -ryaml -e '
    d = YAML.load_file(ARGV[0])
    unless d.is_a?(Hash)
      puts "top level is not a mapping"
      exit 1
    end
    bad = []
    ARGV[1..-1].each do |k|
      v = d[k]
      next if v.nil?
      unless v.is_a?(Array)
        bad << "#{k}: expected a list, got #{v.class}"
        next
      end
      v.each_with_index do |x, i|
        bad << "#{k}[#{i}] is #{x.class}, not a string (write the item as `- |`)" unless x.is_a?(String)
      end
    end
    # A " #" in a plain value starts a comment: the load succeeds and the rest
    # of the line is dropped. Block scalars and quoted strings keep it, so a
    # "#" preceded by whitespace that is in the file but not in the parsed
    # strings was swallowed.
    seen = []
    walk = lambda do |o|
      case o
      when Hash then o.each { |k, v| walk.call(k); walk.call(v) }
      when Array then o.each { |v| walk.call(v) }
      when String then seen << o
      end
    end
    walk.call(d)
    hash_re = /(?:^|\s)#/
    raw_n = File.read(ARGV[0], encoding: "UTF-8").scan(hash_re).size
    kept_n = seen.join("\n").scan(hash_re).size
    if raw_n > kept_n
      bad << "#{raw_n - kept_n} of #{raw_n} \" #\" in the file were read as a comment: the text after them is missing from the parsed memo. Write those values as `|` block scalars"
    end
    puts bad unless bad.empty?
    exit(bad.empty? ? 0 : 1)
  ' "$file" $list_keys 2>&1
}

python_check() {
  # shellcheck disable=SC2086
  "$py" -c '
import re, sys, yaml
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = yaml.safe_load(f)
except yaml.YAMLError as e:
    print(e)
    sys.exit(1)
if not isinstance(d, dict):
    print("top level is not a mapping")
    sys.exit(1)
bad = []
for k in sys.argv[2:]:
    v = d.get(k)
    if v is None:
        continue
    if not isinstance(v, list):
        bad.append("%s: expected a list, got %s" % (k, type(v).__name__))
        continue
    for i, x in enumerate(v):
        if not isinstance(x, str):
            bad.append("%s[%d] is %s, not a string (write the item as `- |`)" % (k, i, type(x).__name__))
# A " #" in a plain value starts a comment: the load succeeds and the rest of
# the line is dropped. Block scalars and quoted strings keep it, so a "#"
# preceded by whitespace that is in the file but not in the parsed strings was
# swallowed.
seen = []
def walk(o):
    if isinstance(o, dict):
        for k, v in o.items():
            walk(k)
            walk(v)
    elif isinstance(o, list):
        for v in o:
            walk(v)
    elif isinstance(o, str):
        seen.append(o)
walk(d)
hash_re = re.compile(r"(?:^|\s)#", re.M)
with open(sys.argv[1], encoding="utf-8") as f:
    raw_n = len(hash_re.findall(f.read()))
kept_n = len(hash_re.findall("\n".join(seen)))
if raw_n > kept_n:
    bad.append("%d of %d \" #\" in the file were read as a comment: the text after them is missing from the parsed memo. Write those values as `|` block scalars" % (raw_n - kept_n, raw_n))
if bad:
    print("\n".join(bad))
sys.exit(1 if bad else 0)
' "$file" $list_keys 2>&1
}

ruby_keys() {
  ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).keys.join(",")' "$file"
}

python_keys() {
  "$py" -c '
import sys, yaml
with open(sys.argv[1], encoding="utf-8") as f:
    print(",".join(yaml.safe_load(f).keys()))
' "$file"
}

# Line scan for the Hints. It tracks block scalars and quoted values the way the
# done: count below tracks items: the first "- " line under a top-level key sets
# the item indent, a block scalar's text is indented deeper than its parent, and
# a comment line does not end anything. Bytes are compared (LC_ALL=C), so the
# text can be in any encoding. It prints the line number and the form, not the line.
scan_hints() {
  LC_ALL=C awk -v keys="$list_keys" -v headers="$header_keys" '
    function indent_of(s) { match(s, /^ */); return RLENGTH }
    function hint(t) { printf "Hint: line %d: %s\n", NR, t }
    # index of the quote that closes the string opened before position i, or 0
    function quote_end(s, i, qc,   n, ch) {
      n = length(s)
      while (i <= n) {
        ch = substr(s, i, 1)
        if (qc == dq) {
          if (ch == "\\") { i += 2; continue }
          if (ch == dq) return i
        } else if (ch == sq) {
          if (substr(s, i + 1, 1) != sq) return i
          i++
        }
        i++
      }
      return 0
    }
    # bracket depth after s, starting from depth d
    function flow_depth(s, d,   i, n, ch, e) {
      n = length(s)
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == dq || ch == sq) {
          e = quote_end(s, i + 1, ch)
          if (e == 0) return d
          i = e
        } else if (ch == "[" || ch == "{") d++
        else if (ch == "]" || ch == "}") d--
        else if (ch == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[ \t]/)) return d
      }
      return d
    }
    # v is the text after "key:" or "- "; kcol is the column its block scalar text must be deeper than
    function value(v, kcol,   c, h, body) {
      if (v == "") return
      c = substr(v, 1, 1)
      if (c == dq || c == sq) {
        if (quote_end(v, 2, c) == 0) q = c
        return
      }
      if (c == "[" || c == "{") { fd = flow_depth(v, 0); return }
      if (v ~ /^[|>][-+0-9]*([ \t]+#.*)?[ \t]*$/) { blk = 1; blk_ind = kcol; return }
      h = 0
      if (c == "#") h = 1
      else if (match(v, /[ \t]#/)) h = RSTART + 1
      body = h ? substr(v, 1, h - 1) : v
      if (h) hint(hdr ? t_hash_hdr : t_hash)
      if (body ~ /:([ \t]|$)/) hint(hdr ? t_colon_hdr : t_colon)
    }
    BEGIN {
      dq = sprintf("%c", 34); sq = sprintf("%c", 39)
      t_colon = "a plain value contains \": \" (or ends with \":\"). YAML reads it as a nested mapping or stops with a syntax error. Write the value as a \"|\" block scalar."
      t_hash = "a plain value contains \" #\". YAML reads the rest of the line as a comment and drops it. Write the value as a \"|\" block scalar."
      t_label = "a plain list item starts with a label followed by \":\". YAML reads the item as a mapping, not as a string. Write the item as \"- |\"."
      # A header value stays on one line: a "|" block scalar would leave the line without the value.
      t_colon_hdr = "a plain value contains \": \" (or ends with \":\"). YAML reads it as a nested mapping or stops with a syntax error. This is a one-line header value: reword it so that it has no \": \". Do not write it as a \"|\" block scalar."
      t_hash_hdr = "a plain value contains \" #\". YAML reads the rest of the line as a comment and drops it. This is a one-line header value: delete the comment or reword the value. Do not write it as a \"|\" block scalar."
      n = split(headers, hk, " ")
      for (i = 1; i <= n; i++) header[hk[i]] = 1
      item_ind = -1
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (blk) {
        if (line ~ /^[ \t]*$/) next
        if (indent_of(line) > blk_ind) next
        blk = 0
      }
      if (q != "") {
        if (quote_end(line, 1, q) > 0) q = ""
        next
      }
      if (fd > 0) { fd = flow_depth(line, fd); next }
      ind = indent_of(line)
      r = substr(line, ind + 1)
      if (r == "" || r ~ /^#/ || r ~ /^(---|\.\.\.)([ \t]|$)/) next
      col = ind; dash = ind; isitem = 0
      while (r ~ /^-([ \t]|$)/) {
        isitem = 1
        dash = col
        rest = substr(r, 2)
        match(rest, /^[ \t]*/)
        col += 1 + RLENGTH
        r = substr(rest, RLENGTH + 1)
      }
      hdr = 0
      if (ind == 0 && !isitem) {
        k = r
        sub(/:.*/, "", k)
        in_list_key = (index(" " keys " ", " " k " ") > 0)
        hdr = (k in header)
        item_ind = -1
      }
      top = 0
      if (isitem && in_list_key) {
        if (item_ind < 0) item_ind = ind
        top = (ind == item_ind)
      }
      if (r == "") next
      c = substr(r, 1, 1)
      if (c == dq || c == sq || c == "[" || c == "{") { value(r, isitem ? dash : ind); next }
      if (match(r, /:([ \t]|$)/)) {
        if (top) hint(t_label)
        v = substr(r, RSTART + 1)
        sub(/^[ \t]+/, "", v)
        value(v, col)
      } else {
        value(r, isitem ? dash : ind)
      }
    }
  ' "$file"
}

run_yaml_check() {
  case "$runtime" in
    ruby) ruby_check ;;
    python) python_check ;;
  esac
}

# The reported lines as "N:form" pairs, comma-separated. A line with several hints
# gets one pair: "label" (the whole item is the value) wins over "plain".
fix_spec() {
  printf '%s\n' "$1" | awk '
    /^Hint: line [0-9]+:/ {
      n = $3; sub(/:$/, "", n)
      f = index($0, "starts with a label") ? "label" : "plain"
      if (form[n] != "label") form[n] = f
      if (!(n in seen)) { seen[n] = 1; order[++cnt] = n }
    }
    END { for (i = 1; i <= cnt; i++) printf "%s%s:%s", (i > 1 ? "," : ""), order[i], form[order[i]] }
  '
}

# The file with the lines of <spec> rewritten; the other lines are copied as they are.
fix_lines() {
  LC_ALL=C awk -v spec="$1" -v headers="$header_keys" '
    BEGIN {
      dq = sprintf("%c", 34); sq = sprintf("%c", 39)
      n = split(spec, parts, ",")
      for (i = 1; i <= n; i++) { split(parts[i], kv, ":"); form[kv[1]] = kv[2] }
      # A reported line with a header key is never rewritten: the line number goes to stderr
      # and the line is copied as it is.
      n = split(headers, hk, " ")
      for (i = 1; i <= n; i++) header[hk[i]] = 1
    }
    {
      if (!(NR in form)) { print; next }
      line = $0; cr = ""
      if (line ~ /\r$/) { cr = "\r"; sub(/\r$/, "", line) }
      match(line, /^[ \t]*(-[ \t]+)*/)
      prefix = substr(line, 1, RLENGTH); rest = substr(line, RLENGTH + 1)
      key = ""; val = rest
      c = substr(rest, 1, 1)
      if (form[NR] != "label" && c != dq && c != sq && index(" #[{|>&*!%@`,?-:", c) == 0 && match(rest, /^[^:]*:([ \t]+|$)/)) {
        key = substr(rest, 1, RLENGTH); val = substr(rest, RLENGTH + 1)
      }
      if (prefix == "" && key != "") {
        k = key; sub(/:.*/, "", k)
        if (k in header) { print NR > "/dev/stderr"; print $0; next }
      }
      sub(/[ \t]+$/, "", val)
      gsub(sq, sq sq, val)
      print prefix key sq val sq cr
    }
  ' "$file"
}

fix_note=""
# Quote the reported plain values and keep the result only when the check then passes.
apply_fix() {
  local hints spec backup candidate out status lines refused
  hints=$(scan_hints)
  [ -n "$hints" ] || return 0
  spec=$(fix_spec "$hints")
  lines=$(printf '%s' "$spec" | tr ',' '\n' | sed 's/:.*//' | paste -sd, -)
  backup=$(mktemp)
  candidate=$(mktemp)
  cp "$file" "$backup"
  refused=$(fix_lines "$spec" 2>&1 > "$candidate" | paste -sd, -)
  if [ -n "$refused" ]; then
    # A header value with a ": " or " #" is a one-line value read line by line, and quoting could turn a trailing
    # comment into part of it: leave the wording to the writer.
    fix_note="Fix: not applied. Line(s) $refused hold a header value (${header_keys// /, }). Fix it by hand: reword the value so that it has no \": \" and no \" #\", and keep it on one line, not as a | block scalar. Nothing was changed."
    rm -f "$backup" "$candidate"
    return 0
  fi
  cat "$candidate" > "$file"
  out=$(run_yaml_check)
  status=$?
  if [ "$status" -eq 0 ]; then
    yaml_out="$out"
    yaml_status=0
    case "$lines" in
      *,*) fix_note="Fixed: lines $lines. The plain values on them are now single-quoted." ;;
      *) fix_note="Fixed: line $lines. The plain value on it is now single-quoted." ;;
    esac
    case "$hints" in
      *'contains " #"'*) fix_note="$fix_note A \" #\" in a fixed value is kept as text, not read as a comment: take it out by hand if it was meant as one." ;;
    esac
    fix_note="$fix_note The file on disk differs from what you wrote there: read it again before you edit it."
  else
    cat "$backup" > "$file"
    fix_note="Fix: not applied. Quoting line(s) $lines did not make the check pass, so the memo is as you wrote it. Fix it by hand."
  fi
  rm -f "$backup" "$candidate"
}

# One hint when the file has a time of day (HH:MM): the line numbers and the current time.
clock_hint() {
  local lines now
  lines=$(LC_ALL=C grep -n -E '(^|[^0-9:.])([01]?[0-9]|2[0-3]):[0-5][0-9]([^0-9]|$)' "$file" | cut -d: -f1 | paste -sd, -)
  [ -n "$lines" ] || return 0
  now="${RESUME_MEMO_NOW:-$(date '+%F %H:%M')}"
  echo "Hint: clock times at lines $lines (now: $now). A time written from a feel for elapsed time is often off: take it from \`date\`, or write no time."
}

# The items of memo $1 that are in neither memo $2 nor archive $3 (which may not exist), one per line:
# "<key> <line in $1> <1 if the key itself is gone, else 0>". A key outside $kept_keys counts only
# when it is gone from $2, and a header key then counts whatever its value is: a short value such as
# "main" is easily found somewhere else.
# Items are read from the parse tree, not from loaded values, so a date or a number is compared as it is written.
ruby_dropped() {
  ruby -ryaml -rset -e '
    HEADERS = ARGV[3].split
    KEPT = ARGV[4].split
    def text(n)
      return n.value if n.is_a?(Psych::Nodes::Scalar)
      kids = n.children || []
      kids = kids.each_slice(2).map(&:last) if n.is_a?(Psych::Nodes::Mapping)
      kids.map { |c| text(c) }.join(" ")
    end
    def entries(path)
      root = Psych.parse(File.read(path, encoding: "UTF-8"))
      root = root && root.root
      root.is_a?(Psych::Nodes::Mapping) ? root.children.each_slice(2).to_a : []
    end
    def items(entries)
      entries.flat_map do |k, v|
        next [] if HEADERS.include?(k.value)
        list = v.is_a?(Psych::Nodes::Sequence) ? v.children.map { |c| [c, c] } : [[k, v]]
        list.map { |at, n| [k.value, at.start_line + 1, text(n).gsub(/\s+/, " ").strip] }
      end.reject { |_, _, t| t.empty? }
    end
    def pieces(t)
      t.size < 4 ? Set[t] : (0..t.size - 4).map { |i| t[i, 4] }.to_set
    end
    memo = entries(ARGV[1])
    now = items(memo)
    archive = begin
      File.file?(ARGV[2]) ? items(entries(ARGV[2])) : []
    rescue StandardError, SyntaxError
      []
    end
    keys = memo.map { |k, _| k.value }.to_set
    texts = (now + archive).map(&:last)
    exact = texts.to_set
    pool = nil
    before = entries(ARGV[0])
    before.each do |k, _|
      puts "#{k.value} #{k.start_line + 1} 1" if HEADERS.include?(k.value) && !keys.include?(k.value)
    end
    items(before).each do |key, line, t|
      next if exact.include?(t) || (keys.include?(key) && !KEPT.include?(key))
      pool ||= texts.map { |x| pieces(x) }
      mine = pieces(t)
      next if pool.any? { |other| mine.count { |x| other.include?(x) } * 2 >= mine.size }
      puts "#{key} #{line} #{keys.include?(key) ? 0 : 1}"
    end
  ' "$1" "$2" "$3" "$header_keys" "$kept_keys"
}

python_dropped() {
  PYTHONIOENCODING=utf-8 "$py" -c '
import os, re, sys, yaml
headers = sys.argv[4].split()
kept = sys.argv[5].split()
def text(n):
    if isinstance(n, yaml.ScalarNode):
        return n.value
    if isinstance(n, yaml.MappingNode):
        return " ".join(text(v) for _, v in n.value)
    return " ".join(text(c) for c in n.value)
def entries(path):
    with open(path, encoding="utf-8") as f:
        root = yaml.compose(f, Loader=yaml.SafeLoader)
    return root.value if isinstance(root, yaml.MappingNode) else []
def items(entries):
    out = []
    for k, v in entries:
        if k.value in headers:
            continue
        pairs = [(c, c) for c in v.value] if isinstance(v, yaml.SequenceNode) else [(k, v)]
        for at, n in pairs:
            t = re.sub(r"\s+", " ", text(n)).strip()
            if t:
                out.append((k.value, at.start_mark.line + 1, t))
    return out
def pieces(t):
    return {t} if len(t) < 4 else {t[i:i + 4] for i in range(len(t) - 3)}
memo = entries(sys.argv[2])
now = items(memo)
try:
    archive = items(entries(sys.argv[3])) if os.path.isfile(sys.argv[3]) else []
except (yaml.YAMLError, OSError, ValueError):
    archive = []
keys = {k.value for k, _ in memo}
texts = [t for _, _, t in now + archive]
exact = set(texts)
pool = None
before = entries(sys.argv[1])
for k, _ in before:
    if k.value in headers and k.value not in keys:
        print(k.value, k.start_mark.line + 1, 1)
for key, line, t in items(before):
    if t in exact or (key in keys and key not in kept):
        continue
    if pool is None:
        pool = [pieces(x) for x in texts]
    mine = pieces(t)
    if any(len(mine & other) * 2 >= len(mine) for other in pool):
        continue
    print(key, line, 0 if key in keys else 1)
' "$1" "$2" "$3" "$header_keys" "$kept_keys"
}

# Compare the memo with the copy of its last passing check, then keep a copy of it as it is now.
# Prints a Note when an item was dropped. Runs only for a memo that passed.
note_dropped() {
  local dir name copies last dropped where count f
  dir=$(dirname "$file")
  name=$(basename "$file")
  copies="$dir/.last-check"
  last="$copies/$name"
  # Only a memo has a status line. A file with a copy was a memo at its last check and has lost the line.
  grep -q '^status:' "$file" || [ -f "$last" ] || return 0
  # The copies hold what the memos hold, so they go when the memo goes.
  for f in "$copies"/*; do
    [ -f "$f" ] || continue
    where=$(basename "$f")
    [ -f "$dir/$where" ] || [ -f "$dir/${where%.before}" ] || rm -f "$f"
  done
  dropped=""
  if [ -f "$last" ]; then
    dropped=$("${runtime}_dropped" "$last" "$file" "$dir/done/$name" 2>/dev/null)
  fi
  if [ -n "$dropped" ]; then
    mv -f "$last" "$last.before"
    count=$(printf '%s\n' "$dropped" | wc -l | tr -d ' ')
    where=$(printf '%s\n' "$dropped" | awk '
      !($1 in lines) { order[++n] = $1 }
      # Not "lines[$1] = ($1 in lines) ? ...": mawk creates the element before it tests it.
      { lines[$1] = lines[$1] (many[$1]++ ? ", " : "") $2; gone[$1] = $3 }
      END {
        for (i = 1; i <= n; i++) {
          k = order[i]
          printf "%s%s (line%s %s%s)", (i > 1 ? ", " : ""), k, (many[k] > 1 ? "s" : ""), lines[k], (gone[k] ? "; the whole key is gone" : "")
        }
      }')
    echo "Note: $count item(s) of the last checked version are in neither this memo nor its archive: $where. The lines are those of $last.before, the version before this one. Read them there. Write back what was lost by mistake, and move what is finished to the archive. Leave out only what is no longer true, or what the memo still says in other words."
  fi
  if grep -q '^status: open[[:space:]]*$' "$file"; then
    # umask: the copies are for this user only, whatever the memo directory allows.
    (umask 077 && mkdir -p "$copies" && cp "$file" "$last") 2>/dev/null ||
      echo "Note: could not keep a copy in $copies, so the next check cannot name dropped items."
  else
    rm -f "$last"
    [ -n "$dropped" ] || rm -f "$last.before"
    rmdir "$copies" 2>/dev/null
  fi
}

runtime="${RESUME_MEMO_YAML:-auto}"
if [ "$runtime" = auto ]; then
  if command -v ruby >/dev/null 2>&1; then
    runtime=ruby
  elif command -v "$py" >/dev/null 2>&1 && "$py" -c 'import yaml' >/dev/null 2>&1; then
    runtime=python
  else
    runtime=none
  fi
fi

# --secrets-only never loads the file as YAML, so it needs no runtime.
[ "$mode" = secrets ] && runtime=skip

if [ "$mode" = keys ]; then
  case "$runtime" in
    ruby) ruby_keys ;;
    python) python_keys ;;
    *) echo "no ruby, and no python3 with PyYAML: keys not listed" >&2; exit 3 ;;
  esac
  exit $?
fi

case "$runtime" in
  ruby) yaml_out=$(ruby_check); yaml_status=$?; yaml_label=ruby ;;
  python) yaml_out=$(python_check); yaml_status=$?; yaml_label=python ;;
  *) yaml_out=""; yaml_status=3; yaml_label=none ;;
esac
if [ "$yaml_status" -ne 0 ] && [ "$yaml_status" -ne 3 ]; then
  yaml_status=1
fi
# --fix runs only on a memo whose check failed, and never without a runtime to check the result with.
if [ "$fix" -eq 1 ] && [ "$yaml_status" -eq 1 ]; then
  apply_fix
fi

secret_hits=""
# scan <name> <extended regex> [grep flag]; records pattern name and line numbers only.
scan() {
  local lines
  lines=$(LC_ALL=C grep -n -E ${3:+"$3"} -e "$2" "$file" | head -3 | cut -d: -f1 | tr '\n' ',' | sed 's/,$//')
  if [ -n "$lines" ]; then
    secret_hits="${secret_hits}  $1 (line ${lines})"$'\n'
  fi
}
scan "PEM private key" '-----BEGIN [A-Z ]*PRIVATE KEY-----'
scan "GitHub token" '(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{20,})'
scan "Slack token" 'xox[abprs]-[A-Za-z0-9-]{10,}'
scan "AWS access key ID" 'AKIA[0-9A-Z]{16}'
scan "API key (sk- prefix)" 'sk-[A-Za-z0-9_-]{20,}'
scan "URL with embedded credentials" '[A-Za-z][A-Za-z0-9+.-]*://[^/[:space:]:@]+:[^@[:space:]]+@'
scan "Bearer token" '[Bb]earer [A-Za-z0-9._~+/=-]{20,}'
scan "Secret-like assignment" "(api[_-]?key|secret|passw(or)?d|token)[A-Za-z0-9_]*[\"']?[[:space:]]*[:=][[:space:]]*[\"']?[A-Za-z0-9/+_.=-]{12,}" -i

if [ "$mode" = secrets ]; then
  if [ -n "$secret_hits" ]; then
    echo "Possible secrets (remove the value, keep only the name):"
    printf '%s' "$secret_hits"
    exit 2
  fi
  exit 0
fi

case "$yaml_status" in
  0) echo "YAML: ok ($yaml_label)" ;;
  1) echo "YAML: FAILED ($yaml_label)"; printf '%s\n' "$yaml_out" ;;
  3) echo "YAML: NOT CHECKED (no ruby, and no python3 with PyYAML)" ;;
esac
if [ "$yaml_status" -eq 1 ] || [ "${RESUME_MEMO_HINTS:-}" = always ]; then
  scan_hints
fi
[ -z "$fix_note" ] || printf '%s\n' "$fix_note"
clock_hint

# Count the top-level items under "done:" in an open memo. The first "- " line
# under the key sets the item indent, and only "- " lines at that indent count:
# the text of a block scalar is indented deeper than its item, so a "- " inside
# it is not counted. A comment at column 0 does not end the list.
if grep -q '^status: open[[:space:]]*$' "$file"; then
  done_count=$(awk '
    /^done:/ { f = 1; ind = ""; next }
    /^[^[:space:]#-]/ { f = 0 }
    f && /^ *- / { match($0, /^ */); if (ind == "") ind = RLENGTH; if (RLENGTH == ind) n++ }
    END { print n + 0 }
  ' "$file")
  if [ "$done_count" -gt 0 ]; then
    echo "Note: done: holds $done_count item(s). Finished items belong in the archive (done/<memo file name>), not in an open memo."
  fi
fi
if [ -n "$secret_hits" ]; then
  echo "Possible secrets (remove the value, keep only the name):"
  printf '%s' "$secret_hits"
fi

if [ "$yaml_status" -eq 1 ]; then
  exit 1
elif [ -n "$secret_hits" ]; then
  exit 2
elif [ "$yaml_status" -eq 3 ]; then
  exit 3
fi
note_dropped
exit 0
