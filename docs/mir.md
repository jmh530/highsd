# Using Mir ndslices with highsd

For a contiguous Mir ndslice backed by a D array, `.field` gives you a
D slice that highsd can use directly. Use `.sliced` to view a highsd
solution as an ndslice. Both views share the original storage.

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
still leaves three to buy from the first.

```text
First order [4, 1] costs 7
Revised order [3, 2] costs 11
```

The first solve returns a snapshot. With `import mir.ndslice.slice : sliced;`
in scope, `auto first = original.colValue.sliced;` gives a view of the
snapshot's variable values. Check `original.hasPrimal` before using them.
The view survives later solves and closing the solver. Writing through a
mutable view also changes the snapshot.

## Write directly into a row

Suppose `solver` already holds the supplier model. Each row of `prices`
contains one price list. Each row of `table` has room for two quantities
and a total cost. Here is the update using the throwing API.

```d
const(double)[4] costs = [1, 3, 3, 1];
auto prices = costs[].sliced(2, 2);
double[6] entries;
auto table = entries[].sliced(2, 3);
auto quantities = table[0 .. $, 0 .. 2];

solver.changeColCosts(0, prices[1].field);
auto info = solver.solveInto(SolveBuffers(colValue: quantities[1].field));
if (info.hasPrimal)
    table[1, 2] = info.objective;
```

The last column leaves a gap between the two rows of `quantities`.
Each row is contiguous. The second row's `.field` is exactly `entries[3 .. 5]`,
so HiGHS can write both quantities without touching the total cost.
The example's `quote` function uses the checked API for the same update
and solve. It is `@safe @nogc`. HiGHS still allocates native memory.

## Choosing a view

- **Inputs** can be read-only. Use `const(double)[]` or `double[]` for
  numerical data and highsd's `Index` alias for sparse offsets and
  indices. Keep the backing arrays alive until `load` returns. HiGHS
  copies the model, so later edits to the arrays do not update the solver.
- **Outputs** need writable, aligned `double[]` slices of the
  [required lengths](guide.md#who-owns-the-results). Give the solver
  exclusive use of nonoverlapping buffers during the call. Check `hasPrimal`
  or `hasDual` before reading each requested vector. An unavailable vector
  leaves the old contents in place.
- **Strided or computed views** may have no suitable D slice. For a
  strided column, solve into a contiguous buffer and copy the values into
  the column after checking availability. The example does this for a
  table with one row per supplier.
