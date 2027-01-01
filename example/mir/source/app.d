/// Compare two price lists for an order of five units from two suppliers.
module app;

import highsd;
import mir.ndslice.slice : Slice, sliced;
import std.exception : enforce;
import std.stdio : writeln;

// Supplier capacities are four and two. The single row fixes the total order.
private Status loadSuppliers(ref Solver solver, scope Slice!(const(double)*) prices)
    @safe @nogc
{
    double[2] lower = [0, 0], upper = [4, 2];
    double[1] demand = [5];
    Index[2] starts = [0, 2], columns = [0, 1];
    double[2] coefficients = [1, 1];
    auto matrix = csr(starts[].sliced, columns[], coefficients[].sliced);
    return solver.tryLoad(linearProgram(prices, lower[], upper[].sliced,
        demand[], demand[], matrix));
}

// The two contiguous views can refer to rows in different matrices.
private Checked!SolveInfo quote(ref Solver solver, scope Slice!(const(double)*) prices,
    scope Slice!(double*) quantities) @safe @nogc
{
    auto change = solver.tryChangeColCosts(0, prices);
    if (!change.ok) return Checked!SolveInfo(change);
    return solver.trySolveInto(quantities);
}

void main() @safe
{
    const(double)[4] costs = [1, 3, 3, 1];
    auto prices = costs[].sliced(2, 2);
    auto solver = Solver.create();
    loadSuppliers(solver, prices[0]).orThrow();

    // View the first solution without copying it. Keep the snapshot for comparison.
    auto original = solver.solve();
    enforce(original.modelStatus == ModelStatus.optimal && original.hasPrimal);
    auto first = original.colValue.sliced;
    enforce(&first[0] is &original.colValue[0] && first[0] == 4 && first[1] == 1);
    enforce(original.objective == 7);
    writeln("First order ", original.colValue, " costs ", original.objective);

    // Each row holds two quantities followed by the total cost. Excluding the
    // total leaves a gap between rows. Each row is still contiguous.
    double[6] entries = [0, 0, -1, 0, 0, -1];
    auto table = entries[].sliced(2, 3);
    auto quantities = table[0 .. $, 0 .. 2];
    quantities[0][] = first[];
    table[0, 2] = original.objective;

    auto revised = quote(solver, prices[1], quantities[1]).orThrow();
    enforce(revised.modelStatus == ModelStatus.optimal && revised.hasPrimal);
    enforce(&quantities[1, 0] is &entries[3] && table[1, 2] == -1);
    table[1, 2] = revised.objective;
    enforce(entries == [4.0, 1, 7, 3, 2, 11]);
    writeln("Revised order [", quantities[1, 0], ", ", quantities[1, 1],
        "] costs ", revised.objective);

    // With suppliers down the rows instead, the destination column is strided.
    // Copy the available solution one element at a time into the second column.
    double[4] history = [first[0], 0, first[1], 0];
    auto bySupplier = history[].sliced(2, 2);
    auto column = bySupplier[0 .. $, 1];
    foreach (i; 0 .. column.length)
        column[i] = quantities[1, i];
    enforce(history == [4.0, 3, 1, 2]);

    // A request for seven units exceeds capacity. No new quantities are available.
    solver.changeRowBounds(0, 7, 7);
    double[1] total = [-1];
    auto buffers = solveBuffers(rowValue: total[], colValue: quantities[1]);
    auto missing = solver.solveInto(buffers);
    enforce(missing.modelStatus == ModelStatus.infeasible && !missing.hasPrimal);
    enforce(entries == [4.0, 1, 7, 3, 2, 11] && total[0] == -1);
    solver.close();
    enforce(first[0] == 4 && first[1] == 1);

    // Neither the padded matrix nor a strided column is a contiguous buffer.
    static assert(!__traits(compiles, solver.solveInto(quantities)));
    static assert(!__traits(compiles, solver.solveInto(column)));
    static assert(!__traits(compiles, solver.solveInto(prices[0])));
}
