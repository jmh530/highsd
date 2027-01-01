module app;

import highsd;
import c = highsd.raw;
import std.exception : enforce;
import std.stdio : writeln;
import std.math : abs;

private void checkLp() @safe
{
    auto lp = LinearProgram([1], [0], [4], [2], [2], csc([0, 1], [0], [1]));
    auto result = solve(lp);
    enforce(result.modelStatus == ModelStatus.optimal && result.hasPrimal &&
        abs(result.objective - 2) < 1e-8, "Equality LP failed");
    lp.matrix = csc([0, 2], [0], [1]);
    enforce(trySolve(lp).status.code == Code.invalidArgument, "Bad terminal offset accepted");
    try
    {
        cast(void) solve(lp);
        throw new Exception("Expected validation exception");
    }
    catch (HighsException e)
    {
        enforce(e.status.code == Code.invalidArgument, "Inconsistent checked and throwing APIs");
    }
}

private void checkSparseFormats() @safe
{
    Csc original = Csc([0, 2, 5], [1, 2, 0, 1, 2], [1, 3, 1, 2, 2]);
    auto lp = LinearProgram([1, 1], [0, 1], [4, double.infinity],
        [-double.infinity, 5, 6], [7, 15, double.infinity], original, offset: 3);
    Csc saved = lp.matrix;
    enforce(saved.format == MatrixFormat.csc, "Changed Csc default");
    SparseMatrix rows = csr([0, 1, 3, 5], [1, 0, 1, 0, 1], [1, 1, 2, 3, 2]);
    lp.matrix = rows;
    auto solver = Solver.create();
    solver.load(lp);
    foreach (bad; [
        csr([0, 1, 2], [0, 1], [1, 1]),
        csr([0, 2, 1, 2], [0, 1], [1, 1]),
        csr([0, 0, 0, 1], [2], [1]),
        csr([0, 0, 0, 2], [1, 1], [1, 1]),
        csr([0, 0, 0, 2], [1, 0], [1, 1])])
    {
        lp.matrix = bad;
        enforce(solver.tryLoad(lp).code == Code.invalidArgument, "Invalid CSR accepted");
    }
    lp.matrix = saved;
    lp.matrix.format = cast(MatrixFormat) 99;
    enforce(solver.tryLoad(lp).code == Code.invalidArgument, "Unknown format accepted");
    lp.matrix = saved;
    auto qp = QuadraticProgram(lp, csr([0, 1, 2], [0, 1], [2, 2]));
    enforce(solver.tryLoad(qp).code == Code.invalidArgument, "CSR Hessian accepted");
    auto result = solver.solve();
    enforce(result.hasPrimal && abs(result.objective - 5.75) < 1e-8,
        "Rejected load changed the CSR model");
    solver.load(lp);
    auto restored = solver.solve();
    enforce(restored.hasPrimal && abs(restored.objective - result.objective) < 1e-8,
        "Failed to restore CSC model");
}

private void checkCoefficientWarnings() @safe
{
    auto solver = Solver.create();
    solver.load(LinearProgram([1], [0], [2], [1], [2], csc([0, 1], [0], [1])));
    auto original = solver.solve();
    enforce(original.hasPrimal && original.objective == 1, "Initial constraint");

    auto removed = solver.tryChangeCoefficient(0, 0, 1e-12);
    enforce(removed.code == Code.warning && removed.detail == "Highs_changeCoeff",
        "Missing warning for removal of an existing coefficient");
    auto afterRemoval = solver.solve();
    enforce(afterRemoval.modelStatus == ModelStatus.infeasible && !afterRemoval.warning,
        "Expected an infeasible empty row without a solve warning");

    auto absent = solver.tryChangeCoefficient(0, 0, 0);
    enforce(absent.code == Code.warning && absent.detail == "Highs_changeCoeff",
        "Missing warning for zeroing an absent coefficient");
    auto afterZero = solver.solve();
    enforce(afterZero.modelStatus == ModelStatus.infeasible && !afterZero.warning,
        "Zeroing an absent coefficient changed the outcome or leaked a warning");
}

private void checkBatchEdits() @safe
{
    auto solver = Solver.create();
    solver.load(LinearProgram([1, 2, 3], [0, 0, 0], [1, 1, 1], [0, 0], [1, 1],
        csc([0, 1, 3, 4], [0, 0, 1, 1], [1, 1, 1, 1]), Sense.maximize,
        integrality: [VariableType.integer, VariableType.integer, VariableType.integer]));
    auto original = solver.solve();
    enforce(original.hasPrimal && original.objective == 4, "Initial binary objective");
    enforce(solver.tryChangeColCosts(3, null).ok &&
        solver.tryChangeRowBounds(2, null, null).ok &&
        solver.tryChangeColBounds(null, null, null).ok, "Empty updates");
    foreach (status; [
        solver.tryChangeColCosts(size_t.max, null),
        solver.tryChangeColBounds(size_t.max, [0], [1]),
        solver.tryChangeRowBounds(1, [0, 0], [1, 1]),
        solver.tryChangeColCosts(2, [1, 1]),
        solver.tryChangeColBounds(0, [0], [1, 1]),
        solver.tryChangeColCosts([0], [0, 1]),
        solver.tryChangeRowBounds([0, 0], [0, 0], [0, 1]),
        solver.tryChangeColCosts([2, 0], [0, 1]),
        solver.tryChangeColBounds([-1], [0], [1]),
        solver.tryChangeRowBounds([0, 2], [0, 0], [0, 1]),
        solver.tryChangeColCosts([0, Index.max], [0, 1]),
        solver.tryChangeColCosts(0, [99, double.nan]),
        solver.tryChangeColCosts([0, 2], [99, double.infinity]),
        solver.tryChangeColBounds([0, 2], [0, 2], [0, 1]),
        solver.tryChangeRowBounds(0, [0, double.nan], [0, 1])])
        enforce(status.code == Code.invalidArgument, "Invalid batch accepted");
    auto unchanged = solver.solve();
    enforce(unchanged.hasPrimal && unchanged.objective == 4 &&
        unchanged.colValue == original.colValue, "Partial batch applied");

    solver.changeColCosts([0, 2], [3, 4]);
    solver.changeRowBounds(0, [0, 0], [2, 2]);
    solver.changeColBounds([0, 2], [0, 0], [0, 1]);
    auto revised = solver.solve();
    enforce(revised.hasPrimal && !revised.hasDual && revised.objective == 6 &&
        revised.colValue == [0, 1, 1], "Binary batch update");
    solver.changeCoefficient(1, 2, 2);
    solver.changeObjectiveOffset(3);
    auto finalMip = solver.solve();
    enforce(finalMip.hasPrimal && finalMip.objective == 7 && finalMip.mipDualBound == 7 &&
        finalMip.colValue == [0, 0, 1], "Revised MIP objective or bound");
}

private void checkQuadraticEdits() @safe
{
    auto solver = Solver.create();
    auto lp = LinearProgram([-1, -1], [0, 0], [4, 4], [0], [4],
        csc([0, 1, 1], [0], [1]), offset: -2);
    solver.load(QuadraticProgram(lp, csc([0, 1, 2], [0, 1], [2, 2])));
    auto original = solver.solve();
    enforce(original.hasPrimal && abs(original.objective + 2.5) < 1e-6, "Initial QP");
    solver.changeColCosts(0, [-4, -6]);
    solver.changeRowBounds([0], [0], [2]);
    solver.changeCoefficient(0, 1, 2);
    solver.changeObjectiveOffset(5);
    foreach (status; [
        solver.tryChangeCoefficient(size_t.max, 0, 1),
        solver.tryChangeCoefficient(0, 2, 1),
        solver.tryChangeCoefficient(0, 0, double.nan),
        solver.tryChangeCoefficient(0, 1, -double.infinity),
        solver.tryChangeObjectiveOffset(double.infinity),
        solver.tryChangeObjectiveOffset(double.nan)])
        enforce(status.code == Code.invalidArgument, "Invalid model edit accepted");
    // Project (2, 3) onto x + 2y = 2.
    double[2] point;
    auto result = solver.solveInto(SolveBuffers(point[]));
    enforce(result.modelStatus == ModelStatus.optimal && result.hasPrimal &&
        abs(result.objective + 0.8) < 1e-6 &&
        abs(point[0] - 0.8) < 1e-6 && abs(point[1] - 0.6) < 1e-6, "Revised QP");
}

private void checkReuse() @safe
{
    import core.lifetime : move;
    auto created = Solver.tryCreate();
    auto source = created.orThrow();
    auto solver = move(source);
    enforce(!created.status.ok && !source.isOpen && solver.isOpen, "Owner transfer");
    enforce(source.trySolve().status.code == Code.invalidState, "Moved-from solver usable");
    auto p = linearProgram([1, 2], [0, 0], [1, 1], [0], [1.5],
        csc([0, 1, 2], [0, 0], [1, 1]), Sense.maximize,
        integrality: [VariableType.continuous, VariableType.integer]);
    solver.load(p);
    auto saved = solver.solve();
    enforce(saved.hasPrimal && !saved.hasDual && abs(saved.objective - 2.5) < 1e-8,
        "Mixed binary solve");
    double[3] output = 91;
    auto buffers = solveBuffers(colValue: output[0 .. 2], rowValue: output[1 .. 2]);
    enforce(!solver.trySolveInto(buffers).status.ok && output[0] == 91, "Overlapping buffers");
    enforce(!solver.tryChangeColBounds(size_t.max, 0, 1).ok, "Column index overflow");
    enforce(!solver.trySetPresolve("on\0off").ok, "Embedded NUL accepted");
    p.integrality = null;
    p.sense = Sense.minimize;
    p.cost = [-4, -5];
    p.colUpper = [5, 5];
    p.rowUpper = [5];
    auto qp = quadraticProgram(p, csc([0, 2, 3], [0, 1, 1], [2, 1, 2]));
    solver.load(qp);
    enforce(solver.numCols == 2 && solver.numRows == 1, "Loaded dimensions");
    buffers.rowValue = output[2 .. 3];
    auto result = solver.solveInto(buffers);
    enforce(result.hasPrimal && abs(result.objective + 7) < 1e-6 &&
        abs(output[0] - 1) < 1e-6 && abs(output[1] - 2) < 1e-6 &&
        abs(output[2] - 3) < 1e-6, "Quadratic storage or scaling");
    solver.close();
    enforce(!solver.trySolveInto(buffers).status.ok && solver.numCols == 0, "Closed solver");
    enforce(abs(saved.colValue[0] - 0.5) < 1e-8, "Previous snapshot changed");
}

// A previous optimum must not become an incumbent for a newly loaded MIP.
private void checkLimit() @safe
{
    import std.math : isNaN;
    auto mip = LinearProgram([1, 1], [0, 1], [4, double.infinity],
        [-double.infinity, 5, 6], [7, 15, double.infinity],
        csc([0, 2, 5], [1, 2, 0, 1, 2], [1, 3, 1, 2, 2]), Sense.maximize, 3,
        [VariableType.integer, VariableType.integer]);
    auto solver = Solver.create();
    solver.load(mip);
    auto first = solver.solve();
    enforce(first.hasPrimal && abs(first.objective - 12) < 1e-8, "Missing MIP optimum");

    solver.setPresolve("off");
    solver.setOption(IntOption.mipNodeLimit, 0);
    solver.load(mip);
    double[2] x = 42;
    auto stopped = solver.trySolveInto(SolveBuffers(colValue: x[]));
    auto info = stopped.orThrow();
    enforce(stopped.status.code == Code.warning && info.warning &&
        info.modelStatus == ModelStatus.solutionLimit && info.mipNodeCount == 0,
        "Missing MIP node limit");
    enforce(!info.hasPrimal && !info.hasDual && isNaN(info.objective) &&
        isNaN(info.mipGap) && x[0] == 42 && x[1] == 42, "Stale MIP solution");
    solver.setOption(IntOption.mipNodeLimit, Index.max);
    auto resumed = solver.solveInto(SolveBuffers(colValue: x[]));
    enforce(resumed.modelStatus == ModelStatus.optimal && resumed.hasPrimal &&
        abs(x[0] + x[1] + 3 - first.objective) < 1e-8, "Failed to solve after limit");
}

void main(string[] args)
{
    if (args.length == 2 && args[1] == "--expect-mismatch")
    {
        auto owner = Solver.tryCreate();
        enforce(owner.status.code == Code.incompatibleLibrary && !owner.value.isOpen,
            "Expected mismatched headers and library");
        writeln("Rejected incompatible HiGHS library");
        return;
    }
    checkLp();
    checkSparseFormats();
    checkCoefficientWarnings();
    checkBatchEdits();
    checkQuadraticEdits();
    checkReuse();
    checkLimit();
    static assert(is(Index == c.HighsInt));
    alias MatrixFactory = SparseMatrix function(return scope const(Index)[],
        return scope const(Index)[], return scope const(double)[]) @safe pure nothrow @nogc;
    MatrixFactory byRow = &csr, byColumn = &csc;
    enforce(byRow([0], null, null).format == MatrixFormat.csr &&
        byColumn([0], null, null).format == MatrixFormat.csc, "Sparse factory pointers");
    static assert(__traits(compiles, () @safe {
        Solver solver;
        alias SetBounds = void delegate(size_t, double, double) @safe;
        alias TrySetBounds = Status delegate(size_t, double, double) @safe @nogc;
        scope SetBounds col = &solver.changeColBounds;
        scope SetBounds row = &solver.changeRowBounds;
        scope TrySetBounds tryCol = &solver.tryChangeColBounds;
        scope TrySetBounds tryRow = &solver.tryChangeRowBounds;
        scope SolveInfo delegate(SolveBuffers) @safe solve = &solver.solveInto;
        scope Checked!SolveInfo delegate(SolveBuffers) @safe @nogc check = &solver.trySolveInto;
    }));
    static assert(!__traits(compiles, Solver(cast(void*) 1)));
    static assert(!__traits(compiles, () @safe { Solver s; auto state = s.tupleof[0]; }));
    static assert(!__traits(compiles, () @safe { Solver s; s.tupleof[1] = null; }));
    static assert(!__traits(compiles, () @safe { Solver s; s.tupleof[0].cols = 0; }));
    static assert(!__traits(compiles, () @safe { Solver a, b; b = a; }));
    static assert(!__traits(compiles, { Solver.tryCreate(); }));
    static assert(!__traits(compiles, (ref Solver s) { s.trySetPresolve("on"); }));
    static assert(!__traits(compiles, (ref Solver s) { s.trySolve(); }));
    static assert(!__traits(compiles, (ref Solver s) { s.solveInto(SolveBuffers.init); }));
    auto owned = Solver.create();
    enforce(owned.isOpen, "Missing solver");
    owned.close();
    enforce(!owned.isOpen, "Failed to close solver");
    static assert(__traits(compiles, &c.Highs_qpCall));
    auto handle = c.Highs_create();
    enforce(handle !is null, "Highs_create failed");
    scope(exit) c.Highs_destroy(handle);
    enforce(c.Highs_getSizeofHighsInt(handle) == Index.sizeof, "HighsInt mismatch");
    enforce(c.Highs_versionMajor() == c.HIGHS_VERSION_MAJOR &&
        c.Highs_versionMinor() == c.HIGHS_VERSION_MINOR &&
        c.Highs_versionPatch() == c.HIGHS_VERSION_PATCH, "HiGHS version mismatch");
    // Exercise the CRT alongside the HiGHS import library. CMake's automatic
    // DLL exports can otherwise supply a second definition of printf.
    import core.stdc.stdio : printf;
    enforce(printf("HiGHS %s / %d-bit HighsInt\n", c.Highs_version(),
        cast(int) (Index.sizeof * 8)) >= 0, "Cannot print HiGHS version");
}
