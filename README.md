# highsd

[![Tests on master](https://github.com/jmh530/highsd/actions/workflows/test.yml/badge.svg?branch=master&event=push)](https://github.com/jmh530/highsd/actions/workflows/test.yml?query=branch%3Amaster)
[![DUB version](https://img.shields.io/dub/v/highsd.svg)](https://code.dlang.org/packages/highsd)

**[Documentation website](https://jmh530.github.io/highsd/)** ·
[Installation guide](docs/native.md) ·
[API reference](https://jmh530.github.io/highsd/highsd.html)

Solve linear programs, mixed-integer linear programs and continuous convex
quadratic programs in D with [HiGHS](https://highs.dev/). Describe a model with
D arrays, solve it once or update it between solves. The wrapper uses Phobos
and imports the installed HiGHS C header directly through ImportC.

[Build and run](#build-and-run) · [Reuse a solver](#modify-and-solve-again) ·
[Results and errors](#check-the-outcome) · [Model and solver guide](docs/guide.md) ·
[Changelog](CHANGELOG.md)

The website is built from `master` and may include changes since the latest
release. [Build a local preview](site/README.md) to match your checkout.

## A first solve

Minimize `x + y + 3` subject to `y ≤ 7`, `5 ≤ x + 2y ≤ 15`,
`3x + 2y ≥ 6`, `0 ≤ x ≤ 4` and `y ≥ 1`.
If you are starting from scratch, [install HiGHS and set up DUB](#build-and-run)
before running the example.

```d
import highsd;
import std.stdio : writeln;

void main() @safe
{
    auto lp = LinearProgram(
        cost: [1, 1], offset: 3,
        colLower: [0, 1], colUpper: [4, double.infinity],
        rowLower: [-double.infinity, 5, 6], rowUpper: [7, 15, double.infinity],
        matrix: csc([0, 2, 5], [1, 2, 0, 1, 2], [1, 3, 1, 2, 2])
    );
    auto result = solve(lp);
    if (result.modelStatus == ModelStatus.optimal && result.hasPrimal)
        writeln(result.objective, " at ", result.colValue);
    else
        writeln(result.modelStatus);
}
```

The [example](example/source/app.d) prints `5.75 at [0.5, 2.25]`.
The minimum includes the constant 3. At that point the three row sums
are `[2.25, 5, 6]`, available in `result.rowValue`.

Each variable is a column. Each constraint is a row. Read the offsets
`[0, 2, 5]` as two slices of the index and coefficient arrays. Entries
`0 .. 2` put x in rows 1 and 2 with coefficients 1 and 3. Entries
`2 .. 5` put y in all three rows with coefficients 1, 2 and 2.
This column layout is called `csc`. To group entries by row, use `csr`.
The guide [shows both layouts](docs/guide.md#building-the-constraint-matrix).
If you omit `sense` and `offset`, the model minimizes the objective
with a constant term of zero.

## Build and run

Use DUB, a C preprocessor and DMD or LDC with D frontend 2.112.0 or later.
Install the **HiGHS 1.16.1 shared library and matching headers** separately.
Set the paths in your current shell using the
[Windows](docs/native.md#windows-x64-powershell) or
[Linux](docs/native.md#linux-x86-64) instructions. The wrapper has no
third-party D dependencies.

### Use highsd in your own application

To add [highsd](https://code.dlang.org/packages/highsd) to an existing
DUB project, run this command in the project directory.

```sh
dub add highsd
```

To start a new application, save the [first example](#a-first-solve) as
`first-solve/source/app.d` and create `first-solve/dub.json` with the
following contents.

```json
{
    "name": "first-solve",
    "dependencies": {"highsd": "~>0.3.0"}
}
```

In the `first-solve` directory, use `dub run --compiler=dmd` or
`dub run --compiler=ldc2`. The program prints `5.75 at [0.5, 2.25]`.
If [DUB](https://code.dlang.org/packages/highsd) does not yet list the
version you need, [run from a checkout](#run-the-repository-example).

### Upgrade highsd with DUB

To upgrade from 0.2.x, change the dependency to `~>0.3.0` and run
`dub upgrade highsd`. Direct calls to the bound setters still work.
If you take a [delegate to a bound setter](docs/guide.md#bound-setter-delegates),
specify its type. If you are upgrading from 0.1.x, also review the
[sparse layout changes](docs/guide.md#building-the-constraint-matrix).

### Run the repository example

To try the development version, run the bundled example from a checkout.

```sh
git clone https://github.com/jmh530/highsd.git
cd highsd
dub run --root=example --compiler=dmd --skip-registry=all
```

To use the checkout in `first-solve`, put the two directories side by side.
In `first-solve/dub.json`, replace `"~>0.3.0"` with `{"path": "../highsd"}`.
If you already ran the example with the registry package, DUB can keep using
the version recorded in `dub.selections.json`. Run these commands from
`first-solve` to refresh the selection for highsd and try the local code.

```sh
dub upgrade highsd --skip-registry=all
dub run --compiler=dmd --skip-registry=all
```

## Modify and solve again

To solve several versions of the same problem, load the model once.
Replace the lines after the definition of `lp` inside `main` with the
following code. Column 1 is y. Capping it at 2 changes the minimum to
`6 at [1, 2]`.

```d
auto solver = Solver.create();
solver.load(lp);
auto original = solver.solve();
solver.changeColBounds(1, 1, 2);
double[2] point;
auto revised = solver.solveInto(SolveBuffers(colValue: point[]));
if (revised.hasPrimal) writeln(revised.objective, " at ", point);
solver.close();
if (original.hasPrimal) writeln(original.colValue); // [0.5, 2.25]
```

The first call returns a snapshot that survives changes to the model and
closing the solver. The second writes variable values into `point`.
A local solver closes automatically at scope exit. The
[supplier example](docs/guide.md#example-with-two-suppliers) shows how to
reuse stack arrays and handle an infeasible order in the same loop.

To [update several costs or bounds](docs/guide.md#update-several-costs-or-bounds),
pass the new values as slices.
Use a starting index for consecutive entries or an index slice for selected
rows or columns. You can also edit one constraint coefficient or replace
the objective offset without reloading the model.

## Check the outcome

`solve` throws `HighsException` for invalid input, a detected library
mismatch or a failed HiGHS call. Choose how to handle these errors and
where the solution vectors go.

| Task | Throw on failure | Check the returned status |
| --- | --- | --- |
| Solve once and keep a snapshot | `solve(lp)` | `trySolve(lp)` |
| Solve a loaded model and keep a snapshot | `solver.solve()` | `solver.trySolve()` |
| Write selected vectors into your arrays | `solver.solveInto(buffers)` | `solver.trySolveInto(buffers)` |

For example, replace the solve and output lines in the first example
with the following code.

```d
auto attempt = trySolve(lp);
if (!attempt.status.ok)
    writeln(attempt.status.code, " ", attempt.status.detail);
else
{
    auto answer = attempt.value;
    writeln(answer.modelStatus);
    if (answer.hasPrimal) writeln(answer.objective, " at ", answer.colValue);
}
```

Three checks answer different questions.

1. **Did the call succeed?** `attempt.status.ok` is true even with a warning.
   On failure, inspect `attempt.status.code` and `attempt.status.detail` and stop there.
2. **What did HiGHS conclude?** Read `answer.modelStatus`. Proving the
   model infeasible is a valid outcome. Only `ModelStatus.optimal`
   establishes optimality within the solver tolerances.
3. **Is there a point I can use?** Check `answer.hasPrimal` before reading
   `objective` or `colValue`. A time limit can leave a feasible solution
   even when HiGHS has yet to prove it optimal.

See the [outcome table](docs/guide.md#what-did-highs-find) for other
stopping conditions and the rules for dual values.

## Working with HiGHS

- [Sparse constraints](docs/guide.md#building-the-constraint-matrix) accept
  compressed sparse column (CSC) or row (CSR) storage. Use `Index` for
  zero-based offsets and indices.
- [Integer and binary variables](docs/guide.md#integer-variables) use
  `LinearProgram.integrality`. For a binary variable, use `VariableType.integer`
  with bounds 0 and 1.
- [Quadratic objectives](docs/guide.md#quadratic-objective) use
  `QuadraticProgram(linear, hessian)`. Supply the lower triangle of a positive
  semidefinite Hessian in CSC format for continuous minimization.
- [Solver options](docs/guide.md#options) control logging, presolve, tolerances
  and limits. A new solver is quiet.
- See [results and storage](docs/guide.md#who-owns-the-results) for when
  to read each array and which calls avoid D garbage collector allocations.
- With this checkout, [pass a Mir vector](docs/mir.md) directly as the
  objective costs or write variable values into a matrix row.

Use `import highsd;` for the D interface. For direct access to the
[HiGHS C API](https://ergo-code.github.io/HiGHS/dev/interfaces/c_api/),
use `import c = highsd.raw;` and manage native handles yourself.

## Tested configurations

| Platform | D compilers tested | HighsInt |
| --- | --- | --- |
| GitHub Actions, Windows Server 2022 and Ubuntu 24.04 x86-64 | DMD 2.114.0 and LDC 1.43.0 | 32 and 64 bits |
| GitHub Actions, Ubuntu 24.04 x86-64 | DMD 2.112.0 | 32 bits |
| Windows x64, MSVC linker 14.44 | DMD 2.112.0, 2.113.0 and 2.114.0, LDC 1.43.0 | 32 and 64 bits |
| Windows x64, MSVC linker 14.35 (C API DLL) | DMD 2.112.0 and 2.113.0, LDC 1.43.0 | 32 and 64 bits |
| Ubuntu 22.04 x86-64 under WSL2 | DMD 2.112.0 and 2.114.0, LDC 1.43.0 | 32 and 64 bits |

On Windows the [standard shared build](docs/native.md#windows-x64-powershell)
works with DMD and LDC. DUB links the Microsoft stdio library before HiGHS.
macOS, GDC, static linking and other HiGHS releases are unverified. There
is no mixed-integer QP support. See [development checks](docs/guide.md#verification),
[repeated-solve benchmark](benchmarks/README.md) and the
[0.3.0 release checklist](docs/0.3.0.md).

## License

Codex generated the initial implementation under the direction of maintainer
[John Michael Hall](https://github.com/jmh530). Contributors license their
original contributions to highsd under the [MIT License](LICENSE) to the
extent they hold copyright in them.

HiGHS is installed separately under
[its own MIT license](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/LICENSE.txt).
