# Example

`messy.txt` is a small piece of Blood source with a few style problems.
From the package root, lint it:

```bash
blood run -- examples/messy.txt
```

```text
examples/messy.txt:3:14: warning [brace-spacing] put a space before `{`
examples/messy.txt:5:5: warning [unused-variable] variable `unused_thing` is never used
examples/messy.txt:5:21: warning [trailing-whitespace] trailing whitespace
examples/messy.txt:6:4: warning [todo-comment] TODO comment left in source
```

The exit status is 1 because diagnostics were reported. Format it:

```bash
blood run -- --format examples/messy.txt
```

```blood
namespace app

pub fn main() {
    let total = 1 + 2
    let unused_thing = 2
    // TODO print the total
    std.sys.Stdio.write_out("${total}\n")
}
```

Formatting fixes layout only. The unused binding and the TODO comment
are left for a human, and the linter keeps reporting them until they
are resolved.
