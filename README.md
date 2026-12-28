# highsd

Solve linear programs, mixed-integer linear programs and continuous convex
quadratic programs in D with [HiGHS](https://highs.dev/). Use `import highsd;`
for the checked D interface or `import highsd.raw;` for the installed
[C API](https://ergo-code.github.io/HiGHS/dev/interfaces/c_api/).
The core uses D arrays and Phobos with no registry dependencies.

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

Run [the example](example/source/app.d) with
`dub run --root=example --skip-registry=all`. It prints `5.75 at [0.5, 2.25]`.

Each matrix column has one entry per stored coefficient. The first two
entries belong to x and the last three to y. The starts array includes
the terminal count. Use zero-based, strictly increasing row indices within
each column. Merge duplicates first. Repeat a start for an empty column.
The default objective is minimization with zero offset.

## Local installation

Use a D frontend at least 2.112.0, recent DUB, a C preprocessor and the
matching HiGHS 1.16.1 shared library and development headers. Follow the
[Windows and Linux build instructions](docs/native.md) before running DUB.
Set `HIGHS_INCLUDE_DIR` to the installed `include/highs` directory.
Windows also needs `HIGHS_LIB_DIR` and the DLL on `PATH`. Linux needs the
library on the linker and loader paths. Use a prefix without spaces.

This checkout is unpublished. To use it from a sibling DUB application,
add this field to the application's `dub.json`.

```json
"dependencies": {"highsd": {"path": "../highsd"}}
```

## Modify and solve again

Reuse the same handle to change bounds, costs or sense. With the model above,
restricting y to at most 2 gives a new minimum of 6 at [1, 2].

```d
auto solver = Solver.create();
solver.load(lp);
auto original = solver.solve();
solver.changeColBounds(1, 1, 2);
double[2] x;
auto revised = solver.solveInto(SolveBuffers(colValue: x[]));
if (revised.hasPrimal) writeln(revised.objective, " at ", x[]);
solver.close();
writeln(original.colValue); // [0.5, 2.25]
```

A local solver closes at scope exit. Use `core.lifetime.move` to transfer it.
Keep it on one thread. Loading copies inputs into HiGHS. Owned results
survive model changes and closure. The caller-buffer path avoids D GC
allocation and writes only requested, available components. HiGHS still
allocates native memory.

## Check the outcome

`solve` throws `HighsException` for invalid input, invalid state, incompatible
libraries or native API failure. Use `trySolve` to handle the same checks
explicitly. A new checked result starts uninitialized.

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

An infeasible model is a normal outcome. A limit or interruption can return
a feasible incumbent. Even an unbounded model may have a feasible point.
Check `modelStatus == ModelStatus.optimal` before claiming optimality.
Check `hasPrimal` and `hasDual` before reading vectors or reusing buffers.

## Other models and coverage

Set `integrality` on a `LinearProgram` to one `VariableType` per column.
For binary variables use `VariableType.integer` with bounds [0, 1].
Use `QuadraticProgram(linear, hessian)` for continuous minimization with a
positive semidefinite Hessian in lower-triangular CSC. See the
[model examples, options and result contracts](docs/guide.md).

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
