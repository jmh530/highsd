/// Check known optima, solution storage and solver lifetimes in release builds.
module app;

import highsd;
import core.lifetime : move;
import std.conv : text;
import std.exception : enforce;
import std.math : abs, isNaN, round;
import std.stdio : writeln;

private void checkClose(string label, size_t i, double actual, double expected,
    double tolerance = 1e-7) @safe
{
    if (!(abs(actual - expected) <= tolerance))
        throw new Exception(text(label, "[", i, "] expected ", expected, ", got ", actual));
}

// Fix the optimum first. Row i measures x[i] - x[i-1]/4, with x[-1] = 0.
// Put every row at the bound favored by its signed price. The resulting
// triangular system has one solution. Rescaling a row changes its dual
// inversely and leaves the optimum unchanged.
private void checkLinear(size_t n, bool scaled, Sense sense, MatrixFormat format) @safe
{
    auto starts = new Index[n + 1], indices = new Index[2 * n - 1];
    auto entries = new double[indices.length];
    auto x = new double[n], price = new double[n], scale = new double[n];
    auto activity = new double[n], cost = new double[n];
    auto lo = new double[n], hi = new double[n];
    auto lower = new double[n], upper = new double[n];
    lower[] = -10;
    upper[] = 10;
    const sign = sense == Sense.minimize ? 1.0 : -1.0;
    foreach (i; 0 .. n)
    {
        x[i] = cast(double) (i * 7 % 19) - 9;
        scale[i] = scaled ? (i % 2 ? 1e4 : 1e-4) : 1;
        activity[i] = x[i] - (i ? x[i - 1] / 4 : 0);
        lo[i] = hi[i] = activity[i] * scale[i];
        if (i % 3 == 0) hi[i] = double.infinity;
        if (i % 3 == 1) lo[i] = -double.infinity;
        price[i] = sign * (i % 3 == 1 ? -2 : 1);
    }

    double objective = 7;
    foreach (j; 0 .. n)
    {
        // c = A' y. Compute the objective independently in row space.
        cost[j] = price[j] - (j + 1 < n ? price[j + 1] / 4 : 0);
        objective += price[j] * activity[j];
        indices[2 * j] = cast(Index) j;
        entries[2 * j] = scale[j];
        if (j + 1 < n)
        {
            // The subdiagonal entry belongs to column j and row j + 1.
            starts[j + 1] = cast(Index) (2 * j + (format == MatrixFormat.csr ? 1 : 2));
            indices[2 * j + 1] = cast(Index) (format == MatrixFormat.csr ? j : j + 1);
            entries[2 * j + 1] = -scale[j + 1] / 4;
        }
    }
    starts[n] = cast(Index) entries.length;
    auto matrix = SparseMatrix(starts, indices, entries, format);
    auto lp = LinearProgram(cost, lower, upper, lo, hi, matrix, sense, 7);
    auto r = solve(lp);
    enforce(r.modelStatus == ModelStatus.optimal && r.hasDual, "Missing LP optimum or dual");
    enforce(r.colValue.length == n && r.rowValue.length == n &&
        r.colDual.length == n && r.rowDual.length == n, "Incomplete LP vectors");
    checkClose("LP objective", n, r.objective, objective, 1e-7 * n);
    foreach (i; 0 .. n)
    {
        checkClose("LP point", i, r.colValue[i], x[i]);
        checkClose("LP activity", i, r.rowValue[i] / scale[i], activity[i]);
        checkClose("LP dual", i, r.rowDual[i] * scale[i], price[i]);
        checkClose("LP reduced cost", i, r.colDual[i], 0);
    }
}

// Minimize (x-t)'Q(x-t)/2 + 2 sum(x-t) + 3 subject to sum(x) = sum(t).
// The linear term vanishes on the feasible set but shifts the unconstrained
// optimum. Q is positive definite with diagonal 4 and adjacent entries -1.
private void checkQuadratic(size_t n, MatrixFormat format) @safe
{
    auto target = new double[n], cost = new double[n];
    auto lower = new double[n], upper = new double[n];
    lower[] = -5;
    upper[] = 5;
    auto a = new Index[n + 1], row = new Index[n];
    auto ones = new double[n];
    ones[] = 1;
    auto q = new Index[n + 1], index = new Index[2 * n - 1];
    auto value = new double[index.length];
    double sum = 0, offset = 3;
    foreach (j; 0 .. n)
    {
        target[j] = cast(double) (j % 7) - 3;
        sum += target[j];
        a[j] = cast(Index) j;
        q[j] = cast(Index) (2 * j);
        index[2 * j] = cast(Index) j;
        value[2 * j] = 4;
        cost[j] = 2 - 4 * target[j];
        offset += 2 * target[j] * target[j] - 2 * target[j];
        if (j)
        {
            index[2 * j - 1] = cast(Index) j;
            value[2 * j - 1] = -1;
            cost[j - 1] += target[j];
            cost[j] += target[j - 1];
            offset -= target[j] * target[j - 1];
        }
    }
    a[n] = cast(Index) n;
    q[n] = cast(Index) value.length;
    auto matrix = format == MatrixFormat.csr
        ? csr([0, cast(Index) n], a[0 .. n], ones)
        : csc(a, row, ones);
    auto lp = LinearProgram(cost, lower, upper, [sum], [sum], matrix, offset: offset);
    auto solver = Solver.create();
    solver.load(QuadraticProgram(lp, csc(q, index, value)));
    auto point = new double[n];
    double[1] total, dual;
    auto result = solver.solveInto(SolveBuffers(point, total[], rowDual: dual[]));
    enforce(result.modelStatus == ModelStatus.optimal && result.hasDual, "Missing QP optimum or dual");
    checkClose("QP objective", n, result.objective, 3, 1e-6);
    checkClose("QP equality", n, total[0], sum, 1e-6);
    checkClose("QP equality dual", n, dual[0], 2, 1e-6);
    foreach (i, v; point) checkClose("QP point", i, v, target[i], 1e-6);
}

// Enumerate all subsets so a tie between optimal orders is harmless.
private void checkBinary(MatrixFormat format) @safe
{
    double[8] weight = [2, 3, 4, 5, 7, 8, 9, 11];
    double[8] profit = [5, 4, 8, 7, 11, 13, 16, 18];
    double[8] lower = 0, upper = 1;
    VariableType[8] types = VariableType.integer;
    Index[9] starts = [0, 1, 2, 3, 4, 5, 6, 7, 8];
    Index[8] row;
    Index[2] offsets = [0, 8];
    auto matrix = format == MatrixFormat.csr
        ? csr(offsets[], starts[0 .. 8], weight[])
        : csc(starts[], row[], weight[]);
    auto solver = Solver.create();
    solver.load(LinearProgram(profit[], lower[], upper[], [0], [0],
        matrix, Sense.maximize, integrality: types[]));
    foreach (capacity; 1 .. 25)
    {
        double best = 0;
        foreach (mask; 0 .. 1 << weight.length)
        {
            double used = 0, gain = 0;
            foreach (j, w; weight)
                if (mask & (1 << j))
                {
                    used += w;
                    gain += profit[j];
                }
            if (used <= capacity && gain > best) best = gain;
        }
        solver.changeRowBounds(0, 0, capacity);
        auto r = solver.solve();
        enforce(r.modelStatus == ModelStatus.optimal && r.hasPrimal && !r.hasDual &&
            r.colValue.length == weight.length && r.rowValue.length == 1, "Invalid MIP result");
        double used = 0, gain = 0;
        foreach (j, x; r.colValue)
        {
            enforce(round(x) == 0 || round(x) == 1, "Nonbinary selection");
            checkClose("MIP selection", j, x, round(x));
            used += weight[j] * x;
            gain += profit[j] * x;
        }
        enforce(used <= capacity + 1e-7, "Capacity exceeded");
        checkClose("MIP activity", capacity, r.rowValue[0], used);
        checkClose("MIP profit", capacity, gain, best);
        checkClose("MIP objective", capacity, r.objective, best);
        checkClose("MIP bound", capacity, r.mipDualBound, best);
        checkClose("MIP gap", capacity, r.mipGap, 0);
    }
}

private void checkLifetimes() @safe
{
    auto lp = LinearProgram([1], [0], [4], [1], [1], csc([0, 1], [0], [1]));
    foreach (trial; 0 .. 500)
    {
        auto owner = Solver.create();
        owner.load(lp);
        auto original = owner.solve();
        auto solver = move(owner);
        enforce(!owner.isOpen && solver.isOpen, "Ownership transfer failed");
        double[1] point;
        foreach (demand; [2, 3, 7, 4])
        {
            solver.changeRowBounds(0, demand, demand);
            auto info = solver.trySolveInto(SolveBuffers(colValue: point[])).orThrow();
            if (demand > 4)
            {
                enforce(info.modelStatus == ModelStatus.infeasible && !info.hasPrimal &&
                    isNaN(info.objective), "Stale solution after infeasibility");
                checkClose("Preserved buffer", trial, point[0], 3);
            }
            else
            {
                enforce(info.modelStatus == ModelStatus.optimal && info.hasPrimal, "Failed re-solve");
                checkClose("Updated point", trial, point[0], demand);
            }
        }
        solver.close();
        enforce(original.hasPrimal && original.colValue.length == 1, "Lost snapshot");
        checkClose("Original point", trial, original.colValue[0], 1);
    }
}

void main() @safe
{
    foreach (format; [MatrixFormat.csc, MatrixFormat.csr])
    {
        foreach (n; [1, 2, 7, 31, 256, 4_096])
            foreach (scaled; [false, true])
                foreach (sense; [Sense.minimize, Sense.maximize])
                    checkLinear(n, scaled, sense, format);
        foreach (n; [2, 7, 29, 113]) checkQuadratic(n, format);
        checkBinary(format);
    }
    checkLifetimes();
    writeln("Passed sparse LP, convex QP, binary knapsack and solver lifetime checks");
}
