/// Solve linear, mixed-integer linear and continuous convex quadratic programs.
///
/// Import `highsd` and describe your variables and constraints with a
/// $(LINK2 model.html#LinearProgram, LinearProgram). Group constraint entries
/// by variable with $(LINK2 model.html#csc, csc) or by row with
/// $(LINK2 model.html#csr, csr). For a quadratic objective, supply a
/// lower-triangular Hessian to $(LINK2 model.html#QuadraticProgram, QuadraticProgram).
/// Both models borrow their input arrays. HiGHS copies them when you load the model.
///
/// Call $(LINK2 solver.html#solve, solve) once for an owned snapshot or
/// create a $(LINK2 solver.html#Solver, Solver) to change costs and bounds,
/// set options or reuse output arrays. Use $(LINK2 solver.html#trySolve, trySolve)
/// to check API failures explicitly. Import `highsd.raw` separately for
/// the installed HiGHS C API.
///
/// A successful call can still report an infeasible or unbounded model.
/// Check $(LINK2 result.html#ModelStatus, modelStatus) for the outcome
/// and $(LINK2 result.html#SolveInfo.hasPrimal, hasPrimal) before reading
/// the objective or variable values.
///
/// See_Also:
/// $(LINK2 model.html, Models and sparse matrices) ·
/// $(LINK2 solver.html, Solving and options) ·
/// $(LINK2 result.html, Results and buffers) ·
/// $(LINK2 status.html, Errors and warnings) ·
/// $(LINK2 raw.html, Raw C API)
module highsd;

import c = highsd.raw;
public import highsd.status;
public import highsd.solver;
public import highsd.model;
public import highsd.result;

/// Minimize x subject to 0 ≤ x ≤ 4 and x ≥ 2.
@safe unittest
{
    import highsd;

    auto lp = LinearProgram(
        cost: [1], colLower: [0], colUpper: [4],
        rowLower: [2], rowUpper: [double.infinity],
        matrix: csc([0, 1], [0], [1])
    );
    auto result = solve(lp);
    assert(result.modelStatus == ModelStatus.optimal);
    assert(result.hasPrimal && result.colValue[0] == 2);
}

/// Signed integer type for sparse offsets, row and column indices and HiGHS integer options.
/// The installed headers select a 32-bit or 64-bit `HighsInt`. Use `Index`
/// for stored indices so the same model code works with either build.
alias Index = c.HighsInt;

unittest
{
    static assert(Index.min < 0 && (Index.sizeof == 4 || Index.sizeof == 8));
    static assert(is(Index == c.HighsInt));
}
