#!/usr/bin/env bash
# CI smoke for bloodstack-lint: CLI exit codes, README example output
# verbatim, own-source lint/format cleanliness, the Blood toolchain as
# an independent oracle for formatted output, and a clean consumer
# package using the library through a path dependency.
set -u
export PATH="$HOME/.blood/bin:$PATH"
BLOOD_BIN="${BLOOD_BIN:-blood}"
cd "$(dirname "$0")" || exit 1
TMP="$(mktemp -d "${TMPDIR:-/tmp}/bloodstack-lint-smoke.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fails=0
expect_rc() { # wanted label command...
  local want="$1" label="$2"; shift 2
  "$@" > "$TMP/out.txt" 2> "$TMP/err.txt"
  local rc=$?
  if [ "$rc" -ne "$want" ]; then
    echo "SMOKE FAIL: $label: exit $rc, want $want"
    cat "$TMP/out.txt" "$TMP/err.txt"
    fails=$((fails+1))
  else
    echo "ok: $label (exit $rc)"
  fi
}

(cd examples && timeout 300 "$BLOOD_BIN" build -o "$TMP/bloodstack-lint") || {
  echo "SMOKE FAIL: building CLI from examples/"; exit 1; }
CLI="$TMP/bloodstack-lint"

expect_rc 0 "--version" "$CLI" --version
grep -qx "bloodstack-lint 0.2.0" "$TMP/out.txt" || { echo "SMOKE FAIL: version text"; fails=$((fails+1)); }
expect_rc 0 "--help" "$CLI" --help
expect_rc 2 "--help with other args is usage error" "$CLI" --help examples/messy.txt
expect_rc 2 "conflicting modes --write --check" "$CLI" --write --check examples/messy.txt
expect_rc 2 "unknown option" "$CLI" --nope
expect_rc 2 "missing file" "$CLI" does-not-exist.blood
expect_rc 2 "--write stdin refused" "$CLI" --write -
expect_rc 2 "--indent above bound refused" "$CLI" --indent 17 examples/messy.txt
expect_rc 2 "--max-line-length above bound refused" \
  "$CLI" --max-line-length 100001 examples/messy.txt
# An option-shaped file name after -- is a file, not configuration:
# it must not suppress the marker diagnostic in itself.
printf '// TODO x\npub fn f() -> u64 { 1 }\n' > "$TMP/--allow-todo"
(cd "$TMP" && "$CLI" -- --allow-todo > out.txt 2>&1); rc=$?
[ "$rc" -eq 1 ] && grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: -- separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# README example, verbatim diagnostics and formatted output.
expect_rc 1 "lint examples/messy.txt" "$CLI" examples/messy.txt
cat > "$TMP/expected-diags.txt" <<'EOF'
examples/messy.txt:3:14: warning [brace-spacing] put a space before `{`
examples/messy.txt:5:5: warning [unused-variable] variable `unused_thing` is never used
examples/messy.txt:5:21: warning [trailing-whitespace] trailing whitespace
examples/messy.txt:6:4: warning [todo-comment] TODO comment left in source
EOF
diff -u "$TMP/expected-diags.txt" "$TMP/out.txt" || { echo "SMOKE FAIL: messy diagnostics drifted from README"; fails=$((fails+1)); }
expect_rc 0 "--format examples/messy.txt" "$CLI" --format examples/messy.txt
cat > "$TMP/expected-formatted.txt" <<'EOF'
namespace app

pub fn main() {
    let total = 1 + 2
    let unused_thing = 2
    // TODO print the total
    std.sys.Stdio.write_out("${total}\n")
}
EOF
diff -u "$TMP/expected-formatted.txt" "$TMP/out.txt" || { echo "SMOKE FAIL: formatted output drifted from README"; fails=$((fails+1)); }

# stdin, both spellings; clean vs diagnostics vs --check.
printf 'pub fn f() -> u64 { 1 }\n' | "$CLI" > "$TMP/out.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] || { echo "SMOKE FAIL: clean stdin exit $rc"; fails=$((fails+1)); }
printf 'let a=1\n' | "$CLI" - > "$TMP/out.txt" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q '<stdin>' "$TMP/out.txt" || { echo "SMOKE FAIL: dash stdin diagnostics"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf 'let a=1\n' | "$CLI" --check > "$TMP/out.txt" 2>&1; rc=$?
[ "$rc" -eq 1 ] || { echo "SMOKE FAIL: --check unformatted stdin exit $rc"; fails=$((fails+1)); }
printf 'pub fn f() -> u64 { 1 }\n' | "$CLI" --check > "$TMP/out.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] || { echo "SMOKE FAIL: --check formatted stdin exit $rc"; fails=$((fails+1)); }

# --write then --check on a copy.
cp examples/messy.txt "$TMP/messy-copy.txt"
expect_rc 0 "--write copy" "$CLI" --write "$TMP/messy-copy.txt"
expect_rc 0 "--check written copy" "$CLI" --check "$TMP/messy-copy.txt"
diff -u "$TMP/expected-formatted.txt" "$TMP/messy-copy.txt" || { echo "SMOKE FAIL: --write content"; fails=$((fails+1)); }

# Round 3 vectors: a symlink to a directory is not written through,
# a config file next to the source changes nothing, suppression
# comments do not suppress, and match bindings are linted.
mkdir -p "$TMP/targetdir"
ln -s "$TMP/targetdir" "$TMP/dirlink"
expect_rc 2 "--write symlink to directory refused" "$CLI" --write "$TMP/dirlink"
[ -L "$TMP/dirlink" ] || { echo "SMOKE FAIL: dirlink replaced"; fails=$((fails+1)); }
printf 'let a=1\n' > "$TMP/real-target.txt"
ln -s "$TMP/real-target.txt" "$TMP/filelink"
expect_rc 2 "--write symlink to file refused" "$CLI" --write "$TMP/filelink"
[ -L "$TMP/filelink" ] && grep -qx 'let a=1' "$TMP/real-target.txt" \
  || { echo "SMOKE FAIL: filelink followed or replaced"; fails=$((fails+1)); }
# Package lint: a helper used from another FILE is not unused;
# alone it is. Reflow splits a long call only when asked.
printf 'fn helper() -> u64 { 1 }\n' > "$TMP/pkg-a.blood"
printf 'pub fn main() -> u64 { helper() }\n' > "$TMP/pkg-b.blood"
expect_rc 0 "package helper used cross file" \
  "$CLI" --unused-functions "$TMP/pkg-a.blood" "$TMP/pkg-b.blood"
expect_rc 1 "helper alone is unused" \
  "$CLI" --unused-functions "$TMP/pkg-a.blood"
expect_rc 2 "--reflow in lint mode refused" "$CLI" --reflow "$TMP/pkg-a.blood"
printf 'pub fn main() -> u64 {\n    compute(alpha_value, beta_value, gamma_value, delta_value)\n}\n' \
  > "$TMP/long.blood"
expect_rc 0 "--format --reflow splits long call" \
  "$CLI" --format --reflow --max-line-length 40 "$TMP/long.blood"
awk 'length > 40 { bad=1 } END { exit bad }' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: reflow line over limit"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf 'allow_todo = true\n' > "$TMP/bloodstack-lint.toml"
printf '// TODO x\npub fn f() -> u64 { 1 }\n' > "$TMP/todo.blood"
(cd "$TMP" && "$CLI" todo.blood > out.txt 2>&1); rc=$?
[ "$rc" -eq 1 ] && grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: config file must be ignored"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// lint: ignore unused-variable\npub fn f() -> u64 {\n    let lonely = 1\n    1\n}\n' > "$TMP/suppress.blood"
expect_rc 1 "suppression comment does not suppress" "$CLI" "$TMP/suppress.blood"
grep -q 'unused-variable' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: suppression comment"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf 'pub fn f(opt: Option<u64>) -> u64 {\n    match opt {\n        .Some(myValue) => 1,\n        .None => 0,\n    }\n}\n' > "$TMP/match.blood"
expect_rc 1 "match binding linted" "$CLI" "$TMP/match.blood"
grep -q 'unused-variable' "$TMP/out.txt" && grep -q 'naming' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: match binding diagnostics"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf 'let a=1\n' | "$CLI" --format - > "$TMP/out.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] && grep -qx 'let a = 1' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: --format dash stdin"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 4 vectors: homoglyph markers, display-width line length,
# layer naming, and a layer/view toolchain oracle.
printf '// \xef\xbc\xb4\xef\xbc\xaf\xef\xbc\xa4\xef\xbc\xaf x\npub fn f() -> u64 { 1 }\n' \
  > "$TMP/homoglyph.blood"
expect_rc 1 "fullwidth homoglyph marker linted" "$CLI" "$TMP/homoglyph.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: homoglyph marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// \xe4\xbd\xa0\xe5\xa5\xbd\xe4\xb8\x96\xe7\x95\x8c\n' > "$TMP/wide.blood"
expect_rc 0 "wide line clean by codepoints" \
  "$CLI" --max-line-length 10 "$TMP/wide.blood"
expect_rc 1 "wide line flagged by display width" \
  "$CLI" --display-width --max-line-length 10 "$TMP/wide.blood"
grep -q 'display columns' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: display width message"; cat "$TMP/out.txt"; fails=$((fails+1)); }
expect_rc 2 "--display-width with --format refused" \
  "$CLI" --display-width --format "$TMP/wide.blood"
cat > "$TMP/layer.blood" <<'EOF'
pub service Clock {
    fn now() -> u64
}
pub layer systemClock(move seedValue: u64): Clock {
    fn now() -> u64 { seedValue }
}
EOF
expect_rc 1 "layer name and state parameter linted" "$CLI" "$TMP/layer.blood"
[ "$(grep -c 'naming' "$TMP/out.txt")" -eq 2 ] \
  || { echo "SMOKE FAIL: layer naming count"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 5 vectors: separator and Coptic markers, a family emoji
# grapheme cluster in display-width mode, unused layer state, and
# a zero-width flood that must not flood the report.
printf '// T.O.D.O x\npub fn f() -> u64 { 1 }\n' > "$TMP/separator.blood"
expect_rc 1 "separator marker linted" "$CLI" "$TMP/separator.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: separator marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// what to do next\npub fn f() -> u64 { 1 }\n' > "$TMP/prose.blood"
expect_rc 0 "separator prose stays clean" "$CLI" "$TMP/prose.blood"
printf '// \xe2\xb2\xa6\xe2\xb2\x9e\xe2\xb2\x86\xe2\xb2\x9e x\npub fn f() -> u64 { 1 }\n' \
  > "$TMP/coptic.blood"
expect_rc 1 "Coptic homoglyph marker linted" "$CLI" "$TMP/coptic.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Coptic marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// \xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9\xe2\x80\x8d\xf0\x9f\x91\xa7\n' \
  > "$TMP/family.blood"
expect_rc 0 "family emoji clean by display width" \
  "$CLI" --display-width --max-line-length 5 "$TMP/family.blood"
expect_rc 1 "family emoji flagged by codepoints" \
  "$CLI" --max-line-length 5 "$TMP/family.blood"
grep -q 'line-too-long' "$TMP/out.txt" \
  && ! grep -q 'unicode-control' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: family emoji joiner"; cat "$TMP/out.txt"; fails=$((fails+1)); }
cat > "$TMP/layer-state.blood" <<'EOF'
pub service Clock {
    fn now() -> u64
}
pub layer FixedClock(seed_value: u64): Clock {
    fn now() -> u64 { 1 }
}
EOF
expect_rc 1 "unused layer state linted" "$CLI" "$TMP/layer-state.blood"
grep -q 'layer state parameter' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: unused layer state"; cat "$TMP/out.txt"; fails=$((fails+1)); }
{ printf '// '
  i=0
  while [ "$i" -lt 100 ]; do printf 'a\xe2\x80\x8b'; i=$((i+1)); done
  printf '\n'
} > "$TMP/flood.blood"
expect_rc 1 "zero-width flood linted" "$CLI" "$TMP/flood.blood"
grep -q '80 more on this line' "$TMP/out.txt" \
  && [ "$(wc -l < "$TMP/out.txt")" -le 22 ] \
  || { echo "SMOKE FAIL: zero-width flood cap"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 6 vectors: a Lisu marker, a fullwidth-colon separator,
# an invisible operator, a control character, and a marker per
# line that must not flood the report across lines.
printf '// \xea\x93\x94\xea\x93\xb3\xea\x93\x93\xea\x93\xb3 x\npub fn f() -> u64 { 1 }\n' \
  > "$TMP/lisu.blood"
expect_rc 1 "Lisu homoglyph marker linted" "$CLI" "$TMP/lisu.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Lisu marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// T\xef\xbc\x9aO\xef\xbc\x9aD\xef\xbc\x9aO x\npub fn f() -> u64 { 1 }\n' \
  > "$TMP/fwcolon.blood"
expect_rc 1 "fullwidth colon separator linted" "$CLI" "$TMP/fwcolon.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: fullwidth colon separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// a\xe2\x81\xa1b\npub fn f() -> u64 { 1 }\n' > "$TMP/invisible.blood"
expect_rc 1 "invisible operator linted" "$CLI" "$TMP/invisible.blood"
grep -q 'unicode-control' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: invisible operator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// a\033[31mb\npub fn f() -> u64 { 1 }\n' > "$TMP/control.blood"
expect_rc 1 "control character linted" "$CLI" "$TMP/control.blood"
grep -q 'control character in source' "$TMP/out.txt" \
  && ! grep -q "$(printf '\033')" "$TMP/out.txt" \
  || { echo "SMOKE FAIL: control character"; cat "$TMP/out.txt"; fails=$((fails+1)); }
i=0
: > "$TMP/marker-flood.blood"
while [ "$i" -lt 150 ]; do
  printf '// TODO x\n' >> "$TMP/marker-flood.blood"
  i=$((i+1))
done
expect_rc 1 "marker flood linted" "$CLI" "$TMP/marker-flood.blood"
grep -q '50 more in this file' "$TMP/out.txt" \
  && [ "$(wc -l < "$TMP/out.txt")" -le 101 ] \
  || { echo "SMOKE FAIL: marker flood cap"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 7 vectors: a Runic marker, curly-quote and arrow
# separators, a format character and a line separator splitting
# a marker, and a marker flood past the generation buffer that
# must still report the exact remainder.
printf '// \xe1\x9b\x8f\xe1\x9b\x9f\xe1\x9b\x9e\xe1\x9b\x9f x\n' \
  > "$TMP/runic.blood"
expect_rc 1 "Runic homoglyph marker linted" "$CLI" "$TMP/runic.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Runic marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// T\xe2\x80\x99O\xe2\x80\x99D\xe2\x80\x99O x\n' \
  > "$TMP/curly.blood"
expect_rc 1 "curly quote separator linted" "$CLI" "$TMP/curly.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: curly quote separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// T\xe2\x86\x92O\xe2\x86\x92D\xe2\x86\x92O x\n' \
  > "$TMP/arrow.blood"
expect_rc 1 "arrow separator linted" "$CLI" "$TMP/arrow.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: arrow separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// T\xd8\x80ODO x\n' > "$TMP/format-char.blood"
expect_rc 1 "format character split linted" \
  "$CLI" "$TMP/format-char.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  && grep -q 'unicode-control' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: format character split"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '// T\xe2\x80\xa8ODO x\n' > "$TMP/line-sep.blood"
expect_rc 1 "line separator split linted" "$CLI" "$TMP/line-sep.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  && grep -q 'unicode-control' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: line separator split"; cat "$TMP/out.txt"; fails=$((fails+1)); }
i=0
: > "$TMP/generation-flood.blood"
while [ "$i" -lt 1500 ]; do
  printf '// TODO x\n' >> "$TMP/generation-flood.blood"
  i=$((i+1))
done
expect_rc 1 "generation flood linted" \
  "$CLI" "$TMP/generation-flood.blood"
grep -q '1400 more in this file' "$TMP/out.txt" \
  && [ "$(wc -l < "$TMP/out.txt")" -le 101 ] \
  || { echo "SMOKE FAIL: generation flood cap"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 8 vectors: a Deseret marker, an Arabic-Indic digit
# spelling, astral punctuation and private-use separators,
# and an Indic combining split.
printf '\x2f\x2f\x20\xf0\x90\x90\x93\xf0\x90\x90\x84\xf0\x90\x90\x94\xf0\x90\x90\x84\x20\x78\x0a' \
  > "$TMP/deseret.blood"
expect_rc 1 "Deseret homoglyph marker linted" "$CLI" "$TMP/deseret.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Deseret marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x54\xd9\xa0\x44\xd9\xa0\x20\x78\x0a' \
  > "$TMP/arabic-digit.blood"
expect_rc 1 "Arabic-Indic digit marker linted" "$CLI" "$TMP/arabic-digit.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Arabic-Indic digit marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x54\xf0\x90\x84\x80\x4f\xf0\x90\x84\x80\x44\xf0\x90\x84\x80\x4f\x20\x78\x0a' \
  > "$TMP/astral-punct.blood"
expect_rc 1 "astral punctuation separator linted" "$CLI" "$TMP/astral-punct.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: astral punctuation separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x54\xee\x80\x80\x4f\x44\x4f\x20\x78\x0a' \
  > "$TMP/private-use.blood"
expect_rc 1 "private-use separator linted" "$CLI" "$TMP/private-use.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: private-use separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x54\xe0\xa4\xbe\x4f\x44\x4f\x20\x78\x0a' \
  > "$TMP/indic-combining.blood"
expect_rc 1 "Indic combining split linted" "$CLI" "$TMP/indic-combining.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Indic combining split"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 9 vectors: a symbol separator, a Shavian marker,
# an Ethiopic digit spelling, and a Garay digit and
# combining split.
printf '\x2f\x2f\x20\x54\xf0\x9f\x98\x80\x4f\x44\x4f\x20\x78\x0a' \
  > "$TMP/symbol-sep.blood"
expect_rc 1 "symbol separator linted" "$CLI" "$TMP/symbol-sep.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: symbol separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\xf0\x90\x91\x91\xf0\x90\x91\xb4\xf0\x90\x91\x9b\xf0\x90\x91\xb4\x20\x78\x0a' \
  > "$TMP/shavian.blood"
expect_rc 1 "Shavian marker linted" "$CLI" "$TMP/shavian.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Shavian marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x48\xe1\x8d\xac\x43\x4b\x20\x78\x0a' \
  > "$TMP/ethiopic-digit.blood"
expect_rc 1 "Ethiopic digit marker linted" "$CLI" "$TMP/ethiopic-digit.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Ethiopic digit marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x54\xf0\x90\xb5\x80\x44\xf0\x90\xb5\x80\x20\x78\x0a' \
  > "$TMP/garay-digit.blood"
expect_rc 1 "Garay digit marker linted" "$CLI" "$TMP/garay-digit.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Garay digit marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x54\xf0\x90\xb5\xa9\x4f\x44\x4f\x20\x78\x0a' \
  > "$TMP/garay-combining.blood"
expect_rc 1 "Garay combining split linted" "$CLI" "$TMP/garay-combining.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: Garay combining split"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Round 10 vectors: an unassigned separator, an NKo marker,
# and a yangqin digit spelling.
printf '\x2f\x2f\x20\x54\xcd\xb8\x4f\x44\x4f\x20\x78\x0a' \
  > "$TMP/unassigned-sep.blood"
expect_rc 1 "unassigned separator linted" "$CLI" "$TMP/unassigned-sep.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: unassigned separator"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\xdf\x95\xdf\x90\xdf\x98\xdf\x90\x20\x78\x0a' \
  > "$TMP/nko.blood"
expect_rc 1 "NKo marker linted" "$CLI" "$TMP/nko.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: NKo marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }
printf '\x2f\x2f\x20\x46\xf0\x96\xbf\xb4\x58\x4d\x45\x20\x78\x0a' \
  > "$TMP/yangqin.blood"
expect_rc 1 "yangqin digit marker linted" "$CLI" "$TMP/yangqin.blood"
grep -q 'todo-comment' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: yangqin digit marker"; cat "$TMP/out.txt"; fails=$((fails+1)); }

# Own source lints and formats cleanly (README claim, enforced).
expect_rc 0 "lint own source" "$CLI" ./*.blood examples/main.blood
expect_rc 0 "format-check own source" "$CLI" --check ./*.blood examples/main.blood

# Toolchain oracle: formatted messy source must typecheck as a real
# package entry under `blood check`, not merely satisfy our tokenizer.
mkdir -p "$TMP/oracle"
cat > "$TMP/oracle/package.blood" <<'EOF'
Package {
    name: "lint_oracle"
    version: "0.1.0"
    entry: "app.main"
    caps: [.Stdio]
    deps: []
}
EOF
printf 'namespace app\n\npub service Clock{\nfn now()->u64\n}\npub layer FixedClock(seed_value:view u64):Clock{\nfn now()->u64{seed_value}\n}\npub fn label(value:view str)->view str{value}\npub fn main() needs { std.sys.Stdio } fails { std.sys.IoError } {\nlet total:u64=1+2\nprovide { FixedClock(total) } {\nstd.sys.Stdio.write_out("${total}\\n")?\n}\n}\n' > "$TMP/oracle-messy.txt"

"$CLI" --format "$TMP/oracle-messy.txt" > "$TMP/oracle/main.blood"
expect_rc 0 "blood check formatted output (toolchain oracle)" \
  bash -c "cd '$TMP/oracle' && timeout 120 '$BLOOD_BIN' check"

# Clean consumer: fresh package, path dependency on this library,
# README library snippet shape.
mkdir -p "$TMP/ws/consumer"
cp -r "$PWD" "$TMP/ws/bloodstack-lint"
cat > "$TMP/ws/workspace.blood" <<'EOF'
Workspace {
    members: ["consumer", "bloodstack-lint"]
    toolchain: "0.0.29"
}
EOF
cat > "$TMP/ws/consumer/package.blood" <<'EOF'
Package {
    name: "lint_consumer"
    version: "0.1.0"
    entry: "app.main"
    caps: [.Stdio]
    deps: [
        Dep { name: "bloodstack_lint", source: .Path { path: "../bloodstack-lint" }, caps: [] }
    ]
}
EOF
cat > "$TMP/ws/consumer/main.blood" <<'EOF'
namespace app

pub fn main() needs { std.sys.Stdio } fails { std.sys.IoError } {
    let source = "fn main(){\nlet total=1+2\n}\n"
    let diags = bloodstack_lint.lint(source)
    let capped = bloodstack_lint.lint_capped(source,
        bloodstack_lint.LintConfig.default(), 4)
    let refused: u64 = match capped { .Ok(_) => 0, .Err(_) => 1 }
    std.sys.Stdio.write_out("diags=${diags.len()} refused=${refused}\n")?
    std.sys.Stdio.write_out(bloodstack_lint.format(source))?
}
EOF
expect_rc 0 "clean consumer blood run" \
  bash -c "cd '$TMP/ws/consumer' && timeout 300 '$BLOOD_BIN' run"
grep -q '^diags=.*refused=1' "$TMP/out.txt" && grep -q 'let total = 1 + 2' "$TMP/out.txt" \
  || { echo "SMOKE FAIL: consumer output"; cat "$TMP/out.txt"; fails=$((fails+1)); }

echo "lint smoke: $fails failure(s)"
[ "$fails" -eq 0 ]
