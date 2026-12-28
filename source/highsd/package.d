/// Solve linear, mixed-integer linear and continuous convex quadratic programs.
///
/// Import `highsd` to use the model types, solver, results and checked operations.
/// Use `solve` for a single model. Create a `Solver` to change bounds,
/// set options or reuse output arrays. Import `highsd.raw` separately for
/// direct access to the installed HiGHS C API.
///
/// A successful call can still report an infeasible or unbounded model.
/// Check `modelStatus` for the outcome and `hasPrimal` before reading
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

/// Signed integer type for sparse offsets, row indices and HiGHS integer options.
/// The installed headers select a 32-bit or 64-bit `HighsInt`. Use `Index`
/// for stored indices so the same model code works with either build.
alias Index = c.HighsInt;

unittest
{
    static assert(Index.min < 0 && (Index.sizeof == 4 || Index.sizeof == 8));
    static assert(is(Index == c.HighsInt));
}
