#!/usr/bin/env bash
# Check a resume memo right after writing it.
#
#   check-memo.sh <memo.yml>          load check, list-item check, secret scan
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
# The same script checks an archive file (no header keys, no status).
#
# Environment (mainly for the tests)
#   RESUME_MEMO_YAML    ruby | python | none    force the YAML runtime
#   RESUME_MEMO_PYTHON  python executable to use instead of python3
#   RESUME_MEMO_HINTS   always    run the line scan also when the YAML check passes
#                                 or was not run (to look for false positives)

set -u

mode=check
if [ "${1:-}" = "--keys" ]; then
  mode=keys
  shift
elif [ "${1:-}" = "--secrets-only" ]; then
  mode=secrets
  shift
fi
file="${1:-}"
if [ -z "$file" ] || [ ! -f "$file" ]; then
  echo "usage: check-memo.sh [--keys|--secrets-only] <memo.yml>" >&2
  exit 64
fi

py="${RESUME_MEMO_PYTHON:-python3}"

# Keys whose value is a list of plain items. The other list keys (decisions,
# observations, failed, refs) hold mappings by design, so they are not checked.
list_keys="done in_progress next open_questions commands user_instructions"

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
  LC_ALL=C awk -v keys="$list_keys" '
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
      if (h) hint(t_hash)
      if (body ~ /:([ \t]|$)/) hint(t_colon)
    }
    BEGIN {
      dq = sprintf("%c", 34); sq = sprintf("%c", 39)
      t_colon = "a plain value contains \": \" (or ends with \":\"). YAML reads it as a nested mapping or stops with a syntax error. Write the value as a \"|\" block scalar."
      t_hash = "a plain value contains \" #\". YAML reads the rest of the line as a comment and drops it. Write the value as a \"|\" block scalar."
      t_label = "a plain list item starts with a label followed by \":\". YAML reads the item as a mapping, not as a string. Write the item as \"- |\"."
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
      if (ind == 0 && !isitem) {
        k = r
        sub(/:.*/, "", k)
        in_list_key = (index(" " keys " ", " " k " ") > 0)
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
exit 0
