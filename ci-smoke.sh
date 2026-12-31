#!/usr/bin/env bash
# CI smoke for bloodstack-lint: CLI exit codes, README example output
# verbatim, own-source lint/format cleanliness, the Blood toolchain as
# an independent oracle for formatted output, and a clean consumer
# package using the library through a path dependency.
set -u
export PATH="$HOME/.blood/bin:$PATH"
BLOOD_BIN="${BLOOD_BIN:-blood}"
cd "$(dirname "$0")" || exit 1
TMP="$(mktemp -d /tmp/bloodstack-lint-smoke.XXXXXX)"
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
grep -qx "bloodstack-lint 0.1.0" "$TMP/out.txt" || { echo "SMOKE FAIL: version text"; fails=$((fails+1)); }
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
    toolchain: "0.0.28"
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
