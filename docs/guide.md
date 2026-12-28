# Models and solver contracts

[First solve](../README.md) · [Native setup](native.md)

## Integer variables

Choose at most one item. The second item is worth twice as much as the first.

```d
import highsd;

void main() @safe
{
    auto mip = LinearProgram([1, 2], [0, 0], [1, 1], [0], [1],
        csc([0, 1, 2], [0, 0], [1, 1]), Sense.maximize,
        integrality: [VariableType.integer, VariableType.integer]);
    auto result = solve(mip);
    assert(result.modelStatus == ModelStatus.optimal);
    assert(result.hasPrimal && result.objective == 2);
}
```

An empty integrality array or all continuous columns select an LP. Binary
variables use native integer codes. Changing their bounds changes their
allowed integer domain. MIP results suppress dual vectors. `mipNodeCount`
defaults to −1 if unavailable. `mipDualBound` is the objective bound and
`mipGap` is the relative gap as a fraction. Missing values are NaN.

## Quadratic objective

Minimize `x² + xy + y² − 4x − 5y` over nonnegative x and y. Store Q for
`0.5 x'Qx + cost' x + offset`. Each diagonal coefficient is doubled and
each cross coefficient appears once below the diagonal.

```d
import highsd;
import std.math : abs;

void main() @safe
{
    auto linear = LinearProgram([-4, -5], [0, 0], [double.infinity, double.infinity],
        null, null, csc([0, 0, 0], null, null));
    auto qp = QuadraticProgram(linear, csc([0, 2, 3], [0, 1, 1], [2, 1, 2]));
    auto result = solve(qp);
    assert(result.modelStatus == ModelStatus.optimal && result.hasPrimal);
    assert(abs(result.colValue[0] - 1) < 1e-6 && abs(result.colValue[1] - 2) < 1e-6);
    assert(abs(result.objective + 7) < 1e-7);
}
```

The caller supplies a positive semidefinite Q. Validation checks the
triangle, dimensions, finite values and diagonal signs without factoring Q.
A nonnegative diagonal alone cannot establish convexity. The high-level
API rejects integer QPs and quadratic maximization.

## Operations and outcomes

| Task | Checked | Throwing |
| --- | --- | --- |
| One-shot solve | `trySolve(model)` | `solve(model)` |
| Create a quiet owner | `Solver.tryCreate()` | `Solver.create()` |
| Replace a model | `s.tryLoad(model)` | `s.load(model)` |
| Snapshot | `s.trySolve()` | `s.solve()` |
| Caller storage | `s.trySolveInto(buffers)` | `s.solveInto(buffers)` |
| Change model | `s.tryChangeColBounds(j, lo, hi)` | `s.changeColBounds(j, lo, hi)` |
| Configure | `s.trySetOption(DoubleOption.timeLimit, 5)` | `s.setOption(DoubleOption.timeLimit, 5)` |

Checked operations return a `Status` or a `Checked!T` with `status` and
`value`. Both are `@mustuse`. `status.ok` accepts success and warning.
A native warning leaves `SolveInfo.warning` set on an otherwise successful
run. A model-load warning persists until the next load. Inspect the checked
status directly for warnings from setters. `orThrow()` raises
`HighsException` carrying the same status on failure. On success it transfers
a move-only solver, resetting that checked result to uninitialized.

`Code.invalidArgument` covers invalid values, dimensions or storage.
`Code.invalidState` covers missing handles and models.
`Code.incompatibleLibrary` reports a header/library version or integer mismatch.
`Code.nativeError` identifies a failing native operation in `detail`.
A missing DLL or shared object can prevent process startup entirely.

`SolveInfo` records the native model outcome and primal and dual solution
statuses separately. An infeasible iterate is never published as a feasible
solution. Only a feasible primal supplies an objective and primal arrays.
Dual arrays require a feasible dual and a retrievable primal. Missing
objectives are NaN and unavailable vectors are null. `basisValid` reports
native basis validity. Available iteration counts are `simplexIterations`,
`ipmIterations` and `qpIterations`. A negative count means unavailable.
No basis vectors are fetched.

HiGHS 1.16.1 returns `ModelStatus.empty` immediately for a model with
zero columns, even if it has row bounds. This gives no feasibility
conclusion. With at least one column, a row without coefficients has
activity zero and its bounds still apply.

Both solve interfaces keep a handle through the status and information
queries. In [the 1.16.1 C implementation](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/highs/interfaces/highs_c_api.cpp)
the native one-call helpers condition output copying on an OK run. The
handle path can still retrieve an incumbent after a warning.

## Reuse and storage

Use `changeRowBounds`, `changeColBounds`, `changeColCost` and `changeSense`
between solves. Each has a checked `tryChange...` counterpart. Indices start
at zero. Equal row bounds specify an equality. Use negative infinity only
as a lower bound and positive infinity only as an upper bound. Costs, offsets
and matrix entries must be finite. Native numerical thresholds still apply,
including dropping tiny matrix values or treating very large bounds as
infinite. Choose units that keep coefficients well scaled.

`Index` is the imported `HighsInt`. Supply `n + 1` starts for n columns, even
when there are no nonzeros. The first is zero, the last equals the number
of entries and each column's rows are sorted and unique. The model borrows
its arrays. Keep them stable until the call returns. HiGHS
[copies the arrays](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/highs/lp_data/Highs.cpp)
and appends its own terminal offset, so the wrapper passes the same starting
address without converting the offsets. A validation failure leaves the old
model intact. A native load failure requires reloading before solving.

After loading, `s.numCols` and `s.numRows` give the output lengths. Use
`SolveBuffers(colValue: x, rowValue: ax, colDual: reduced, rowDual: prices)`
with aligned, disjoint slices of the exact corresponding lengths. Empty
slices skip components. Validation precedes the solve and leaves every
destination unchanged on rejection. Missing components leave previous
buffer contents untouched. Treat all outputs as unusable on an extraction
failure. Keep writable storage exclusive for the whole call. Returned
`SolveInfo` contains no references to these arrays.

Each allocating solve produces a fresh D-owned snapshot. Copies of a snapshot
share the same array elements. `trySolveInto`, `tryLoad`, checked setters and
`tryCreate` are `@nogc`. The private call adapter preserves the imported
function signatures and adds this D attribute for operations on handles
without user callbacks. HiGHS uses native allocations. Some C++ entry
points allocate outside a catch block, including creation. Foreign exceptions
and allocation failures are outside the checked error contract.
Keep each solver local to one thread. Never move or close it during a call.

## Options

Use `setOption` or `trySetOption` with these enums. They configure the handle
and survive loading another model.

| Type | Choices |
| --- | --- |
| `BoolOption` | `output` (initially false), `logToConsole` |
| `DoubleOption` | `timeLimit` in seconds, `primalTolerance`, `dualTolerance`, `mipRelativeGap` |
| `IntOption` | `simplexIterationLimit`, `mipNodeLimit`, `mipImprovingSolutionLimit` |

`setPresolve` and `trySetPresolve` accept exactly `"choose"`, `"on"` or `"off"`.
Only terminated literals reach the C API. Embedded NUL characters fail validation.
For additional controls use [the upstream interface](https://ergo-code.github.io/HiGHS/dev/interfaces/c_api/)
on a separately managed raw handle.

## Verification

The [test workflow](../.github/workflows/test.yml) builds the standard
HiGHS shared library on Windows and Ubuntu for both integer widths.
It runs DMD and LDC, plus a Linux job for the minimum DMD version.
The native build and compiler setup require network access. The DUB
checks run with an empty cache and registry access disabled.

From the checkout, choose an explicit compiler and a fresh `DUB_HOME` for
each compiler and ABI. Run the commands below with DMD and LDC.

```sh
dub test --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --build=release --compiler=dmd --skip-registry=all
dub run --root=example --compiler=dmd --skip-registry=all
dub run --root=benchmarks/repeated --build=release --compiler=dmd --skip-registry=all
```

The separate consumer checks every model class using release-active checks.
On Windows, test with the standard upstream DLL, which also exports
`printf`. Run `./tests/consumer/check-imports.ps1` in Developer PowerShell
after each consumer build. It uses `dumpbin` to check that the executable
imports only `Highs_*` functions from `highs.dll`. When updating HiGHS,
[recheck the Windows link workaround](native.md#rechecking-the-workaround-on-highs-upgrades).

To test ABI rejection on Linux after building the consumer, set
`LD_LIBRARY_PATH` for that process alone to the opposite-width installation's
lib directory and run `tests/consumer/build/highsd-consumer --expect-mismatch`.
The benchmark alternates bound changes, checks all four vectors and measures
two batches of 1,000 solves per method in opposite orders. It rejects any
D GC allocation on the caller path using `GC.allocatedInCurrentThread`.
Timing includes validation, updates, optimization and result checks. Native
allocation requests are outside this measurement.
