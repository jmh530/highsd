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
