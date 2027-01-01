/// Integration tests for the optional Mir overloads.
module interop;

version (unittest):

import highsd;
import mir.ndslice.slice : sliced;

@safe unittest
{
    import mir.ndslice.topology : map;
    import std.exception : assertThrown;

    auto solver = Solver.create();
    double[4] data = [1, 3, 3, 1];
    auto prices = data[].sliced(2, 2);
    double[3] output = [-1, -1, -1];
    auto x = output[].sliced;
    assert(solver.trySolveInto(x).status.code == Code.invalidState);
    auto lp = linearProgram(cost: prices[0], colLower: [0, 0], colUpper: [4, 2],
        rowLower: [5], rowUpper: [5], matrix: csr([0, 2], [0, 1], [1, 1]), offset: 2);
    assert(lp.cost is data[0 .. 2]);
    solver.load(lp);
    data[0] = double.nan;
    assert(solver.tryChangeColCosts(0, prices[0]).code == Code.invalidArgument);
    assertThrown!HighsException(solver.changeColCosts(1, prices[1]));
    foreach (n; [0, 1, 3])
    {
        assert(solver.trySolveInto(x[0 .. n]).status.code == Code.invalidArgument);
        assertThrown!HighsException(cast(void) solver.solveInto(x[0 .. n]));
        assert(output == [-1.0, -1, -1]);
    }
    auto original = solver.solveInto(x[0 .. 2]);
    assert(original.hasPrimal && original.objective == 9 && output == [4.0, 1, -1]);
    const revised = prices[1];
    solver.changeColCosts(0, revised);
    auto next = solver.solveInto(x[0 .. 2]);
    assert(next.hasPrimal && next.objective == 13 && output == [3.0, 2, -1]);
    solver.close();
    assert(solver.trySolveInto(x[0 .. 0]).status.code == Code.invalidState);

    float[2] floats;
    auto computed = x.map!"a * 2";
    static assert(__traits(compiles, solver.trySolveInto(x)));
    static assert(!__traits(compiles, solver.trySolveInto(revised)));
    static assert(!__traits(compiles, solver.solveInto(prices)));
    static assert(!__traits(compiles, solver.tryChangeColCosts(0, prices)));
    static assert(!__traits(compiles, solver.changeColCosts(0, prices[0 .. $, 1])));
    static assert(!__traits(compiles, solver.changeColCosts(0, computed)));
    static assert(!__traits(compiles, solver.trySolveInto(computed)));
    static assert(!__traits(compiles, solver.trySolveInto(floats[].sliced)));
}

@safe @nogc unittest
{
    const(double)[2] prices = [1, 3], lower = [0, 0], upper = [4, 2], ones = [1, 1];
    double[1] demand = [5];
    Index[3] starts = [0, 1, 2];
    Index[2] rows = [0, 0];
    auto a = csc(starts[], rows[].sliced, ones[]);
    assert(a.starts is starts[] && a.indices is rows[] && a.values is ones[]);
    assert(a.format == MatrixFormat.csc);
    VariableType[2] types = [VariableType.continuous, VariableType.integer];
    auto lp = linearProgram(cost: prices[], colLower: lower[].sliced, colUpper: upper[],
        rowLower: demand[].sliced, rowUpper: demand[], matrix: a, sense: Sense.maximize,
        offset: 3, integrality: types[].sliced);
    assert(lp.cost is prices[] && lp.colLower is lower[] && lp.rowLower is demand[]);
    assert(lp.integrality is types[] && lp.offset == 3 && lp.sense == Sense.maximize);
    auto owner = Solver.tryCreate();
    assert(owner.status.ok);
    auto loaded = owner.value.tryLoad(lp);
    assert(loaded.ok);
    double[2] x, reduced;
    double[1] activity, dual;
    auto buffers = solveBuffers(x[].sliced, activity[], reduced[], dual[].sliced);
    assert(buffers.colValue is x[] && buffers.rowDual is dual[]);
    auto mip = owner.value.trySolveInto(buffers);
    assert(mip.status.ok && mip.value.hasPrimal && !mip.value.hasDual);
    assert(mip.value.objective == 12 && x[0] == 3 && x[1] == 2);
    lp.integrality = null;
    loaded = owner.value.tryLoad(lp);
    assert(loaded.ok);
    auto result = owner.value.trySolveInto(buffers);
    assert(result.status.ok && result.value.hasDual && activity[0] == 5);
    assert(dual[0] == 1 && reduced[0] == 0 && reduced[1] == 2);
    auto onlyDual = solveBuffers(rowDual: dual[].sliced);
    assert(onlyDual.rowDual is dual[] && onlyDual.colValue is null);
    auto selected = solveBuffers(rowDual: dual[].sliced, colValue: x[]);
    assert(selected.colValue is x[] && selected.rowDual is dual[]);
    assert(selected.rowValue is null && selected.colDual is null);
    auto reversed = solveBuffers(colDual: reduced[].sliced, colValue: x[].sliced);
    assert(reversed.colValue is x[] && reversed.colDual is reduced[]);
    assert(reversed.rowValue is null && reversed.rowDual is null);
    auto overlap = solveBuffers(colValue: x[], rowValue: x[0 .. 1].sliced);
    assert(owner.value.trySolveInto(overlap).status.code == Code.invalidArgument);
    static assert(!__traits(compiles, solveBuffers(prices[].sliced)));
    static assert(!__traits(compiles, solveBuffers(x)));
    static assert(!__traits(compiles, solveBuffers(x[].sliced(1, 2))));
    static assert(!__traits(compiles, csr(prices[].sliced, rows[], ones[])));
    static assert(!__traits(compiles, csc(starts[], rows[], ones[].sliced(1, 2))));
}

@safe unittest
{
    // Each literal gets its element type from the factory, including when
    // a Mir vector appears between two literals.
    auto lower = [0.0, 0.0].sliced;
    auto demand = [5.0].sliced;
    auto a = csr([0, 2], [0, 1], [1, 1]);
    auto lp = linearProgram(cost: [1, 3], colLower: lower, colUpper: [4, 2],
        rowLower: [5], rowUpper: demand, matrix: a);
    assert(&lp.colLower[0] is &lower[0] && &lp.rowUpper[0] is &demand[0]);
    auto first = solve(lp);
    assert(first.hasPrimal && first.objective == 7);

    auto types = [VariableType.integer, VariableType.integer].sliced;
    auto upper = [4.0, 2.0].sliced;
    auto cost = [3.0, 1.0].sliced;
    auto mip = linearProgram(integrality: types, cost: cost, colLower: [0, 0],
        colUpper: upper, rowLower: demand, rowUpper: [5], matrix: a);
    assert(&mip.integrality[0] is &types[0] && &mip.colUpper[0] is &upper[0]);
    auto next = solve(mip);
    assert(next.hasPrimal && next.objective == 11);

    int[] stored = [0, 0];
    auto wrong = [0.0f, 0.0f].sliced;
    static assert(!__traits(compiles, linearProgram(cost, stored, upper, [5], [5], a)));
    static assert(!__traits(compiles, linearProgram(cost, wrong, upper, [5], [5], a)));
    static assert(!__traits(compiles, linearProgram(cost, lower, upper, [5], [5], a,
        integrality: cost)));
}

@safe unittest
{
    auto cost = [-4.0, -5.0].sliced;
    auto linear = linearProgram(cost, [0, 0], [5, 5], null, null, csc([0, 0, 0], null, null));
    auto values = [2.0, 1.0, 2.0].sliced;
    auto qp = quadraticProgram(linear, csc([0, 2, 3], [0, 1, 1], values));
    assert(&qp.hessian.values[0] is &values[0]);
    auto result = solve(qp);
    import std.math : abs;
    assert(result.hasPrimal && abs(result.objective + 7) < 1e-7);
}
