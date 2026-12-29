import highsd;
import std.stdio : writeln;

// The two suppliers charge 1 and 3 per unit and can deliver 4 and 2 units.
// The single constraint sets their combined delivery equal to demand.
private Status loadSuppliers(ref Solver solver) @safe @nogc
{
    double[2] cost = [1, 3], lower = [0, 0], upper = [4, 2];
    double[1] demand = [0];
    Index[3] starts = [0, 1, 2];
    Index[2] rows = [0, 0];
    double[2] values = [1, 1];
    // HiGHS copies the model before these arrays leave scope.
    return solver.tryLoad(LinearProgram(cost[], lower[], upper[], demand[], demand[],
        csc(starts[], rows[], values[])));
}

private Checked!SolveInfo meetDemand(ref Solver solver, double demand,
    scope double[] quantities) @safe @nogc
{
    auto change = solver.tryChangeRowBounds(0, demand, demand);
    if (!change.ok) return Checked!SolveInfo(change);
    return solver.trySolveInto(SolveBuffers(colValue: quantities));
}

void main() @safe
{
    auto solver = Solver.create();
    loadSuppliers(solver).orThrow();
    double[2] quantities;
    foreach (demand; [3, 5, 7])
    {
        auto info = meetDemand(solver, demand, quantities[]).orThrow();
        writeln("Demand ", demand, "  ", info.modelStatus);
        // Without a feasible point the array still holds the previous delivery.
        if (info.hasPrimal)
            writeln("  Order ", quantities[], " for a total cost of ", info.objective);
    }
}
