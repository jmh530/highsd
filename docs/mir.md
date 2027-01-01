# Using Mir ndslices with highsd

Mix D slices and contiguous Mir vectors when building a model or choosing
solution buffers. A contiguous matrix row works too. These factories are
available in this checkout. With highsd 0.3.1, use
the [D slice forms](#using-the-d-slice-api).

Only the application needs [mir-algorithm](https://code.dlang.org/packages/mir-algorithm).
The [example package](../example/mir/dub.json) uses `~>3.22.5`.
After [setting up HiGHS](native.md), run it from the highsd checkout.
DUB needs registry access on the first run.

```sh
dub run --root=example/mir --build=release --compiler=dmd
```

## Compare two price lists

The [example](../example/mir/source/app.d) finds the cheapest way to buy
five units. The first supplier can deliver four units and the second can
deliver two. When prices change from `[1, 3]` to `[3, 1]`, the second
supplier becomes cheaper. Buying the full two units from that supplier
still leaves three to buy from the first. Each row of `prices` holds one
price list. The solver writes the quantities into the matching row of
`orders`.

```d
import highsd;
import mir.ndslice.slice : sliced;
import std.stdio : writeln;

void main() @safe
{
    const(double)[4] costs = [1, 3, 3, 1];
    auto prices = costs[].sliced(2, 2);
    auto lower = [0.0, 0.0].sliced;
    auto lp = linearProgram(
        cost: prices[0], colLower: lower, colUpper: [4, 2],
        rowLower: [5], rowUpper: [5], matrix: csr([0, 2], [0, 1], [1, 1])
    );
    auto solver = Solver.create();
    solver.load(lp);

    double[4] storage;
    auto orders = storage[].sliced(2, 2);
    auto first = solver.solveInto(orders[0]);
    if (first.hasPrimal)
        writeln("First order [", orders[0, 0], ", ", orders[0, 1], "] costs ", first.objective);

    solver.changeColCosts(0, prices[1]);
    auto revised = solver.solveInto(orders[1]);
    if (revised.hasPrimal)
        writeln("Revised order [", orders[1, 0], ", ", orders[1, 1], "] costs ", revised.objective);
}
```

```text
First order [4, 1] costs 7
Revised order [3, 2] costs 11
```

`linearProgram` returns a `LinearProgram` that borrows its inputs. Keep
the arrays alive and unchanged through `load`. HiGHS copies the model.
To update it, pass the first column index and the new costs to
`changeColCosts`.

## Mix D slices and Mir vectors

Each factory returns the usual highsd struct. It [borrows the backing
arrays](guide.md#borrowed-storage) without copying the elements or
retaining a Mir object.

| Call | Result | Inputs |
| --- | --- | --- |
| `linearProgram` | `LinearProgram` | Costs, column and row bounds, a sparse matrix and optional sense, offset and integrality |
| `csc` or `csr` | `SparseMatrix` | Offsets, indices and coefficients |
| `quadraticProgram` | `QuadraticProgram` | A continuous linear model and lower-triangular CSC Hessian |
| `solveBuffers` | `SolveBuffers` | Any of `colValue`, `rowValue`, `colDual` and `rowDual` |

Use `double` elements for costs, bounds and coefficients, `Index` for
sparse offsets and indices, and `VariableType` for integrality. In
`linearProgram`, you can write `[4, 2]` directly alongside a Mir bound.
D creates a `double[]` for that argument. If you store it in a variable
first, declare `double[] upper = [4, 2];`. With `auto upper = [4, 2];`,
D infers `int[]` and the factory cannot borrow it as doubles.

The sparse factories also infer the right types for literals. For
example, `csr(offsets[].sliced, [0, 1], [1, 1])` uses the installed
HiGHS index width for the column numbers and doubles for the coefficients.
Declare stored offsets and indices with `Index`. Pass a static D array as
`array[]` to borrow its storage.

For a continuous model, omit `integrality` or pass `null` or `[]`.
For integer variables, supply one `VariableType` per column.

To collect several vectors, replace the second `solveInto` call above
with the following code. You can name the buffers in any order and
omit the ones you don't need.

```d
double[1] activity, dual;
auto buffers = solveBuffers(rowDual: dual[].sliced, colValue: orders[1],
    rowValue: activity[]);
auto revised = solver.solveInto(buffers);
if (revised.hasPrimal) writeln("Units ordered ", activity[0]);
if (revised.hasDual) writeln("Demand dual ", dual[0]);
```

The solver writes into the supplied storage. An omitted or empty buffer
skips that vector. Passing a Mir vector directly to `solver.solveInto`
always requests variable values.

## Choosing a view

- **Costs** can be read-only. Use a one-dimensional, contiguous view backed
  by doubles. The [runnable example](../example/mir/source/app.d) uses
  `tryChangeColCosts` and `trySolveInto` in an `@safe @nogc` function.
  HiGHS still allocates native memory.
- **Variable values** need a writable, aligned vector of exactly
  `solver.numCols` doubles. Give the solver exclusive use during the call.
  Check `hasPrimal` before reading it. If the solve produces no feasible
  point, the vector retains its previous contents. The usual
  [buffer rules](guide.md#who-owns-the-results) apply on failure.
- **Padded matrices** work row by row when each row is contiguous. The
  example leaves room for a total after each pair of quantities.
- **Strided columns, computed views and whole matrices** are rejected at
  compile time. For a strided destination, solve into a contiguous vector
  and copy the values into the column after checking `hasPrimal`.

For an owned snapshot, call `auto result = solver.solve();`. When
`result.hasPrimal` is true, `result.colValue.sliced` gives a Mir view
of its variable values. The view shares the snapshot's storage and
survives later solves and closing the solver.

## Using the D slice API

For a contiguous, array-backed ndslice, `.field` exposes a D slice without
copying. You can use this for calls that still take only D slices.
In 0.3.1, construct `LinearProgram` with `cost: prices[0].field` and
`colLower: lower.field`. Wrap each output row in `SolveBuffers`. For
example, the second solve becomes

```d
solver.changeColCosts(0, prices[1].field);
auto revised = solver.solveInto(SolveBuffers(colValue: orders[1].field));
```
