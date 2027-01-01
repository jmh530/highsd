/// Interpret an optimization result and choose which vectors to retrieve.
///
/// $(LINK2 #SolveResult, SolveResult) owns the available vectors and exposes
/// the scalar fields of $(LINK2 #SolveInfo, SolveInfo) directly.
/// $(LINK2 solver.html#Solver.solveInto, Solver.solveInto) returns just
/// `SolveInfo` and writes selected vectors to $(LINK2 #SolveBuffers, SolveBuffers).
///
/// After a successful call, use `modelStatus` to learn why the solve ended.
/// Check `hasPrimal` and `hasDual` separately to learn which values are usable.
/// For instance, a time limit can leave a feasible point without proving optimality.
///
/// See_Also: $(LINK2 package.html, Getting started) · $(LINK2 solver.html, Solving and options)
module highsd.result;

import c = highsd.raw;
import highsd : Index;
import highsd.model : isVector, vectorData;
import core.attribute : mustuse;

/// Mathematical outcome or stopping reason, separate from API success.
enum ModelStatus : Index
{
    /// The solver has no outcome to report.
    notSet = c.kHighsModelStatusNotset,
    /// HiGHS could not load the model.
    loadError = c.kHighsModelStatusLoadError,
    /// HiGHS detected a problem with the model.
    modelError = c.kHighsModelStatusModelError,
    /// HiGHS failed while simplifying the model.
    presolveError = c.kHighsModelStatusPresolveError,
    /// The optimization algorithm failed.
    solveError = c.kHighsModelStatusSolveError,
    /// HiGHS could not recover the solution for the original model.
    postsolveError = c.kHighsModelStatusPostsolveError,
    /// The model has no variables. HiGHS did not assess row feasibility.
    empty = c.kHighsModelStatusModelEmpty,
    /// HiGHS proved optimality within its configured tolerances.
    optimal = c.kHighsModelStatusOptimal,
    /// No point satisfies all the constraints.
    infeasible = c.kHighsModelStatusInfeasible,
    /// HiGHS could not distinguish infeasibility from unboundedness.
    unboundedOrInfeasible = c.kHighsModelStatusUnboundedOrInfeasible,
    /// The objective can improve without limit. A feasible point may still be available.
    unbounded = c.kHighsModelStatusUnbounded,
    /// The solver reached its objective bound.
    objectiveBound = c.kHighsModelStatusObjectiveBound,
    /// The solver reached its target objective value.
    objectiveTarget = c.kHighsModelStatusObjectiveTarget,
    /// The time limit expired.
    timeLimit = c.kHighsModelStatusTimeLimit,
    /// The iteration limit was reached.
    iterationLimit = c.kHighsModelStatusIterationLimit,
    /// HiGHS could not classify the outcome.
    unknown = c.kHighsModelStatusUnknown,
    /// A search limit was reached, such as a MIP node or improving solution limit.
    solutionLimit = c.kHighsModelStatusSolutionLimit,
    /// An external request interrupted the solve.
    interrupt = c.kHighsModelStatusInterrupt,
    /// The solver reached a memory limit.
    memoryLimit = c.kHighsModelStatusMemoryLimit,
    /// HiGHS interrupted the solve internally.
    highsInterrupt = c.kHighsModelStatusHighsInterrupt
}

/// Feasibility of a primal or dual candidate. An infeasible candidate alone
/// does not establish that the model is infeasible.
enum SolutionStatus : Index
{
    /// No candidate is available.
    none = c.kHighsSolutionStatusNone,
    /// The candidate violates a feasibility condition.
    infeasible = c.kHighsSolutionStatusInfeasible,
    /// The candidate satisfies the applicable feasibility tolerances.
    feasible = c.kHighsSolutionStatusFeasible
}

/// Scalar results from one solve. Counts are `-1` when unavailable.
///
/// Use `modelStatus == ModelStatus.optimal` before describing an objective
/// as optimal. For a limited solve, `hasPrimal` tells you whether HiGHS found
/// a feasible solution before it stopped.
@mustuse struct SolveInfo
{
    /// Mathematical outcome or reason for stopping.
    ModelStatus modelStatus;
    /// Feasibility of the candidate variable values.
    SolutionStatus primalStatus;
    /// Feasibility of the dual candidate. Always `SolutionStatus.none` for a MIP.
    SolutionStatus dualStatus;
    /// True if loading the model, solving or extracting the result produced a warning.
    bool warning;
    /// True when HiGHS reports a valid basis. Always false for a MIP.
    bool basisValid;
    /// Objective at the feasible point, including the offset. NaN without a feasible point.
    double objective;
    /// Number of simplex iterations reported by HiGHS.
    Index simplexIterations = -1;
    /// Number of interior-point iterations.
    Index ipmIterations = -1;
    /// Number of quadratic solver iterations for a quadratic model.
    Index qpIterations = -1;
    /// Number of branch-and-bound nodes processed for a MIP.
    long mipNodeCount = -1;
    /// Bound on the MIP optimum. A lower bound for minimization, an upper
    /// bound for maximization and NaN when unavailable.
    double mipDualBound;
    /// Relative MIP gap as a fraction. Can be infinite when the incumbent
    /// objective is zero. NaN without an incumbent or a reported gap.
    double mipGap;

    /// True when the objective and primal values are available. With caller
    /// buffers, only the requested vectors are written.
    @property bool hasPrimal() const @safe pure nothrow @nogc
    {
        return primalStatus == SolutionStatus.feasible;
    }

    /// True when both primal and dual candidates are feasible. Check this
    /// before reading reduced costs or row duals.
    @property bool hasDual() const @safe pure nothrow @nogc
    {
        return hasPrimal && dualStatus == SolutionStatus.feasible;
    }
}

/// A snapshot that stays valid after another solve or after the solver closes.
///
/// Each solve allocates fresh arrays for available vectors. Missing vectors
/// are null. Copying this struct shares its arrays. Scalar fields are also
/// accessible directly, for example `result.objective`.
@mustuse struct SolveResult
{
    /// Status, objective, iteration counts and other scalar results.
    SolveInfo info;
    alias info this;
    /// Variable values in column order. Available when `hasPrimal` is true.
    double[] colValue;
    /// Row activities (the matrix times the variable vector) when `hasPrimal` is true.
    double[] rowValue;
    /// Reduced cost of each variable. Available when `hasDual` is true.
    double[] colDual;
    /// Dual value of each constraint, in row order, when `hasDual` is true.
    double[] rowDual;
}

/// Choose which solution vectors `Solver.solveInto` writes into your arrays.
///
/// An empty slice skips that vector. Pass `SolveBuffers.init` for scalar
/// results only. Nonempty slices must be aligned, disjoint and exactly the
/// specified length. The solver borrows them only during the call. Unavailable
/// vectors leave the corresponding slices untouched. This can leave results
/// from an earlier solve in the array. Check `hasPrimal` or `hasDual` on
/// the current result before reading it. Validation failures preserve all
/// buffers. Discard the contents if native solution extraction fails.
struct SolveBuffers
{
    /// Space for `solver.numCols` variable values.
    double[] colValue;
    /// Space for `solver.numRows` row activities.
    double[] rowValue;
    /// Space for `solver.numCols` reduced costs.
    double[] colDual;
    /// Space for `solver.numRows` row duals.
    double[] rowDual;

    package bool valid(size_t cols, size_t rows) const scope @safe nothrow @nogc
    {
        import highsd.model : aligned;
        if ((colValue.length && colValue.length != cols) || (colDual.length && colDual.length != cols) ||
            (rowValue.length && rowValue.length != rows) || (rowDual.length && rowDual.length != rows))
            return false;
        foreach (i, ref a; this.tupleof)
        {
            if (!aligned(a)) return false;
            foreach (ref b; this.tupleof[0 .. i])
                if (overlap(a, b)) return false;
        }
        return true;
    }

    private static bool overlap(scope const(double)[] a, scope const(double)[] b)
        @trusted nothrow @nogc
    {
        if (!a.length || !b.length) return false;
        const x = cast(size_t) a.ptr, y = cast(size_t) b.ptr;
        return x <= y ? y - x < a.length * double.sizeof : x - y < b.length * double.sizeof;
    }
}

/// Request only the objective and other scalar results.
@safe unittest
{
    import highsd;

    auto solver = Solver.create();
    solver.load(LinearProgram([2], [3], [5], null, null, csc([0, 0], null, null)));
    auto info = solver.solveInto(SolveBuffers.init);
    assert(info.modelStatus == ModelStatus.optimal && info.hasPrimal);
    assert(info.objective == 6);
}

// Deduce all four types from the arguments. Default template types can bind
// too early when a later named argument precedes an omitted one. During
// deduction an omitted value is null. Once the type is known its default
// must also work for Mir vectors, which cannot accept null.
/// Select output vectors using writable D slices or contiguous Mir vectors
/// of doubles. Omit a vector to skip it. `SolveBuffers` describes the required
/// lengths and alignment. Give the solver exclusive use during `solveInto`.
/// Keep the backing arrays alive through every use of the returned buffers.
/// Never return buffers backed by a local stack array.
/// Named buffers can appear in any order.
SolveBuffers solveBuffers(X, R, Y, D)(
    return scope X colValue = mixin(is(X) ? "X.init" : "null"),
    return scope R rowValue = mixin(is(R) ? "R.init" : "null"),
    return scope Y colDual = mixin(is(Y) ? "Y.init" : "null"),
    return scope D rowDual = mixin(is(D) ? "D.init" : "null"))
    @safe pure nothrow @nogc
    if (isVector!(X, double) && isVector!(R, double) &&
        isVector!(Y, double) && isVector!(D, double))
{
    return SolveBuffers(vectorData!double(colValue), vectorData!double(rowValue),
        vectorData!double(colDual), vectorData!double(rowDual));
}

/// Request variable values and row duals in two separate arrays.
@safe pure nothrow @nogc unittest
{
    import highsd;
    double[2] x;
    double[1] dual;
    auto buffers = solveBuffers(rowDual: dual[], colValue: x[]);
    assert(buffers.colValue is x[] && buffers.rowDual is dual[]);
    assert(buffers.rowValue is null && buffers.colDual is null);
    assert(solveBuffers() == SolveBuffers.init);
}
