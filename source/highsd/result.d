/// Optimization outcomes and solution availability.
module highsd.result;

import c = highsd.raw;
import highsd : Index;
import core.attribute : mustuse;

/// Mathematical outcome or stopping reason, separate from API success.
enum ModelStatus : Index
{
    notSet = c.kHighsModelStatusNotset,
    loadError = c.kHighsModelStatusLoadError,
    modelError = c.kHighsModelStatusModelError,
    presolveError = c.kHighsModelStatusPresolveError,
    solveError = c.kHighsModelStatusSolveError,
    postsolveError = c.kHighsModelStatusPostsolveError,
    empty = c.kHighsModelStatusModelEmpty,
    optimal = c.kHighsModelStatusOptimal,
    infeasible = c.kHighsModelStatusInfeasible,
    unboundedOrInfeasible = c.kHighsModelStatusUnboundedOrInfeasible,
    unbounded = c.kHighsModelStatusUnbounded,
    objectiveBound = c.kHighsModelStatusObjectiveBound,
    objectiveTarget = c.kHighsModelStatusObjectiveTarget,
    timeLimit = c.kHighsModelStatusTimeLimit,
    iterationLimit = c.kHighsModelStatusIterationLimit,
    unknown = c.kHighsModelStatusUnknown,
    solutionLimit = c.kHighsModelStatusSolutionLimit,
    interrupt = c.kHighsModelStatusInterrupt,
    memoryLimit = c.kHighsModelStatusMemoryLimit,
    highsInterrupt = c.kHighsModelStatusHighsInterrupt
}

/// Native assessment of the last iterate.
enum SolutionStatus : Index
{
    none = c.kHighsSolutionStatusNone,
    infeasible = c.kHighsSolutionStatusInfeasible,
    feasible = c.kHighsSolutionStatusFeasible
}

/// Scalar information from a single run. Missing counts use -1.
@mustuse struct SolveInfo
{
    ModelStatus modelStatus;
    SolutionStatus primalStatus;
    SolutionStatus dualStatus;
    bool warning;
    bool basisValid;
    /// NaN without a feasible primal. Check modelStatus before claiming optimality.
    double objective;
    Index simplexIterations = -1;
    Index ipmIterations = -1;
    Index qpIterations = -1;
    /// Missing MIP counts use -1. Missing bounds and gaps use NaN.
    long mipNodeCount = -1;
    double mipDualBound;
    /// Relative gap as a fraction, only with an incumbent.
    double mipGap;

    /// Whether a feasible point was returned, even if the model is unbounded.
    @property bool hasPrimal() const @safe pure nothrow @nogc
    {
        return primalStatus == SolutionStatus.feasible;
    }

    /// Whether feasible duals can be extracted with the primal point.
    @property bool hasDual() const @safe pure nothrow @nogc
    {
        return hasPrimal && dualStatus == SolutionStatus.feasible;
    }
}

/// Independent D-owned snapshot. Copies of this result share its arrays.
/// Unavailable components are null. Scalar fields are accessible directly.
@mustuse struct SolveResult
{
    SolveInfo info;
    alias info this;
    double[] colValue;
    double[] rowValue;
    double[] colDual;
    double[] rowDual;
}

/// Optional output destinations for Solver.solveInto. A zero-length slice
/// skips that component. Supply exact, nonoverlapping sizes for all others.
struct SolveBuffers
{
    double[] colValue;
    double[] rowValue;
    double[] colDual;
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
