# Changelog

All notable changes to this package are documented in this file.
The format follows Keep a Changelog, and versions follow semantic versioning.

## [Unreleased]

- Library shape for registry listing (bloodbank): removed `entry` from the
  library manifest, declared `caps: []` (smallest true set; see manifest),
  moved the example program to the `examples/` workspace member, and pinned
  the toolchain in `workspace.blood`.

## [0.1.0] - 2026-12-31

### Added

- Tokenizer for Blood source with positions, interpolation-aware
  strings, raw strings, comments, numbers, and operators.
- Lint rules for naming, unused variables, line length, trailing
  whitespace, tab indentation, TODO-style comments, brace spacing,
  semicolons, blank-line runs, final newline, line endings, and
  unterminated strings, plus an opt-in unused-function check.
- Formatter applying a token-preserving whitespace subset: LF line
  endings, trailing-whitespace removal, blank-line collapsing,
  depth-based indentation, and token spacing, with idempotence and
  token-preservation tests.
- Command line tool with lint, `--format`, `--write`, and `--check`
  modes over files or stdin, with CI-friendly exit statuses.

Tested with Blood toolchain 0.0.28.
