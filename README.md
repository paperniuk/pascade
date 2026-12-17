# Pascade

A UI language with Object Pascal syntax, and a compiler for it written
from scratch in Free Pascal. The compiler reads a `.pcd` file and
produces **one self-contained HTML file** - no CDN, no npm, no network
requests. Open the file with a double click and the app runs.

The idea: AI writes the code, humans read it. So the language should
read like text. A Pascade program has three clear parts:

| Part | The question it answers |
|---|---|
| `state` | What data does the app have? |
| `procedure` / `function` | What can it do, and what can it compute? |
| `view` | What does it look like on screen? |

```pascal
program Counter;

state
  Count: Integer := 0;

procedure Add;
begin
  Count := Count + 1;
end;

view
  Column
    Padding := 24;

    Text 'Clicked {Count} times'
      Size := 32;
    end;

    if Count >= 10 then
      Text 'Wow, so many!';

    Button 'Add'
      OnClick := Add;
    end;
  end;
end.
```

When `Count` changes, the screen updates by itself. There is no
`setState`, no `BuildContext`, no wrapper classes.

## Requirements

- Free Pascal 3.2.2 (`fpc` on the PATH, tested on macOS x86_64)
- Node.js (only for `pascade run` and the tests)

## Build

```
make            # builds build/pascade
make test       # builds, then runs the whole test suite
make examples   # builds every example into build/html/
make clean
```

The runtime (JavaScript + CSS + page template) is embedded into the
binary by `tools/embed.pas`, so `build/pascade` works from any folder
with no extra files.

## Using the compiler

| Command | What it does |
|---|---|
| `pascade tokens file.pcd` | prints the tokens with positions |
| `pascade ast file.pcd` | prints the indented syntax tree |
| `pascade js file.pcd` | prints the program's JavaScript without the runtime |
| `pascade check file.pcd` | checks only |
| `pascade build file.pcd [-o out.html]` | creates the HTML, next to the source by default |
| `pascade run file.pcd` | compiles and runs a console program through Node |
| `pascade serve file.pcd [--port 8080] [--lan]` | server with live reload |

Exit codes: 0 success, 1 an error in the program, 2 bad arguments or a
missing file, 3 a runtime error.

Quick tour:

```
make
./build/pascade run examples/tour.pcd          # a console program
./build/pascade serve examples/counter.pcd     # then open the printed URL
./build/pascade check examples/broken.pcd      # see a nice diagnostic
```

## Examples

| File | What it shows |
|---|---|
| `examples/tour.pcd` | every required feature of the assignment, console |
| `examples/fibonacci.pcd` | the Fibonacci example of the assignment, console |
| `examples/counter.pcd` | the counter from the spec, with live state |
| `examples/todo.pcd` | records, arrays, a component, text input |
| `examples/calculator.pcd` | a button grid, four operations, div by zero without a crash |
| `examples/broken.pcd` | a deliberate typo, to show the diagnostics |

## Tests

`make test` runs:

- `tests/ok` - 29 console programs: compile, run through Node, compare
  the output exactly (precedence, chained comparisons, copying of
  arrays and records, `step`, `; else`, interpolation with escaping,
  recursion, the built-in routines, ...)
- `tests/err` - 41 programs with an error: the diagnostics are compared
  exactly (empty file, a file cut off mid-expression, binary garbage,
  type mismatches, purity rules, program kinds, ...)
- every example must build, and its generated JavaScript must parse

The behaviour of the UI programs was checked in a real browser:
clicks, the todo list, focus and caret while typing, `<b>x</b>
</script>` shown as text, live reload with state preservation, and a
375px-wide layout.

## Repository layout

```
src/
  pascade.pas   entry point, commands
  common/       PSource, PErrors, PAst, PTypes, PBuiltins
  lexer/        PTokens, PLexer
  parser/       PParser plus the Parse*.inc include files
  checker/      PCheckCore, PCheckTypes, PCheckCalls, PCheckExpr,
                PCheckStmt, PCheckDecls, PCheckView, PCheckComps,
                PChecker (the driver)
  codegen/      PGenCore, PGenExpr, PGenStmt, PGenView, PCodeGen
  output/       PBundler, PServer
runtime/    runtime.js, runtime.css, page.html - embedded by tools/embed.pas
tools/      embed.pas
examples/   the six programs above
tests/      ok/, err/, note/, run.sh and golden.sh
build/      all build output, not kept in the repository
```
