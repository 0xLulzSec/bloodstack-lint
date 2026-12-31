# bloodstack-lint

A linter and formatter for Blood source, written in **pure Blood Lang**.
No FFI, no dependencies: one Blood package that works as a command line
tool and as a library.

It tokenizes Blood source (strings with interpolation, raw strings,
comments, numbers, operators), reports style and naming diagnostics
with exact positions, and formats with a safe whitespace subset that
preserves the token stream exactly.

## Install

```bash
blood pkg add github:0xLulzSec/bloodstack-lint@v0.1.0 --name bloodstack_lint
```

Or vendor the package and add it as a path dependency in `package.blood`.

## Command line

Run it from the package root, or build a standalone binary:

```bash
blood run -- path/to/file.blood          # lint
blood build -o bloodstack-lint           # standalone binary
./bloodstack-lint src/*.blood            # lint several files
./bloodstack-lint --check src/*.blood    # fail when unformatted
./bloodstack-lint --write src/*.blood    # format in place
./bloodstack-lint --format file.blood    # print formatted source
cat file.blood | ./bloodstack-lint       # lint stdin
cat file.blood | ./bloodstack-lint --format
```

Diagnostics print one per line:

```text
app.blood:3:14: warning [brace-spacing] put a space before `{`
app.blood:5:5: warning [unused-variable] variable `unused_thing` is never used
app.blood:6:4: warning [todo-comment] TODO comment left in source
```

Exit status is `0` when clean, `1` when diagnostics are reported or
`--check` finds unformatted input, and `2` for usage or input/output
errors, so it drops straight into CI and editor save hooks.

Options:

| Option | Effect |
|---|---|
| `--format` | print formatted source (one file or stdin) |
| `--write`, `-w` | format files in place |
| `--check` | exit 1 when a file is not formatted |
| `--max-line-length N` | line length limit (default 100) |
| `--indent N` | spaces per indent level (default 4) |
| `--allow-todo` | do not report TODO-style comments |
| `--no-unused` | do not report unused variables |
| `--unused-functions` | also report unreferenced private functions |
| `--version`, `--help` | print version or usage |

## Library

```blood
namespace app

pub fn main() needs { std.sys.Stdio } fails { std.sys.IoError } {
    let source = "fn main(){\nlet total=1+2\n}\n"

    let diags = bloodstack_lint.lint(source)
    let i: u64 = 0
    loop {
        if i >= diags.len() { break }
        let line = bloodstack_lint.format_diagnostic("app.blood", diags[i])
        std.sys.Stdio.write_out("${line}\n")?
        i = i + 1
    }

    std.sys.Stdio.write_out(bloodstack_lint.format(source))?
}
```

The public surface:

| Function | Returns |
|---|---|
| `tokenize(source)` | `Vec<Token>` with kind, text, line, column, offset |
| `token_texts(source)` | token texts in order, whitespace excluded |
| `lint(source)` | `Vec<Diagnostic>` with default rules |
| `lint_with(source, config)` | `Vec<Diagnostic>` with a `LintConfig` |
| `is_clean(source)` | true when no diagnostics |
| `format(source)` | formatted source |
| `format_with(source, config)` | formatted source with a `LintConfig` |
| `is_formatted(source)` | true when formatting changes nothing |
| `format_diagnostic(path, diag)` | one `path:line:col: severity [rule] message` line |
| `is_snake_case`, `is_pascal_case`, `is_upper_snake_case` | naming predicates |

`LintConfig.default()` gives `max_line_length: 100`, `indent_width: 4`,
`max_blank_lines: 2`, `allow_todo: false`, `check_unused: true`, and
`check_unused_functions: false`. Set fields on the value and pass it to
`lint_with` or `format_with`.

## Rules

| Rule | Severity | What it reports |
|---|---|---|
| `naming` | warning | functions, methods, variables, and namespace segments in snake_case; types in PascalCase; constants in UPPER_SNAKE_CASE |
| `unused-variable` | warning | a `let` or `for` binding whose name occurs only once in the source; names starting with `_` are exempt, and names used inside string interpolation count as used |
| `unused-function` | warning | a private function never referenced in the source (opt-in, see below) |
| `line-too-long` | warning | lines longer than `max_line_length` characters |
| `trailing-whitespace` | warning | spaces or tabs at the end of a line |
| `tab-indentation` | warning | tabs in leading indentation |
| `todo-comment` | warning | `TODO`, `FIXME`, `XXX`, or `HACK` in a comment |
| `brace-spacing` | warning | `{` glued to the previous token, or a word glued to `}` |
| `unneeded-semicolon` | warning | semicolons, which Blood does not need |
| `blank-lines` | warning | more than `max_blank_lines` blank lines in a row |
| `final-newline` | warning | a file that does not end with a newline |
| `line-ending` | warning | CRLF line endings |
| `unterminated-string` | error | a string literal with no closing quote |

Rules run on the token stream, so markers inside strings and comments
never trigger code rules: a `TODO` inside a string literal is fine, and
braces inside a comment do not affect brace spacing or indentation.

The unused checks are heuristics over one source text at a time. A
binding is reported when its name occurs exactly once in that text.
That makes `unused-function` opt-in: a private helper called from
another file of the same package looks unreferenced in its own file.
Parameters are not checked.

## Formatter

The formatter applies a safe whitespace subset. It never joins or
splits lines, never adds, removes, or reorders tokens, and never
touches the inside of a string or comment. It only:

- normalizes line endings to LF,
- strips trailing whitespace and collapses blank-line runs to one,
- re-indents each line from brace, paren, and bracket depth, with one
  extra level for continuation lines after an operator,
- normalizes spacing between tokens on a line: around operators,
  assignment, arrows, and match arms; after commas and colons; before
  `{`; tight dots, ranges, labels, and call parentheses,
- ends the output with exactly one newline.

Lines touched by a multi-line raw string are emitted verbatim, since
their whitespace is string content. Angle brackets keep their original
adjacency, which preserves both generics (`Vec<str>`) and comparisons
(`a < b`) without guessing which one a `<` is.

Two guarantees are covered by tests: formatting is idempotent
(`format(format(x)) == format(x)`), and the token stream is preserved
(`token_texts(format(x)) == token_texts(x)`).

## Example

`examples/messy.txt` is a small unformatted source file. From the
package root:

```bash
blood run -- examples/messy.txt
blood run -- --format examples/messy.txt
```

See `examples/README.md` for the expected output.

## Development

```bash
blood check
blood test
```

The package lints and formats its own source cleanly:

```bash
blood build -o /tmp/bloodstack-lint
/tmp/bloodstack-lint *.blood
/tmp/bloodstack-lint --check *.blood
```

Tested with Blood toolchain 0.0.28.

## License

MIT. See `LICENSE`.
