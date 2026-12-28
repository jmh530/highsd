# highsd

Solve linear programs, mixed-integer linear programs and continuous convex
quadratic programs in D with [HiGHS](https://highs.dev/). Describe a model
with D arrays, solve it once or update it between solves. The wrapper uses
Phobos and the installed HiGHS shared library. It has no DUB registry dependencies.

[Install HiGHS](docs/native.md) · [Model and solver guide](docs/guide.md) ·
[Generate the API reference](docs/guide.md#api-reference)

## A first solve

Minimize `x + y + 3` subject to `y ≤ 7`, `5 ≤ x + 2y ≤ 15`,
`3x + 2y ≥ 6`, `0 ≤ x ≤ 4` and `y ≥ 1`.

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

After [setup](#local-installation), run [the example](example/source/app.d) with
`dub run --root=example --skip-registry=all`. It prints `5.75 at [0.5, 2.25]`.

Each variable is a column. Each constraint is a row. The call to `csc`
groups the coefficients by variable, with the two entries for x followed
by the three for y. The guide [walks through the arrays](docs/guide.md#building-the-constraint-matrix).
If you omit `sense` and `offset`, the model minimizes the objective
with a constant term of zero.

## Local installation

Use DMD or LDC with a D frontend version of 2.112.0 or later, DUB and a
C preprocessor. Follow the [Windows or Linux setup instructions](docs/native.md)
to install HiGHS 1.16.1 and select its headers and shared library. Run
the commands in the same shell where you set the environment variables.

To try this unpublished checkout from another project, create a
`first-solve` directory alongside `highsd`. Save the first example as
`first-solve/source/app.d` and use the following `first-solve/dub.json`.

```json
{
    "name": "first-solve",
    "dependencies": {"highsd": {"path": "../highsd"}}
}
```

Run `dub run --skip-registry=all` from `first-solve`. For an existing
application, merge the `highsd` entry into its dependencies and adjust
the path relative to its manifest.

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
if (revised.hasPrimal) writeln(revised.objective, " at ", point[]);
solver.close();
if (original.hasPrimal) writeln(original.colValue); // [0.5, 2.25]
```

The first call returns a snapshot that survives changes to the model and
closing the solver. The second writes variable values into `point`.
A local solver closes automatically at scope exit. See
[ownership and storage](docs/guide.md#reuse-and-storage) for details.

## Check the outcome

`solve` throws `HighsException` for invalid input, an incompatible library
or a failed HiGHS call. To handle these failures explicitly, use `trySolve`
in place of the first example's call to `solve` and its output block.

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

`attempt.status.ok` means the call completed, possibly with a warning.
HiGHS may have proved the model infeasible or reached a limit with a
feasible point. Check `hasPrimal` before using that point and
`modelStatus == ModelStatus.optimal` before calling it optimal.

## Other models and the raw API

Set `integrality` on a `LinearProgram` to one `VariableType` per column.
For binary variables use `VariableType.integer` with bounds [0, 1].
Use `QuadraticProgram(linear, hessian)` for continuous minimization with a
positive semidefinite Hessian in lower-triangular CSC. See the
[model examples, solver options and results](docs/guide.md).

Use `import highsd;` for the D interface. For direct access to the
[HiGHS C API](https://ergo-code.github.io/HiGHS/dev/interfaces/c_api/),
use `import c = highsd.raw;` and manage native handles yourself.

## Tested configurations

| Platform | D compilers tested | HighsInt |
| --- | --- | --- |
| Windows x64, MSVC linker 14.44 | DMD 2.112.0, 2.113.0 and 2.114.0, LDC 1.43.0 | 32 and 64 bits |
| Windows x64, MSVC linker 14.35 (C API DLL) | DMD 2.112.0 and 2.113.0, LDC 1.43.0 | 32 and 64 bits |
| Ubuntu 22.04 x86-64 under WSL2 | DMD 2.112.0 and 2.114.0, LDC 1.43.0 | 32 and 64 bits |

On Windows the [standard shared build](docs/native.md#windows-x64-powershell)
works with DMD and LDC. DUB links the Microsoft stdio library before HiGHS.
macOS, GDC, static linking and other HiGHS releases are unverified. There
is no mixed-integer QP support. See [development checks](docs/guide.md#verification).

Original wrapper code uses the [MIT license](LICENSE). HiGHS is installed
separately under [its own MIT license](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/LICENSE.txt).
