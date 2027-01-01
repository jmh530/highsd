# Building models and interpreting results

[First solve](../README.md#a-first-solve) · [Native setup](native.md) ·
[API reference](#api-reference) · [Verification](#verification)

- **Describe a problem** with [sparse matrices](#building-the-constraint-matrix),
  [integer variables](#integer-variables) or a [quadratic objective](#quadratic-objective).
- **Read the result** by checking [API errors and warnings](#did-the-call-succeed)
  and [what HiGHS found](#what-did-highs-find).
- **Solve related problems** with [one solver](#reuse-and-storage),
  [batch updates](#update-several-costs-or-bounds) and [options](#options).
- **Reuse memory** with [caller-provided buffers](#reuse-a-variable-buffer).
  The [two-supplier example](#example-with-two-suppliers) shows how to
  handle a mix of feasible and infeasible orders.

## Model inputs

Use `import highsd;` for the D interface. Start with a `LinearProgram` for
**n variables** and **m constraints**. Each variable has its own bounds.
Each constraint bounds a weighted sum of variables.

| Field | Size | Meaning |
| --- | --- | --- |
| `cost` | n | Linear objective coefficients in variable order. |
| `colLower`, `colUpper` | n each | Bounds on the variables. Equal bounds fix a variable. |
| `rowLower`, `rowUpper` | m each | Bounds on the row sums. Equal bounds impose an equality. |
| `matrix` | m × n | Constraint coefficients in [CSC or CSR format](#building-the-constraint-matrix). |
| `sense` | One value | `Sense.minimize` by default, or `Sense.maximize`. |
| `offset` | One value | Constant added to the objective. Defaults to zero. |
| `integrality` | Empty or n | Leave empty for a continuous problem, or specify [each variable's type](#integer-variables). |

The model borrows these arrays. Use `double` for coefficients and bounds,
`Index` for offsets and indices, and `VariableType` for integrality.
Keep the arrays alive through `solve(model)` or `solver.load(model)`.
A [quadratic program](#quadratic-objective) pairs the same linear data
with an n × n Hessian.

You can also use `linearProgram` and `quadraticProgram` to build the same
structs. The [factory examples](mir.md#mix-d-slices-and-mir-vectors)
show how to combine D slices and Mir vectors. All factories work with D
slices alone.

### Borrowed storage

Model and buffer factories return views into your arrays. Keep the model
arrays alive and unchanged until `load` or the one-shot solve returns.
Keep output arrays alive through every call that uses the buffers.
Returning a view from a helper is safe only if the backing storage also
outlives the helper.

For example, this function returns a dangling reference. Its local
array goes out of scope when the function returns.

```d
// Invalid even if the compiler accepts it.
SolveBuffers badBuffers() @safe @nogc
{
    double[2] local;
    return solveBuffers(colValue: local[]);
}
```

Instead, keep the array with the caller and pass the view to the solver
while the array is still in scope.

```d
double[2] point;
auto info = solver.solveInto(solveBuffers(colValue: point[]));
```

With default compiler settings, `@safe` alone can accept the invalid
example. Compile the **calling code** with `-preview=dip1000` to check
these lifetimes. The same rules apply to Mir views over local arrays.

## Building the constraint matrix

Use the same variable order for `cost`, `colLower`, `colUpper` and the
columns of the constraint matrix. You can store the coefficients by
column or by row.

### LP constraints in column order (CSC)

The [first linear program](../README.md#a-first-solve) minimizes `x + y + 3`.
Put the coefficients in `cost: [1, 1]` and the constant in `offset: 3`.
The matrix has three constraint rows and two variable columns.

| Row | Lower bound | x coefficient | y coefficient | Upper bound |
| --- | ---: | ---: | ---: | ---: |
| 0 | −∞ | 0 | 1 | 7 |
| 1 | 5 | 1 | 2 | 15 |
| 2 | 6 | 3 | 2 | +∞ |

Read down each column and skip zeros. For x, store 1 in row 1 and 3 in
row 2. For y, store 1, 2 and 2 in rows 0, 1 and 2. This gives the three
arrays for compressed sparse column storage (CSC).

| Argument to `csc` | Values | Meaning |
| --- | --- | --- |
| `starts` | `[0, 2, 5]` | x starts at entry 0, y at entry 2, and there are 5 entries in total. |
| `indices` | `[1, 2, 0, 1, 2]` | The zero-based row of each coefficient. |
| `values` | `[1, 3, 1, 2, 2]` | The coefficients in column order. |

### The same constraints in row order (CSR)

If you build one constraint at a time, use compressed sparse row storage
(CSR). Read across each row and skip zeros. The first row contains only y
(column 1). The next two rows each contain x and y (columns 0 and 1).
You can replace the `matrix` field in the first example with this line.

```d
matrix: csr([0, 1, 3, 5], [1, 0, 1, 0, 1], [1, 1, 2, 3, 2])
```

### Validate the sparse matrix

Supply n + 1 offsets for CSC or m + 1 for CSR. Start at zero and end at
the length of both `indices` and `values`. Repeat an offset for an empty
column (CSC) or row (CSR). Within each group, indices must be strictly
increasing. Sort entries and combine duplicates before loading.

Both helpers return a `SparseMatrix` that borrows the arrays. highsd passes
either layout directly to HiGHS, which copies the data and may allocate
storage to reorder it. Both layouts give results in the same variable and
constraint order.

**Upgrading from 0.1.x.** The original `Csc(starts, indices, values)` still
creates a CSC view. Since `Csc` is now an alias for `SparseMatrix`, a function
with a `Csc` parameter can also receive a CSR view. If your function reads
the matrix by column, check `matrix.format == MatrixFormat.csc` first.
Changing `format` alone does not rearrange the entries.

Use `-double.infinity` for a missing lower bound and `double.infinity`
for a missing upper bound.
Each lower bound must be at most its upper bound. NaNs are invalid.
Use finite coefficients and offsets. For two variables with no constraint rows,
pass `null` for both row bounds and use `csc([0, 0, 0], null, null)` or
`csr([0], null, null)` for the matrix.

Call `validate(model)` to check the arrays without creating a solver.
It returns a `Status` and runs the same D checks as `load`. It cannot
establish feasibility. HiGHS also applies [numerical thresholds](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/highs/lp_data/HighsOptions.h)
when loading a model. For example, the default settings can drop a matrix
entry of `1e-12` with a warning or reject one of `1e25` with a native error.
Choose units that keep your coefficients away from these extremes.

## Integer variables

To build a mixed-integer linear program (MILP), give one `VariableType`
per column in `integrality`. Use `VariableType.integer` for variables that
must take integer values and `VariableType.continuous` for the rest.
Omitting this array or setting every entry to `VariableType.continuous`
selects a continuous LP.

### Binary choices in a MILP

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

Each variable is either 0 or 1 because its type is `VariableType.integer`
and its bounds are 0 and 1. The single row limits their sum to 1, so the
best choice is the second item alone, `[0, 1]`.

### MIP bounds and gaps

For a mixed-integer program (MIP), `mipNodeCount` counts processed search
nodes. `mipDualBound` bounds the optimum from below for minimization and
from above for maximization. `mipGap` measures the relative gap between
that bound and the best feasible objective found so far (the incumbent).
A gap of 0.01 means 1%. A zero incumbent with a nonzero bound gives
an infinite gap. Missing counts are −1 and missing bounds or gaps are NaN.
The wrapper never reports dual vectors for a MIP.

## Quadratic objective

HiGHS uses the convention `0.5 x'Qx + cost' x + offset`. Store the lower
triangle of the symmetric Hessian Q in CSC format even when the constraints
use CSR.

### QP example with a cross term

Minimize `x² + xy + y² − 4x − 5y` over nonnegative x and y. The factor
of one half means that each squared term needs a 2 on the diagonal of Q.
The two symmetric off-diagonal entries together produce the single term xy.
Store the coefficient 1 just once, below the diagonal. The first column
contains 2 and 1, and the second contains just 2.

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

Choose how to handle API failures. The checked and throwing forms run
the same validation and call the same solver. In this table `s` is a
reusable `Solver`.

| Task | Checked | Throwing |
| --- | --- | --- |
| One-shot solve | `trySolve(model)` | `solve(model)` |
| Create a solver | `Solver.tryCreate()` | `Solver.create()` |
| Replace a model | `s.tryLoad(model)` | `s.load(model)` |
| Save a snapshot | `s.trySolve()` | `s.solve()` |
| Fill your arrays | `s.trySolveInto(buffers)` | `s.solveInto(buffers)` |
| Change variable bounds | `s.tryChangeColBounds(j, lo, hi)` | `s.changeColBounds(j, lo, hi)` |
| Change constraint bounds | `s.tryChangeRowBounds(i, lo, hi)` | `s.changeRowBounds(i, lo, hi)` |
| Change a linear cost | `s.tryChangeColCost(j, cost)` | `s.changeColCost(j, cost)` |
| Change several linear costs | `s.tryChangeColCosts(cols, costs)` | `s.changeColCosts(cols, costs)` |
| Edit a constraint coefficient | `s.tryChangeCoefficient(i, j, a)` | `s.changeCoefficient(i, j, a)` |
| Replace the objective constant | `s.tryChangeObjectiveOffset(offset)` | `s.changeObjectiveOffset(offset)` |
| Change direction | `s.tryChangeSense(sense)` | `s.changeSense(sense)` |
| Set an option | `s.trySetOption(option, value)` | `s.setOption(option, value)` |
| Control presolve | `s.trySetPresolve("off")` | `s.setPresolve("off")` |

See [batch updates](#update-several-costs-or-bounds) for the range and
index arguments accepted by the cost and bound methods.

### Did the call succeed?

Checked operations return a `Status` or a `Checked!T` containing `status`
and `value`. Both types are `@mustuse`, so the compiler catches
accidentally discarded results. Read the value only when
`status.ok` is true. Calling `orThrow()` performs that check for you and
raises `HighsException` on failure. Its `status` field preserves the code
and detail. Calling `orThrow()` on a successful `Checked!Solver` transfers
ownership, so the checked result can supply the solver only once.

| Code | What it means |
| --- | --- |
| `success` | The operation completed. |
| `warning` | The operation completed with a warning. Inspect `detail` and any result. |
| `uninitialized` | The result is new or its solver has already been transferred. |
| `invalidArgument` | Check the inputs, dimensions or output slices. |
| `invalidState` | Open a solver or load a model before this operation. |
| `incompatibleLibrary` | Check the version and integer width of the loaded library against the headers. |
| `nativeError` | HiGHS failed an operation. Check `detail` for the operation or reason. |

Only `success` and `warning` make `status.ok` true. A load warning persists
in `SolveInfo.warning` until the model is replaced. A warning while solving
or extracting results applies to that solve. Check each setter's returned
status for its own warnings.

### What did HiGHS find?

Read `modelStatus` for the outcome. Only `ModelStatus.optimal` establishes
optimality within the configured tolerances. An infeasible candidate during
the search does not prove the model infeasible.

| `ModelStatus` member | What it means |
| --- | --- |
| `optimal` | HiGHS found an optimum within tolerance. Check `hasPrimal` before reading the objective and point. |
| `infeasible` | HiGHS proved the constraints cannot all hold. |
| `unbounded` | The objective can improve without limit. A feasible point may still be available. |
| `unboundedOrInfeasible` | HiGHS has not distinguished between those two outcomes. |
| `timeLimit`, `iterationLimit`, `solutionLimit`, `memoryLimit` | A limit stopped the solve. A MIP node limit can produce `solutionLimit`. |
| `interrupt`, `highsInterrupt` | The solve was interrupted. As with a limit, check `hasPrimal` for a feasible point. |
| `objectiveBound`, `objectiveTarget` | HiGHS reached an objective stopping criterion. |
| `empty`, `unknown`, `notSet` | The status alone gives no conclusion about optimality or feasibility. |

If `Highs_run` itself fails, the checked API returns `Code.nativeError`
and the throwing API raises `HighsException`. The error members of
`ModelStatus` mirror the native enum. Always check the operation's status
before interpreting a checked result.

`hasPrimal` and `hasDual` describe which solution components are available.
Without a feasible primal point, `objective` is NaN. Dual vectors require
both a feasible primal and a feasible dual. Check `primalStatus` and
`dualStatus` for the underlying assessments. `basisValid` records whether
HiGHS reported a valid basis. No basis vectors are fetched. The iteration
counts `simplexIterations`, `ipmIterations` and `qpIterations` use −1
when unavailable.

HiGHS 1.16.1 returns `ModelStatus.empty` immediately for a model with
zero columns, even if it has row bounds. This gives no feasibility
conclusion. With at least one column, a row without coefficients has
activity zero and its bounds still apply.

The D interface keeps the native solver alive until it finishes reading
the results. That lets it retrieve a feasible solution after a warning.
The [HiGHS 1.16.1 one-call C functions](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/highs/interfaces/highs_c_api.cpp)
can skip copying results when a run returns a warning.

## Reuse and storage

Create a solver with `Solver.create()` and keep it on one thread. It
closes when it leaves scope. You can also call `close()` explicitly,
even more than once. To transfer ownership, use `core.lifetime.move`.
The original variable then behaves like a closed solver.

A model borrows its arrays. Keep them alive and unchanged while the model
is in use. HiGHS [copies the data during loading](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/highs/lp_data/Highs.cpp).
Once `load` returns, changing your arrays has no effect on the loaded
model. Use the solver's change methods to update it. Row and column
indices start at zero.

- `changeColBounds` and `changeRowBounds` replace both endpoints. To
  change only one, pass the other endpoint again.
- `changeColCost` changes one linear cost. Use `changeColCosts` for several.
  Neither method changes the quadratic terms.
- `changeSense` switches a linear or mixed-integer model between
  minimization and maximization.
- `changeObjectiveOffset` replaces the constant term in the objective.
  For example, if the old offset is 3, `changeObjectiveOffset(5)` raises
  the objective by 2 at every feasible point.
- `changeCoefficient(row, col, value)` inserts or replaces one constraint
  coefficient. Use zero to remove an existing entry.
- Call `load` again to change the dimensions, Hessian or variable types.
  Inserting or removing many entries can involve repeated shifts of the
  sparse arrays. Consider loading a revised matrix in one call instead.

If validation rejects a replacement, the previous model remains usable.
If the native load itself fails, load a model successfully before solving again.

**Coefficient warnings.** HiGHS 1.16.1 treats a sufficiently small nonzero
value as zero. It warns when this removes an existing entry or leaves an
absent entry unchanged. Setting an already absent entry to exactly zero
also gives a warning. Check `tryChangeCoefficient(...).code` for `Code.warning`
at the time of the edit. The throwing form returns normally on a warning,
and the warning does not carry over to `SolveInfo.warning` on the next solve.

### Update several costs or bounds

For consecutive entries, give the first index and a slice of values.
For nonconsecutive entries, give a slice of strictly increasing `Index`
values. Each value corresponds to the index at the same position.

```d
import highsd;

void main() @safe
{
    auto solver = Solver.create();
    solver.load(LinearProgram([1, 1, 1], [0, 0, 0], [5, 5, 5],
        null, null, csr([0], null, null)));

    solver.changeColCosts(1, [-1, -2]);                // Columns 1 and 2
    solver.changeColBounds([0, 2], [1, 0], [5, 3]);   // 1 ≤ x₀ ≤ 5 and 0 ≤ x₂ ≤ 3
    auto result = solver.solve();
    assert(result.hasPrimal && result.colValue == [1, 5, 3]);
}
```

### Batch validation

As in the [cost and bound example](#update-several-costs-or-bounds),
supply equal-length lower and upper slices for `changeColBounds`.
`changeRowBounds` takes the same arguments. An empty batch succeeds on a
loaded model if its start is between zero and the row or column count,
inclusive, or its index slice is also empty.

Keep the aligned slices alive and unchanged during the call. You can reuse
them immediately afterward. The checked methods validate the whole batch
before passing it to HiGHS in one call. Invalid input leaves the model
unchanged. If HiGHS itself reports an error, reload the model before
relying on its contents. Use `tryChangeColCosts`, `tryChangeColBounds` or
`tryChangeRowBounds` to inspect the returned status, including warnings.

### Bound setter delegates

Direct calls such as `solver.changeColBounds(0, 1, 2)` still work. If you
used `auto update = &solver.changeColBounds;` in 0.2.x, the compiler now
needs a delegate type to select the scalar overload. For example, with a
loaded `solver`, you can bind a throwing setter and a checked setter.

```d
scope void delegate(size_t, double, double) @safe update = &solver.changeColBounds;
scope Status delegate(size_t, double, double) @safe @nogc check = &solver.tryChangeRowBounds;

update(0, 1, 2);
check(0, 1, 2).orThrow();
```

The same signatures work for rows and columns. Each delegate refers to the
original solver. Use it before moving or closing that solver.

### Who owns the results?

- `solve()` allocates a `SolveResult` snapshot. Its arrays survive later
  changes, solves and closure. Copies of a snapshot share the arrays.
  Unavailable vectors are null.
- `solveInto(buffers)` returns a `SolveInfo` with scalar results and
  writes the requested vectors into your arrays. The solver keeps no
  references to them. Pass `SolveBuffers.init` to skip all vectors.

The same `SolveInfo` fields are available on a snapshot through
`result.info` or directly, for example `result.objective` and `result.hasDual`.

| Buffer | Required length when requested | Contents | Read when |
| --- | --- | --- | --- |
| `colValue` | `solver.numCols` | Variable values | `hasPrimal` |
| `rowValue` | `solver.numRows` | Row sums at those values | `hasPrimal` |
| `colDual` | `solver.numCols` | Reduced costs | `hasDual` |
| `rowDual` | `solver.numRows` | Constraint duals | `hasDual` |

Leave a slice empty to skip that vector. Use aligned slices that do not
overlap. Give the solver exclusive use of them during the call. Validation
errors leave all buffers unchanged. When a solution component is unavailable,
its buffer retains its previous contents. If the native call to extract a
solution fails, discard all buffer contents.

For example, the [first LP](../README.md#a-first-solve) has row activities
`[2.25, 5, 6]`. The first constraint has slack and its row dual is zero.
The other two are at their lower bounds. Each has a row dual of 0.25.
Increasing either lower bound by a small amount raises the minimum by
0.25 times that amount while the same basis remains optimal.

### Reuse a variable buffer

If your application uses Mir, you can [pass a vector directly](mir.md).
The new overloads leave ordinary `SolveBuffers` calls unchanged. If you
take a delegate with `&solver.solveInto` or `&solver.trySolveInto`,
specify its type even if you only use D arrays.

```d
scope SolveInfo delegate(SolveBuffers) @safe run = &solver.solveInto;
scope Checked!SolveInfo delegate(SolveBuffers) @safe @nogc check = &solver.trySolveInto;
```

Minimize x subject to 0 ≤ x ≤ 4 and 2 ≤ x ≤ 3. Change the constraint
to x = 3 and reuse the array that held the first solution.

```d
import highsd;

void main() @safe
{
    auto solver = Solver.create();
    solver.load(LinearProgram([1], [0], [4], [2], [3], csc([0, 1], [0], [1])));

    double[1] x;
    auto buffers = SolveBuffers(colValue: x[]);
    auto first = solver.solveInto(buffers);
    assert(first.hasPrimal && x[0] == 2);

    solver.changeRowBounds(0, 3, 3);
    auto next = solver.solveInto(buffers);
    assert(next.hasPrimal && x[0] == 3);
    assert(first.objective == 2); // The scalar result of the first solve is unchanged.
}
```

`Solver.tryCreate`, `tryLoad`, checked setters and `trySolveInto` are
`@nogc`. They avoid D garbage collector allocations. HiGHS still allocates
native memory. The checked API handles reported errors. Native C++
exceptions and allocation failures can fall outside that contract.

### Example with two suppliers

The [supplier example](../example/buffers/source/app.d) finds the cheapest
way to fill three orders. One supplier can deliver four units at a cost
of 1 each. The other can deliver two at a cost of 3 each. Each order is a
separate solve. Run it from the checkout with
`dub run --root=example/buffers --skip-registry=all`.

| Units needed | Quantities from each supplier | Total cost |
| ---: | --- | ---: |
| 3 | `[3, 0]` | 3 |
| 5 | `[4, 1]` | 7 |
| 7 | Infeasible | — |

`loadSuppliers` builds the model from stack arrays. For each order,
`meetDemand` changes both bounds of the same row and asks HiGHS to write
the two quantities into the same array. Both functions are `@safe @nogc`.
The last order exceeds total capacity. The call succeeds, but `hasPrimal`
is false. Reading the array then would give the previous order's quantities.

The [Mir example](mir.md) compares two price lists for the five-unit order.
It writes the revised quantities into a row of a Mir matrix.

## Options

A new solver is quiet. Use `solver.setOption(BoolOption.output, true)`
to enable progress messages. Options stay in effect when you load another
model on the same solver. Use `trySetOption` to inspect warnings or
handle an invalid setting without an exception.

| Option | Allowed values and meaning | Default |
| --- | --- | --- |
| `BoolOption.output` | Enable HiGHS messages | `false` |
| `BoolOption.logToConsole` | Print enabled messages to the console | `true` |
| `DoubleOption.timeLimit` | Nonnegative seconds, including positive infinity | `double.infinity` |
| `DoubleOption.primalTolerance` | Finite primal feasibility tolerance of at least 1e-10 | 1e-7 |
| `DoubleOption.dualTolerance` | Finite dual feasibility tolerance of at least 1e-10 | 1e-7 |
| `DoubleOption.mipRelativeGap` | Finite nonnegative fraction | 1e-4 (0.01%) |
| `IntOption.simplexIterationLimit` | Nonnegative limit on LP simplex iterations | `Index.max` |
| `IntOption.mipNodeLimit` | Nonnegative limit on MIP nodes | `Index.max` |
| `IntOption.mipImprovingSolutionLimit` | Number of improving MIP solutions, at least one | `Index.max` |

### Time limits across solves

Use `solver.setOption(DoubleOption.timeLimit, 10.0)` for a ten-second
budget. In
[HiGHS 1.16.1](https://github.com/ERGO-Code/HiGHS/blob/v1.16.1/highs/interfaces/highs_c_api.h),
successive solves on the same solver share this budget. If a solve stops
at the limit, [check `hasPrimal`](#what-did-highs-find) for a feasible
point. For a fresh budget on each run, create a new solver or use the
raw API's `Highs_zeroAllClocks` on a handle you manage yourself.

### Presolve

Presolve simplifies the model before optimization. Use `setPresolve` or
`trySetPresolve` with `"choose"` (the default), `"on"` or `"off"`.
The strings are case-sensitive and embedded NULs are rejected.

## API reference

Start with [highsd](../source/highsd/package.d) for a one-shot solve.
[highsd.model](../source/highsd/model.d) describes the input arrays and
[highsd.solver](../source/highsd/solver.d) lists the operations on a loaded
model. Use [highsd.result](../source/highsd/result.d) to interpret the
solution and [highsd.status](../source/highsd/status.d) for API errors.

You can [build the searchable site](../site/README.md) or generate just
the API pages offline. For the latter, complete [native setup](native.md)
and run this command from the highsd checkout.

```sh
dub build --build=docs --compiler=dmd --skip-registry=all
```

Open `docs/package.html` in a browser. It links to the model, solver,
result, status and raw API pages. You can also build the pages with
`--compiler=ldc2`. The examples on those pages run as part of `dub test`.
The declaration of `Index` reflects the headers selected at build time.
Add `--force` to regenerate the pages after changing installations.

For advanced features, `import c = highsd.raw;` exposes the installed
[C API](https://ergo-code.github.io/HiGHS/dev/interfaces/c_api/). Check
each native return code. Pair every successful `c.Highs_create()` with
one `c.Highs_destroy(handle)`. A high-level solver manages its own handle.

## Verification

The [test workflow](../.github/workflows/test.yml) builds the standard
HiGHS shared library on Windows and Ubuntu for both integer widths.
It runs DMD and LDC, plus a Linux job for the minimum DMD version.
The native build and compiler setup require network access. The core DUB
checks start with an empty cache and run with registry access disabled.
The Ubuntu jobs then run the [optional Mir example](mir.md) with registry
access and a separate cache. The `dip1000` configuration also checks that
returning views over local arrays fails to compile.

```sh
dub test --root=example/mir --compiler=dmd
dub test --root=example/mir --config=dip1000 --compiler=dmd
dub run --root=example/mir --build=release --compiler=dmd
dub run --root=example/mir --config=dip1000 --build=release --compiler=dmd
```

From the checkout, choose an explicit compiler and a fresh `DUB_HOME` for
each compiler and ABI. Run the commands below with DMD and LDC.

```sh
dub test --compiler=dmd --skip-registry=all
dub run --root=tests/numerical --build=release --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --build=release --compiler=dmd --skip-registry=all
dub run --root=example --compiler=dmd --skip-registry=all
dub run --root=example/buffers --compiler=dmd --skip-registry=all
dub run --root=benchmarks/repeated --build=release --compiler=dmd --skip-registry=all
dub run --root=benchmarks/updates --build=release --compiler=dmd --skip-registry=all
dub build --build=docs --compiler=dmd --skip-registry=all
```

The [numerical tests](../tests/numerical/source/app.d) use both CSC and CSR
for sparse LPs, constrained convex QPs and binary knapsacks. They check LP
optima and duals with and without row scaling and compare knapsack results
with independently enumerated optima.

A separate check uses a CSC model for 500 solver lifetimes. It moves each
solver and checks the solution buffers before and after an infeasible solve.
All these checks run in release mode, as do the checks in the separate
[consumer](../tests/consumer/source/app.d).

On Windows, test with the standard upstream DLL, which also exports
`printf`. Run `./tests/consumer/check-imports.ps1` in Developer PowerShell
after each consumer build. It uses `dumpbin` to check that the executable
imports only `Highs_*` functions from `highs.dll`. When updating HiGHS,
[recheck the Windows link workaround](native.md#rechecking-the-workaround-on-highs-upgrades).

To test ABI rejection on Linux after building the consumer, set
`LD_LIBRARY_PATH` for that process alone to the opposite-width installation's
lib directory and run `tests/consumer/build/highsd-consumer --expect-mismatch`.

The [repeated-solve benchmark](../benchmarks/README.md) compares owned
snapshots and caller buffers. It checks all four vectors and rejects D GC
allocations on the caller path. The [update benchmark](../benchmarks/README.md#updating-a-loaded-model)
compares single edits, batch edits and model replacement. See the
[release checklist](0.3.0.md) for native sanitizer checks.

### Test a versioned dependency

The usual consumer depends on the checkout by path. To check the same
program with an exact version in its `dub.json`, run the following from
the repository root after [native setup](native.md). Use Python 3.8 or
later. On Windows you can substitute `py -3` for `python3`.

```sh
python3 tests/versioned.py dmd 0.3.0
python3 tests/versioned.py ldc2 0.3.0
```

The [script](../tests/versioned.py) creates a temporary application and
an empty `DUB_HOME`. It registers the checkout with `dub add-local`, checks
that `dub describe` resolves the expected directory and version, then
runs the consumer in release mode. The script directs DUB's temporary
builds to the same disposable directory so it leaves existing library
files in the checkout untouched. This works before tagging and uses no
registry access.
