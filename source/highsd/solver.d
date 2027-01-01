/// Solve a single model or reuse a HiGHS solver across related problems.
///
/// Use $(LINK2 #solve, solve) for a snapshot. To set options or revise a
/// model, call $(LINK2 #Solver.create, Solver.create) and then
/// $(LINK2 #Solver.load, load). Each call to $(LINK2 #Solver.solve, Solver.solve)
/// returns a fresh snapshot. Use $(LINK2 #Solver.solveInto, solveInto)
/// to write selected vectors into your own arrays.
///
/// Between solves, use $(LINK2 #Solver.changeColCosts, changeColCosts),
/// $(LINK2 #Solver.changeColBounds, changeColBounds) or
/// $(LINK2 #Solver.changeRowBounds, changeRowBounds) to update a range or
/// a selection of variables or constraints. Indices start at zero.
/// To edit one entry in the constraint matrix, use
/// $(LINK2 #Solver.changeCoefficient, changeCoefficient).
///
/// The `try` forms report errors through $(LINK2 status.html#Status, Status)
/// or $(LINK2 status.html#Checked, Checked!T). The other forms raise
/// `HighsException` for the same failures.
/// Both forms report infeasibility or a limit through `modelStatus`.
///
/// See_Also:
/// $(LINK2 package.html, Getting started) · $(LINK2 model.html, Models) ·
/// $(LINK2 result.html, Results and buffers) · $(LINK2 status.html, Errors and warnings)
module highsd.solver;

import c = highsd.raw;
import highsd : Index;
import highsd.status;
import highsd.model;
import highsd.result;

// ImportC doesn't attach D attributes. These private handles have no D
// callbacks. Preserve the imported signature and C linkage. Only destruction
// (C++ delete with a nonthrowing destructor) also gets nothrow.
private template native(alias fn)
{
    import std.traits : FunctionAttribute, SetFunctionAttributes, functionAttributes, functionLinkage;
    enum attrs = functionAttributes!fn | FunctionAttribute.nogc |
        (__traits(isSame, fn, c.Highs_destroy) ? FunctionAttribute.nothrow_ : 0);
    alias F = SetFunctionAttributes!(typeof(&fn), functionLinkage!fn, attrs);
    enum native = cast(F) &fn;
}

private enum closed = Status(Code.invalidState, "Solver is closed or moved from");

/// Control solver messages. Both switches must be on for console output.
enum BoolOption
{
    /// Enable HiGHS output. A new solver disables it.
    output,
    /// Send enabled output to the console. Defaults to true.
    logToConsole
}

/// Time and accuracy settings. Tolerances must be finite.
enum DoubleOption
{
    /// Cumulative solve time in seconds on this solver. Use a nonnegative
    /// value or `double.infinity` (the default). Repeated solves share this budget.
    timeLimit,
    /// Primal feasibility tolerance. Minimum 1e-10, default 1e-7.
    primalTolerance,
    /// Dual feasibility tolerance. Minimum 1e-10, default 1e-7.
    dualTolerance,
    /// Nonnegative relative gap for a MIP. The default 1e-4 means 0.01%.
    mipRelativeGap
}

/// Search limits. Each defaults to `Index.max`.
enum IntOption
{
    /// Maximum simplex iterations for an LP. Zero is allowed.
    simplexIterationLimit,
    /// Maximum branch-and-bound nodes. Zero is allowed.
    mipNodeLimit,
    /// Stop after this many improving MIP solutions. The minimum is one.
    mipImprovingSolutionLimit
}

/// Owns one HiGHS instance and, after loading, its copy of a model.
///
/// Create a solver with `Solver.create()` or `Solver.tryCreate()`.
/// A default-initialized solver is closed. A local solver releases its
/// handle on scope exit, including when an exception leaves the scope.
///
/// A solver cannot be copied. Transfer ownership with `core.lifetime.move`.
/// Keep each solver on one thread and never move or close it during a call.
/// Options survive a model replacement. Changes to a loaded model take
/// effect on the next solve. Bound changes replace both endpoints.
/// Load a new model to change its dimensions, variable types or Hessian.
///
/// Batch edits accept a zero-based starting position or strictly increasing
/// indices. Supply aligned arrays of equal length and keep them unchanged
/// during the call. HiGHS copies the data. An empty batch does nothing.
/// Validation checks the entire batch before changing the model. After a
/// native edit error, reload the model before relying on its contents.
///
/// Checked operations on a closed solver return `Code.invalidState`.
/// Solving and changing coefficients or bounds also require a loaded model.
/// HiGHS may allocate native memory even in methods marked `@nogc`.
/// The checked API handles failures reported by HiGHS. It cannot turn
/// native allocation failures or escaping C++ exceptions into a status.
struct Solver
{
    private struct State
    {
        void* handle;
        bool loaded, loadWarning, mixedInteger, quadratic;
        size_t cols, rows;
    }

    // Private fields alone are writable via .tupleof in @safe code. Overlapping
    // two pointer-bearing types prevents safe access to either field. Only
    // state is ever active. Keep the dimensions and owner inseparable.
    private union
    {
        State state;
        int* inaccessible;
    }

    // Suppress aggregate initialization from an arbitrary pointer.
    @disable this(void*);
    @disable this(this);

    /// Create a solver with output disabled and no model loaded.
    ///
    /// Returns: A checked solver. A version or integer width mismatch reports
    /// `Code.incompatibleLibrary`. On failure the returned solver is closed.
    static Checked!Solver tryCreate() @trusted @nogc
    {
        Checked!Solver result;
        auto h = native!(c.Highs_create)();
        if (h is null)
        {
            result.status = Status(Code.nativeError, "Highs_create");
            return result;
        }
        // Only scalar queries precede the ABI check. The handle stays local
        // until all initialization has succeeded.
        if (native!(c.Highs_getSizeofHighsInt)(h) != Index.sizeof ||
            native!(c.Highs_versionMajor)() != c.HIGHS_VERSION_MAJOR ||
            native!(c.Highs_versionMinor)() != c.HIGHS_VERSION_MINOR ||
            native!(c.Highs_versionPatch)() != c.HIGHS_VERSION_PATCH)
            result.status = Status(Code.incompatibleLibrary, "HiGHS version or HighsInt mismatch");
        else
            result.status = nativeStatus(native!(c.Highs_setBoolOptionValue)(h, "output_flag", 0),
                "output_flag");

        if (result.status.ok) result.value.state.handle = h;
        else native!(c.Highs_destroy)(h);
        return result;
    }

    /// Create a quiet solver. Load a model before solving.
    ///
    /// Throws: `HighsException` if creation, the ABI check or initial configuration fails.
    static Solver create() @safe
    {
        return tryCreate().orThrow();
    }

    /// True while this solver owns a native handle, even before loading a model.
    @property bool isOpen() const @trusted nothrow @nogc
    {
        return state.handle !is null;
    }

    /// Number of variables in the loaded model, or zero if no model is loaded.
    @property size_t numCols() const @trusted nothrow @nogc
    {
        return state.loaded ? state.cols : 0;
    }

    /// Number of constraints in the loaded model, or zero if no model is loaded.
    @property size_t numRows() const @trusted nothrow @nogc
    {
        return state.loaded ? state.rows : 0;
    }

    /// Release the native handle and discard the loaded model. Safe to repeat,
    /// including after moving the handle elsewhere. Owned results remain valid.
    void close() @trusted nothrow @nogc
    {
        if (state.handle !is null) native!(c.Highs_destroy)(state.handle);
        state = State.init;
    }

    /// Validate and load a linear or mixed-integer model.
    ///
    /// HiGHS copies the arrays during this call. Validation failure preserves
    /// the previous model. A native load error requires a successful load
    /// before solving again. A load warning is also reported on later solves.
    Status tryLoad(scope const LinearProgram model) @safe @nogc
    {
        if (!isOpen) return closed;
        auto status = validate(model);
        if (!status.ok) return status;

        return loadValidated(model, SparseMatrix.init);
    }

    /// Validate and load a continuous convex quadratic model.
    ///
    /// The same copying and failure rules apply as for a linear model.
    /// The caller must supply a positive semidefinite Hessian.
    Status tryLoad(scope const QuadraticProgram model) @safe @nogc
    {
        if (!isOpen) return closed;
        auto status = validate(model);
        if (!status.ok) return status;
        return loadValidated(model.linear, model.hessian);
    }

    private Status loadValidated(scope const LinearProgram model, scope const SparseMatrix q) @trusted @nogc
    {
        state.loaded = false;
        state.mixedInteger = model.hasIntegers;
        state.quadratic = q.starts.length != 0;
        auto status = pass(model, q);
        if (status.ok)
        {
            state.cols = model.cost.length;
            state.rows = model.rowLower.length;
            state.loaded = true;
            state.loadWarning = status.code == Code.warning;
        }
        return status;
    }

    /// Replace the model with a native copy of a linear or mixed-integer program.
    ///
    /// Throws: `HighsException` if `tryLoad` fails. Validation errors preserve
    /// the previous model. After a native load error, reload before solving.
    void load(scope const LinearProgram model) @safe
    {
        tryLoad(model).orThrow();
    }

    /// Replace the model with a native copy of a continuous convex quadratic program.
    ///
    /// Throws: `HighsException` if `tryLoad` fails. Validation errors preserve
    /// the previous model. After a native load error, reload before solving.
    void load(scope const QuadraticProgram model) @safe
    {
        tryLoad(model).orThrow();
    }

    // validate proved every slice length, alignment, index and narrowing.
    // Highs::passModel copies n starts for CSC or m for CSR when nz > 0,
    // then appends its own terminal offset. The Hessian always uses CSC.
    private Status pass(scope const LinearProgram p, scope const SparseMatrix q) @trusted @nogc
    {
        const n = cast(Index) p.cost.length;
        const m = cast(Index) p.rowLower.length;
        const nz = cast(Index) p.matrix.values.length;
        if (state.quadratic)
        {
            return nativeStatus(native!(c.Highs_passModel)(state.handle, n, m, nz,
                cast(Index) q.values.length, p.matrix.format,
                c.kHighsHessianFormatTriangular, p.sense, p.offset, p.cost.ptr,
                p.colLower.ptr, p.colUpper.ptr, p.rowLower.ptr, p.rowUpper.ptr,
                p.matrix.starts.ptr, p.matrix.indices.ptr, p.matrix.values.ptr,
                q.starts.ptr, q.indices.ptr, q.values.ptr, null), "Highs_passModel");
        }
        if (state.mixedInteger)
        {
            // VariableType has exactly the imported HighsInt representation.
            return nativeStatus(native!(c.Highs_passMip)(state.handle, n, m, nz,
                p.matrix.format, p.sense, p.offset, p.cost.ptr,
                p.colLower.ptr, p.colUpper.ptr, p.rowLower.ptr, p.rowUpper.ptr,
                p.matrix.starts.ptr, p.matrix.indices.ptr, p.matrix.values.ptr,
                cast(const(Index)*) p.integrality.ptr), "Highs_passMip");
        }
        return nativeStatus(native!(c.Highs_passLp)(state.handle, n, m, nz,
            p.matrix.format, p.sense, p.offset, p.cost.ptr,
            p.colLower.ptr, p.colUpper.ptr, p.rowLower.ptr, p.rowUpper.ptr,
            p.matrix.starts.ptr, p.matrix.indices.ptr, p.matrix.values.ptr), "Highs_passLp");
    }

    /// Enable or disable a logging option. Set `BoolOption.output` to true
    /// to see progress on the console with the default logging settings.
    Status trySetOption(BoolOption option, bool value) @trusted @nogc
    {
        if (!isOpen) return closed;
        string name;
        switch (option)
        {
            case BoolOption.output: name = "output_flag"; break;
            case BoolOption.logToConsole: name = "log_to_console"; break;
            default: return invalid("Unknown boolean option");
        }
        return nativeStatus(native!(c.Highs_setBoolOptionValue)(state.handle, name.ptr, value), name);
    }

    /// Set a logging option.
    ///
    /// Throws: `HighsException` if `trySetOption` fails.
    void setOption(BoolOption option, bool value) @safe { trySetOption(option, value).orThrow(); }

    /// Set a time limit in seconds, a feasibility tolerance or a relative MIP gap.
    /// See `DoubleOption` for units and ranges. NaN is always invalid.
    Status trySetOption(DoubleOption option, double value) @trusted @nogc
    {
        if (!isOpen) return closed;
        string name;
        double minimum = 0;
        switch (option)
        {
            case DoubleOption.timeLimit: name = "time_limit"; break;
            case DoubleOption.mipRelativeGap: name = "mip_rel_gap"; break;
            case DoubleOption.primalTolerance:
                name = "primal_feasibility_tolerance"; minimum = 1e-10; break;
            case DoubleOption.dualTolerance:
                name = "dual_feasibility_tolerance"; minimum = 1e-10; break;
            default: return invalid("Unknown floating-point option");
        }
        if (!(value >= minimum) || (value == double.infinity && option != DoubleOption.timeLimit))
            return invalid(name);
        return nativeStatus(native!(c.Highs_setDoubleOptionValue)(state.handle, name.ptr, value), name);
    }

    /// Set a time or accuracy option. See `DoubleOption` for units and ranges.
    ///
    /// Throws: `HighsException` if `trySetOption` fails.
    void setOption(DoubleOption option, double value) @safe { trySetOption(option, value).orThrow(); }

    /// Limit simplex iterations, MIP nodes or improving MIP solutions.
    /// Values must fit in `Index`. See `IntOption` for the minimum for each limit.
    Status trySetOption(IntOption option, long value) @trusted @nogc
    {
        if (!isOpen) return closed;
        string name;
        switch (option)
        {
            case IntOption.simplexIterationLimit: name = "simplex_iteration_limit"; break;
            case IntOption.mipNodeLimit: name = "mip_max_nodes"; break;
            case IntOption.mipImprovingSolutionLimit:
                if (value < 1) return invalid("mip_max_improving_sols");
                name = "mip_max_improving_sols";
                break;
            default: return invalid("Unknown integer option");
        }
        if (value < 0 || value > Index.max) return invalid(name);
        return nativeStatus(native!(c.Highs_setIntOptionValue)(state.handle, name.ptr, cast(Index) value), name);
    }

    /// Set an integer limit. See `IntOption` for the allowed values.
    ///
    /// Throws: `HighsException` if `trySetOption` fails.
    void setOption(IntOption option, long value) @safe { trySetOption(option, value).orThrow(); }

    /// Control simplification before solving. Use `"choose"` to let HiGHS decide,
    /// `"on"` to enable presolve or `"off"` to disable it. The strings are
    /// case-sensitive. All other inputs, including embedded NULs, are rejected.
    Status trySetPresolve(scope const(char)[] value) @trusted @nogc
    {
        if (!isOpen) return closed;
        string mode;
        if (value == "on") mode = "on";
        else if (value == "off") mode = "off";
        else if (value == "choose") mode = "choose";
        else return invalid("Expected presolve on, off or choose");
        return nativeStatus(native!(c.Highs_setStringOptionValue)(state.handle, "presolve", mode.ptr),
            "presolve");
    }

    /// Set presolve to `"choose"`, `"on"` or `"off"`.
    ///
    /// Throws: `HighsException` if `trySetPresolve` fails.
    void setPresolve(scope const(char)[] value) @safe { trySetPresolve(value).orThrow(); }

    /// Disable presolve so that the simplex iteration limit applies to the
    /// original problem. A warning can still carry a useful stopping reason.
    @safe unittest
    {
        import highsd;

        auto solver = Solver.create();
        solver.setPresolve("off");
        solver.setOption(IntOption.simplexIterationLimit, 0);
        solver.load(LinearProgram([1], [0], [4], [2], [3], csc([0, 1], [0], [1])));
        auto attempt = solver.trySolve();
        assert(attempt.status.ok && attempt.value.warning);
        assert(attempt.value.modelStatus == ModelStatus.iterationLimit);
        assert(!attempt.value.hasPrimal);
        solver.setOption(IntOption.simplexIterationLimit, Index.max);
        auto result = solver.solve();
        assert(result.modelStatus == ModelStatus.optimal && result.hasPrimal);
        assert(result.colValue[0] == 2);
    }

    /// Replace both bounds of variable `col` without reloading the matrix.
    /// Columns start at zero. Use equal bounds to fix the variable, or
    /// `-double.infinity` and `double.infinity` to remove both bounds.
    Status tryChangeColBounds(size_t col, double lower, double upper) @trusted @nogc
    {
        auto status = ready();
        if (!status.ok) return status;
        if (col >= state.cols || !validBounds(lower, upper)) return invalid("Invalid column or bounds");
        return nativeStatus(native!(c.Highs_changeColBounds)(state.handle, cast(Index) col, lower, upper),
            "Highs_changeColBounds");
    }

    /// Set the bounds of a zero-based column.
    ///
    /// Throws: `HighsException` if `tryChangeColBounds` fails.
    void changeColBounds(size_t col, double lower, double upper) @safe
    {
        tryChangeColBounds(col, lower, upper).orThrow();
    }

    /// Replace both bounds of constraint `row` without reloading the matrix.
    /// Rows start at zero. Equal bounds impose an equality.
    Status tryChangeRowBounds(size_t row, double lower, double upper) @trusted @nogc
    {
        auto status = ready();
        if (!status.ok) return status;
        if (row >= state.rows || !validBounds(lower, upper)) return invalid("Invalid row or bounds");
        return nativeStatus(native!(c.Highs_changeRowBounds)(state.handle, cast(Index) row, lower, upper),
            "Highs_changeRowBounds");
    }

    /// Set the bounds of a zero-based row.
    ///
    /// Throws: `HighsException` if `tryChangeRowBounds` fails.
    void changeRowBounds(size_t row, double lower, double upper) @safe
    {
        tryChangeRowBounds(row, lower, upper).orThrow();
    }

    /// Set the linear objective coefficient of zero-based column `col`.
    /// The new cost must be finite. This leaves any quadratic terms unchanged.
    Status tryChangeColCost(size_t col, double cost) @trusted @nogc
    {
        import std.math : isFinite;
        auto status = ready();
        if (!status.ok) return status;
        if (col >= state.cols || !isFinite(cost)) return invalid("Invalid column or cost");
        return nativeStatus(native!(c.Highs_changeColCost)(state.handle, cast(Index) col, cost),
            "Highs_changeColCost");
    }

    /// Set a column's linear objective coefficient.
    ///
    /// Throws: `HighsException` if `tryChangeColCost` fails.
    void changeColCost(size_t col, double cost) @safe
    {
        tryChangeColCost(col, cost).orThrow();
    }

    // A loaded model's dimensions already fit Index and the byte size of
    // any slice of that length. Subtract before adding an inclusive end.
    private static Status checkSelection(size_t first, size_t count, size_t limit)
        @safe pure nothrow @nogc
    {
        if (first > limit || count > limit - first)
            return invalid("Update range exceeds model dimensions");
        return success;
    }

    private static Status checkSelection(scope const(Index)[] indices, size_t count, size_t limit)
        @safe pure nothrow @nogc
    {
        if (indices.length != count || count > limit)
            return invalid("Expected one index per update within model dimensions");
        if (!aligned(indices)) return invalid("Unaligned update indices");
        Index previous = -1;
        foreach (index; indices)
        {
            if (index <= previous || index >= limit)
                return invalid("Update indices must be in range and strictly increasing");
            previous = index;
        }
        return success;
    }

    private Status checkBoundsBatch(T)(scope T selection, size_t limit,
        scope const(double)[] lower, scope const(double)[] upper) const @safe @nogc
    {
        auto status = ready();
        if (!status.ok) return status;
        if (lower.length != upper.length) return invalid("Mismatched bound lengths");
        status = checkSelection(selection, lower.length, limit);
        if (!status.ok) return status;
        if (!aligned(lower) || !aligned(upper)) return invalid("Unaligned bounds");
        foreach (i, lo; lower)
            if (!validBounds(lo, upper[i])) return invalid("Invalid bounds");
        return success;
    }

    private Status checkCostBatch(T)(scope T selection, scope const(double)[] costs)
        const @safe @nogc
    {
        import std.math : isFinite;
        auto status = ready();
        if (!status.ok) return status;
        status = checkSelection(selection, costs.length, numCols);
        if (!status.ok) return status;
        if (!aligned(costs)) return invalid("Unaligned costs");
        foreach (cost; costs)
            if (!isFinite(cost)) return invalid("Nonfinite objective coefficient");
        return success;
    }

    // The checks above establish alignment, lengths and representable indices
    // before we take pointers. HiGHS copies the slices during each call.
    // Skip empty batches before computing an inclusive end or passing pointers.
    /// Replace linear costs for consecutive columns starting at `first`.
    /// The range length is the number of costs.
    /// All costs must be finite. An empty range may start at `numCols`.
    Status tryChangeColCosts(size_t first, scope const(double)[] costs) @trusted @nogc
    {
        auto status = checkCostBatch(first, costs);
        if (!status.ok || !costs.length) return status;
        return nativeStatus(native!(c.Highs_changeColsCostByRange)(state.handle,
            cast(Index) first, cast(Index) (first + costs.length - 1), costs.ptr),
            "Highs_changeColsCostByRange");
    }

    /// Replace linear costs for consecutive columns starting at `first`.
    /// Supply one finite cost per column. Column indices start at zero.
    ///
    /// Throws: `HighsException` if `tryChangeColCosts` fails.
    void changeColCosts(size_t first, scope const(double)[] costs) @safe
    {
        tryChangeColCosts(first, costs).orThrow();
    }

    /// Replace consecutive costs from a contiguous Mir vector of doubles.
    /// The vector may be read-only. HiGHS copies the values during the call.
    Status tryChangeColCosts(V)(size_t first, scope V costs) @safe @nogc
        if (isMirVector!(V, const(double)))
    {
        return tryChangeColCosts(first, costs.field);
    }

    /// Replace consecutive costs from a contiguous Mir vector of doubles.
    /// Throws: `HighsException` if `tryChangeColCosts` fails.
    void changeColCosts(V)(size_t first, scope V costs) @safe
        if (isMirVector!(V, const(double)))
    {
        tryChangeColCosts(first, costs).orThrow();
    }

    /// Replace linear costs for selected columns.
    /// Supply strictly increasing zero-based column indices and
    /// one finite cost per index.
    Status tryChangeColCosts(scope const(Index)[] columns, scope const(double)[] costs) @trusted @nogc
    {
        auto status = checkCostBatch(columns, costs);
        if (!status.ok || !costs.length) return status;
        return nativeStatus(native!(c.Highs_changeColsCostBySet)(state.handle,
            cast(Index) costs.length, columns.ptr, costs.ptr),
            "Highs_changeColsCostBySet");
    }

    /// Replace linear costs for selected columns.
    /// List the zero-based indices in strictly increasing order and
    /// supply one finite cost for each index.
    ///
    /// Throws: `HighsException` if `tryChangeColCosts` fails.
    void changeColCosts(scope const(Index)[] columns, scope const(double)[] costs) @safe
    {
        tryChangeColCosts(columns, costs).orThrow();
    }

    /// Replace both bounds for consecutive columns starting at `first`.
    /// The range length is the number of bound pairs.
    /// Supply equal-length arrays. An empty range may start at `numCols`.
    Status tryChangeColBounds(size_t first,
        scope const(double)[] lower, scope const(double)[] upper) @trusted @nogc
    {
        auto status = checkBoundsBatch(first, numCols, lower, upper);
        if (!status.ok || !lower.length) return status;
        return nativeStatus(native!(c.Highs_changeColsBoundsByRange)(state.handle,
            cast(Index) first, cast(Index) (first + lower.length - 1), lower.ptr, upper.ptr),
            "Highs_changeColsBoundsByRange");
    }

    /// Replace both bounds for consecutive columns starting at `first`.
    /// The lower and upper slices must have the same length. Columns start at zero.
    ///
    /// Throws: `HighsException` if `tryChangeColBounds` fails.
    void changeColBounds(size_t first,
        scope const(double)[] lower, scope const(double)[] upper) @safe
    {
        tryChangeColBounds(first, lower, upper).orThrow();
    }

    /// Replace both bounds for selected columns.
    /// Supply strictly increasing zero-based column indices and
    /// one lower and upper bound per index.
    Status tryChangeColBounds(scope const(Index)[] columns,
        scope const(double)[] lower, scope const(double)[] upper) @trusted @nogc
    {
        auto status = checkBoundsBatch(columns, numCols, lower, upper);
        if (!status.ok || !lower.length) return status;
        return nativeStatus(native!(c.Highs_changeColsBoundsBySet)(state.handle,
            cast(Index) lower.length, columns.ptr, lower.ptr, upper.ptr),
            "Highs_changeColsBoundsBySet");
    }

    /// Replace both bounds for selected columns.
    /// List the zero-based indices in strictly increasing order and
    /// supply one lower and one upper bound for each index.
    ///
    /// Throws: `HighsException` if `tryChangeColBounds` fails.
    void changeColBounds(scope const(Index)[] columns,
        scope const(double)[] lower, scope const(double)[] upper) @safe
    {
        tryChangeColBounds(columns, lower, upper).orThrow();
    }

    /// Replace both bounds for consecutive rows starting at `first`.
    /// The range length is the number of bound pairs.
    /// Supply equal-length arrays. An empty range may start at `numRows`.
    Status tryChangeRowBounds(size_t first,
        scope const(double)[] lower, scope const(double)[] upper) @trusted @nogc
    {
        auto status = checkBoundsBatch(first, numRows, lower, upper);
        if (!status.ok || !lower.length) return status;
        return nativeStatus(native!(c.Highs_changeRowsBoundsByRange)(state.handle,
            cast(Index) first, cast(Index) (first + lower.length - 1), lower.ptr, upper.ptr),
            "Highs_changeRowsBoundsByRange");
    }

    /// Replace both bounds for consecutive rows starting at `first`.
    /// The lower and upper slices must have the same length. Rows start at zero.
    ///
    /// Throws: `HighsException` if `tryChangeRowBounds` fails.
    void changeRowBounds(size_t first,
        scope const(double)[] lower, scope const(double)[] upper) @safe
    {
        tryChangeRowBounds(first, lower, upper).orThrow();
    }

    /// Replace both bounds for selected rows.
    /// Supply strictly increasing zero-based row indices and
    /// one lower and upper bound per index.
    Status tryChangeRowBounds(scope const(Index)[] rows,
        scope const(double)[] lower, scope const(double)[] upper) @trusted @nogc
    {
        auto status = checkBoundsBatch(rows, numRows, lower, upper);
        if (!status.ok || !lower.length) return status;
        return nativeStatus(native!(c.Highs_changeRowsBoundsBySet)(state.handle,
            cast(Index) lower.length, rows.ptr, lower.ptr, upper.ptr),
            "Highs_changeRowsBoundsBySet");
    }

    /// Replace both bounds for selected rows.
    /// List the zero-based indices in strictly increasing order and
    /// supply one lower and one upper bound for each index.
    ///
    /// Throws: `HighsException` if `tryChangeRowBounds` fails.
    void changeRowBounds(scope const(Index)[] rows,
        scope const(double)[] lower, scope const(double)[] upper) @safe
    {
        tryChangeRowBounds(rows, lower, upper).orThrow();
    }

    /// Update two consecutive costs and the bounds of two nonadjacent variables.
    @safe unittest
    {
        import highsd;

        auto solver = Solver.create();
        solver.load(LinearProgram([1, 1, 1], [0, 0, 0], [5, 5, 5],
            null, null, csr([0], null, null)));
        solver.changeColCosts(1, [-1, -2]);
        solver.changeColBounds([0, 2], [1, 0], [5, 3]);
        auto result = solver.solve();
        assert(result.hasPrimal && result.colValue == [1, 5, 3]);
    }

    /// Set one constraint coefficient at a zero-based row and column.
    /// Supply a finite value. Zero removes an existing entry. A nonzero edit
    /// requires room for one more stored entry, since the coefficient may be new.
    ///
    /// HiGHS warns when it treats a tiny nonzero value as zero, which can
    /// remove an existing entry. It also warns when you set an absent entry
    /// to zero. These warnings apply only to the edit and do not carry over
    /// to the next solve.
    Status tryChangeCoefficient(size_t row, size_t col, double value) @trusted @nogc
    {
        import std.math : isFinite;
        auto status = ready();
        if (!status.ok) return status;
        if (row >= state.rows || col >= state.cols || !isFinite(value))
            return invalid("Invalid matrix position or coefficient");
        if (value != 0 && !canAddEntry(native!(c.Highs_getNumNz)(state.handle)))
            return invalid("No room for another matrix entry");
        return nativeStatus(native!(c.Highs_changeCoeff)(state.handle,
            cast(Index) row, cast(Index) col, value), "Highs_changeCoeff");
    }

    /// Insert, replace or remove one constraint coefficient. Warnings return
    /// normally. Use `tryChangeCoefficient` to detect them.
    /// Throws: `HighsException` if `tryChangeCoefficient` fails.
    void changeCoefficient(size_t row, size_t col, double value) @safe
    {
        tryChangeCoefficient(row, col, value).orThrow();
    }

    /// Replace the objective's constant term with a finite value.
    /// This sets the offset itself, regardless of the previous offset.
    Status tryChangeObjectiveOffset(double offset) @trusted @nogc
    {
        import std.math : isFinite;
        auto status = ready();
        if (!status.ok) return status;
        if (!isFinite(offset)) return invalid("Nonfinite objective offset");
        return nativeStatus(native!(c.Highs_changeObjectiveOffset)(state.handle, offset),
            "Highs_changeObjectiveOffset");
    }

    /// Set the constant term in the objective.
    /// Throws: `HighsException` if `tryChangeObjectiveOffset` fails.
    void changeObjectiveOffset(double offset) @safe
    {
        tryChangeObjectiveOffset(offset).orThrow();
    }

    /// Switch a loaded linear or mixed-integer model between minimization and
    /// maximization. A quadratic model accepts only `Sense.minimize`.
    Status tryChangeSense(Sense sense) @trusted @nogc
    {
        auto status = ready();
        if (!status.ok) return status;
        if (sense != Sense.minimize && (sense != Sense.maximize || state.quadratic))
            return invalid("Invalid objective sense");
        return nativeStatus(native!(c.Highs_changeObjectiveSense)(state.handle, sense),
            "Highs_changeObjectiveSense");
    }

    /// Change the objective direction.
    ///
    /// Throws: `HighsException` if `tryChangeSense` fails.
    void changeSense(Sense sense) @safe { tryChangeSense(sense).orThrow(); }

    private Status ready() const @trusted nothrow @nogc
    {
        if (!isOpen) return closed;
        if (!state.loaded) return Status(Code.invalidState, "Load a model before solving");
        return success;
    }

    // Only compile-time string literals are used for these synchronous queries.
    private Index integerInfo(string name)() @trusted @nogc
    {
        Index value;
        auto rc = native!(c.Highs_getIntInfoValue)(state.handle, name.ptr, &value);
        return rc == c.kHighsStatusOk ? value : -1;
    }

    private double doubleInfo(string name)() @trusted @nogc
    {
        double value;
        auto rc = native!(c.Highs_getDoubleInfoValue)(state.handle, name.ptr, &value);
        return rc == c.kHighsStatusOk ? value : double.nan;
    }

    private Status run(out SolveInfo info) @trusted @nogc
    {
        auto status = nativeStatus(native!(c.Highs_run)(state.handle), "Highs_run");
        if (!status.ok) return status;
        if (state.loadWarning && status.code == Code.success)
            status = Status(Code.warning, "HiGHS model load");
        info.warning = status.code == Code.warning;
        info.modelStatus = cast(ModelStatus) native!(c.Highs_getModelStatus)(state.handle);
        if (info.modelStatus == ModelStatus.empty) return status;

        const primal = integerInfo!"primal_solution_status"();
        const dual = state.mixedInteger ? c.kHighsSolutionStatusNone : integerInfo!"dual_solution_status"();
        if (primal < 0 || dual < 0)
            return Status(Code.nativeError, "Solution status unavailable");
        info.primalStatus = cast(SolutionStatus) primal;
        info.dualStatus = cast(SolutionStatus) dual;
        if (state.mixedInteger)
        {
            long nodes;
            // HiGHS initializes the MIP bound to zero even before a MIP run.
            // Use its negative node-count sentinel to distinguish this case.
            if (native!(c.Highs_getInt64InfoValue)(state.handle, "mip_node_count", &nodes)
                    == c.kHighsStatusOk && nodes >= 0)
            {
                info.mipNodeCount = nodes;
                info.mipDualBound = doubleInfo!"mip_dual_bound"();
                if (info.hasPrimal) info.mipGap = doubleInfo!"mip_gap"();
            }
        }
        else info.basisValid = integerInfo!"basis_validity"() == c.kHighsBasisValidityValid;
        info.simplexIterations = integerInfo!"simplex_iteration_count"();
        info.ipmIterations = integerInfo!"ipm_iteration_count"();
        if (state.quadratic) info.qpIterations = integerInfo!"qp_iteration_count"();
        if (info.hasPrimal) info.objective = native!(c.Highs_getObjectiveValue)(state.handle);
        return status;
    }

    // Only validated, disjoint destinations reach this point. HiGHS skips
    // null pointers, writes synchronously and retains no pointers.
    private Status extract(scope SolveBuffers b, ref SolveInfo info, Status status)
        @trusted @nogc
    {
        if (!info.hasPrimal) return status;
        if (!info.hasDual)
        {
            b.colDual = null;
            b.rowDual = null;
        }
        if (!b.colValue.length && !b.rowValue.length && !b.colDual.length && !b.rowDual.length)
            return status;
        auto read = nativeStatus(native!(c.Highs_getSolution)(state.handle,
            b.colValue.length ? b.colValue.ptr : null, b.colDual.length ? b.colDual.ptr : null,
            b.rowValue.length ? b.rowValue.ptr : null, b.rowDual.length ? b.rowDual.ptr : null),
            "Highs_getSolution");
        if (read.code == Code.warning) info.warning = true;
        return read.code == Code.success ? status : read;
    }

    /// Solve the loaded model and fill the requested vectors in place.
    ///
    /// Use `SolveBuffers.init` to request only scalar information. The slices
    /// must have the lengths specified by `SolveBuffers`. Keep them writable
    /// and exclusive for the duration of the call. This method makes no D GC
    /// allocations. HiGHS can still allocate native memory.
    ///
    /// Validation failures leave every buffer unchanged. On success, a missing
    /// component leaves its buffer untouched. Discard all output if native
    /// solution extraction fails.
    ///
    /// Returns: A checked `SolveInfo`. After checking the status, use
    /// `hasPrimal` and `hasDual` before reading the corresponding buffers.
    Checked!SolveInfo trySolveInto(scope SolveBuffers buffers) @safe @nogc
    {
        auto status = ready();
        if (!status.ok) return Checked!SolveInfo(status);
        if (!buffers.valid(numCols, numRows))
            return Checked!SolveInfo(invalid("Expected exact, aligned, disjoint solution buffers"));
        SolveInfo info;
        status = run(info);
        if (status.ok) status = extract(buffers, info, status);
        return Checked!SolveInfo(status, status.ok ? info : SolveInfo.init);
    }

    /// Write variable values into a writable, contiguous Mir vector of
    /// `numCols` doubles. Give the solver exclusive use during the call.
    /// Check `hasPrimal` before reading the vector. The failure and allocation
    /// rules are the same as for `trySolveInto` with `SolveBuffers`.
    Checked!SolveInfo trySolveInto(V)(scope V colValue) @safe @nogc
        if (isMirVector!(V, double))
    {
        // Empty SolveBuffers fields skip extraction. A direct vector requests it.
        if (!colValue.length && numCols)
            return Checked!SolveInfo(invalid("Expected one value per column"));
        return trySolveInto(SolveBuffers(colValue: colValue.field));
    }

    /// Solve into caller-provided storage with the same rules as `trySolveInto`.
    ///
    /// Returns: Scalar results. Check `hasPrimal` and `hasDual` before reading buffers.
    /// Throws: `HighsException` if the operation fails. Reaching a limit or
    /// proving infeasibility is a normal outcome.
    SolveInfo solveInto(scope SolveBuffers buffers) @safe
    {
        return trySolveInto(buffers).orThrow();
    }

    /// Reuse the same array after changing a constraint. The first snapshot
    /// still contains the solution to the original problem.
    @safe unittest
    {
        import highsd;

        auto solver = Solver.create();
        solver.load(LinearProgram([1], [0], [4], [2], [3], csc([0, 1], [0], [1])));
        auto original = solver.solve();
        double[1] x;
        auto result = solver.solveInto(SolveBuffers(colValue: x[]));
        assert(result.hasPrimal && x[0] == 2);
        solver.changeRowBounds(0, 3, 3);
        auto revised = solver.solveInto(SolveBuffers(colValue: x[]));
        assert(revised.hasPrimal && x[0] == 3);
        assert(original.colValue[0] == 2);
    }

    /// Write variable values into a writable, contiguous Mir vector of
    /// `numCols` doubles. Check `hasPrimal` before reading the vector.
    /// Throws: `HighsException` if `trySolveInto` fails.
    SolveInfo solveInto(V)(scope V colValue) @safe
        if (isMirVector!(V, double))
    {
        return trySolveInto(colValue).orThrow();
    }

    /// Solve the loaded model and allocate a snapshot of the available vectors.
    ///
    /// Returns: A checked `SolveResult`. A warning may still include a feasible
    /// solution. Check `modelStatus` before claiming optimality.
    Checked!SolveResult trySolve() @safe
    {
        auto status = ready();
        if (!status.ok) return Checked!SolveResult(status);
        SolveResult result;
        status = run(result.info);
        if (!status.ok) return Checked!SolveResult(status);
        if (result.hasPrimal)
        {
            result.colValue = new double[numCols];
            result.rowValue = new double[numRows];
            if (result.hasDual)
            {
                result.colDual = new double[numCols];
                result.rowDual = new double[numRows];
            }
            status = extract(SolveBuffers(result.colValue, result.rowValue,
                result.colDual, result.rowDual), result.info, status);
            if (!status.ok) return Checked!SolveResult(status);
        }
        return Checked!SolveResult(status, result);
    }

    /// Solve the loaded model and keep a snapshot independent of this solver.
    ///
    /// Returns: The outcome and available solution vectors.
    /// Throws: `HighsException` for an invalid solver state or a failed native call.
    SolveResult solve() @safe { return trySolve().orThrow(); }

    ~this() @safe nothrow @nogc { close(); }
}

@safe unittest
{
    import core.lifetime : move;
    import std.exception : assertThrown;
    import std.traits : isCopyable;
    static assert(!isCopyable!Solver);
    static assert(!isCopyable!(Checked!Solver));
    Solver empty;
    assert(!empty.isOpen);
    auto checked = Solver.tryCreate();
    assert(checked.status.ok);
    auto solver = checked.orThrow();
    assert(checked.status.code == Code.uninitialized);
    assert(!checked.value.isOpen);
    assertThrown!HighsException(checked.orThrow());
    auto owner = move(solver);
    assert(!solver.isOpen && owner.isOpen);
    solver.close();
    owner.close();
    owner.close();
    assert(!owner.isOpen);
}

@safe @nogc unittest
{
    auto a = Solver.tryCreate();
    assert(a.status.ok);
    a.value.close();
}

/// Solve a linear, mixed-integer or continuous convex quadratic model once.
///
/// This creates a quiet temporary solver with default options, copies
/// the model into it and closes it before returning. The result owns
/// its vectors. Use a reusable `Solver` to change options or bounds.
///
/// Returns: A checked result. Inspect `status.ok` before reading `value`.
/// A successful operation can report infeasibility, unboundedness or a limit.
Checked!SolveResult trySolve(Model)(scope const Model model) @safe
    if (is(Model == LinearProgram) || is(Model == QuadraticProgram))
{
    auto owner = Solver.tryCreate();
    if (!owner.status.ok) return Checked!SolveResult(owner.status);
    auto status = owner.value.tryLoad(model);
    if (!status.ok) return Checked!SolveResult(status);
    return owner.value.trySolve();
}

/// An infeasible model is a valid result of a successful call.
@safe unittest
{
    import highsd;

    auto lp = LinearProgram([1], [0], [1], [2], [double.infinity],
        csc([0, 1], [0], [1]));
    auto attempt = trySolve(lp);
    assert(attempt.status.ok);
    assert(attempt.value.modelStatus == ModelStatus.infeasible);
    assert(!attempt.value.hasPrimal);
}

/// Solve a model once with default options.
///
/// Returns: A snapshot of the outcome and any available solution vectors.
/// Check `hasPrimal` before using the objective or variable values.
/// Throws: `HighsException` if solver creation, loading, solving or extraction
/// fails. Infeasibility and unboundedness are reported in `modelStatus`.
SolveResult solve(Model)(scope const Model model) @safe
    if (is(Model == LinearProgram) || is(Model == QuadraticProgram))
{
    return trySolve(model).orThrow();
}

/// Choose at most one of two binary variables.
@safe unittest
{
    import highsd;

    auto mip = LinearProgram([1, 2], [0, 0], [1, 1], [0], [1],
        csc([0, 1, 2], [0, 0], [1, 1]), Sense.maximize,
        integrality: [VariableType.integer, VariableType.integer]);
    auto result = solve(mip);
    assert(result.modelStatus == ModelStatus.optimal);
    assert(result.hasPrimal && result.objective == 2);
}

version (unittest)
{
    import std.math : abs, isNaN;
    import std.exception : assertThrown;

    private LinearProgram exampleLP() @safe
    {
        return LinearProgram([1, 1], [0, 1], [4, double.infinity],
            [-double.infinity, 5, 6], [7, 15, double.infinity],
            csc([0, 2, 5], [1, 2, 0, 1, 2], [1, 3, 1, 2, 2]), offset: 3);
    }
}

@safe unittest
{
    auto lp = exampleLP();
    auto result = solve(lp);
    assert(result.modelStatus == ModelStatus.optimal && result.hasDual);
    assert(abs(result.objective - 5.75) < 1e-8);
    assert(abs(result.colValue[0] - 0.5) < 1e-8 && abs(result.colValue[1] - 2.25) < 1e-8);
    foreach (i, expected; [2.25, 5.0, 6.0]) assert(abs(result.rowValue[i] - expected) < 1e-8);
    assert(result.colDual.length == 2 && result.rowDual.length == 3);
    assert(abs(result.rowDual[1] - 0.25) < 1e-8 && abs(result.rowDual[2] - 0.25) < 1e-8);

    lp.sense = Sense.maximize;
    auto maximum = trySolve(lp);
    assert(maximum.status.ok && abs(maximum.value.objective - 12.5) < 1e-8);
    assert(abs(maximum.value.colValue[0] - 4) < 1e-8);
    assert(abs(maximum.value.colValue[1] - 5.5) < 1e-8);
}

@safe unittest
{
    auto solver = Solver.create();
    assert(solver.trySolve().status.code == Code.invalidState);
    auto lp = LinearProgram([1], [0], [1], [2], [double.infinity], csc([0, 1], [0], [1]));
    solver.load(lp);
    auto r = solver.solve();
    assert(r.modelStatus == ModelStatus.infeasible);
    assert(!r.hasPrimal && !r.colValue.length && isNaN(r.objective));
    lp.cost = null;
    assert(solver.tryLoad(lp).code == Code.invalidArgument);
    assertThrown!HighsException(solver.load(lp));
    assert(solver.solve().modelStatus == ModelStatus.infeasible);
    solver.close();
    assert(solver.tryLoad(lp).code == Code.invalidState);
    assertThrown!HighsException(cast(void) solver.solve());

    auto unbounded = LinearProgram([1], [0], [double.infinity], null, null,
        csc([0, 0], null, null), Sense.maximize);
    auto u = solve(unbounded);
    assert(u.modelStatus == ModelStatus.unbounded);
    assert(u.hasPrimal && u.colValue[0] >= 0 && !u.hasDual);
}

@safe unittest
{
    import core.lifetime : move;
    double[2] cost = [1, 1];
    scope lp = exampleLP();
    lp.cost = cost[];
    auto source = Solver.create();
    source.load(lp);
    cost[] = -10;
    auto solver = move(source);
    assert(source.tryChangeColBounds(0, 0, 1).code == Code.invalidState);
    auto original = solver.solve();
    assert(abs(original.objective - 5.75) < 1e-8);
    solver.changeColBounds(1, 1, 2);
    double[2] x, reduced;
    double[3] ax, prices;
    auto revised = solver.solveInto(SolveBuffers(x[], ax[], reduced[], prices[]));
    assert(revised.hasDual && abs(revised.objective - 6) < 1e-8);
    assert(abs(x[0] - 1) < 1e-8 && abs(x[1] - 2) < 1e-8);
    assert(abs(ax[1] - 5) < 1e-8 && abs(prices[1] - 1) < 1e-8);
    assert(abs(reduced[1] + 1) < 1e-8);
    solver.changeColBounds(1, 1, double.infinity);
    solver.changeSense(Sense.maximize);
    assert(abs(solver.solve().objective - 12.5) < 1e-8);
    solver.changeRowBounds(0, 2, 2);
    solver.changeColCost(0, 2);
    assert(abs(solver.solve().objective - 13) < 1e-8);
    assert(!solver.tryChangeColCost(size_t.max, 1).ok);
    assert(!solver.tryChangeColBounds(2, 0, 1).ok);
    assert(!solver.tryChangeRowBounds(0, double.nan, 2).ok);
    assert(!solver.tryChangeRowBounds(3, 1, 2).ok);
    solver.close();
    assert(abs(original.objective - 5.75) < 1e-8 && abs(original.colValue[1] - 2.25) < 1e-8);
}

@safe unittest
{
    auto solver = Solver.create();
    solver.load(exampleLP());
    double[5] data = 99;
    foreach (bad; [SolveBuffers(data[0 .. 1]), SolveBuffers(data[0 .. 2], data[1 .. 4]),
        SolveBuffers(data[0 .. 2], null, data[0 .. 2]), SolveBuffers(null, data[])])
    {
        assert(solver.trySolveInto(bad).status.code == Code.invalidArgument);
        assertThrown!HighsException(cast(void) solver.solveInto(bad));
        foreach (x; data) assert(x == 99);
    }
    auto info = solver.solveInto(SolveBuffers(data[0 .. 2], data[2 .. 5]));
    assert(info.hasPrimal && abs(data[0] - 0.5) < 1e-8 && abs(data[4] - 6) < 1e-8);
    solver.changeRowBounds(0, 100, 100);
    auto infeasible = solver.solveInto(SolveBuffers(data[0 .. 2], data[2 .. 5]));
    assert(!infeasible.hasPrimal && abs(data[0] - 0.5) < 1e-8);
}

@safe unittest
{
    auto solver = Solver.create();
    assert(solver.tryChangeColCosts(0, null).code == Code.invalidState);
    solver.load(LinearProgram([1, 1, 1, 1], [0, 0, 0, 0], [10, 10, 10, 10],
        [0, 0, 0], [10, 10, 10], csr([0, 1, 2, 3], [0, 1, 3], [1, 1, 1])));
    solver.changeColCosts(1, [-1, -2]);
    solver.changeColBounds([0, 2], [1, 2], [5, 6]);
    solver.changeRowBounds(1, [2, 3], [4, 6]);
    auto first = solver.solve();
    assert(first.hasPrimal && first.colValue == [1, 4, 6, 3] && first.objective == -12);

    solver.changeColCosts([0, 3], [-3, -4]);
    solver.changeColBounds(1, [0, 0], [3, 4]);
    solver.changeRowBounds([0, 2], [0, 0], [3, 5]);
    auto next = solver.solve();
    assert(next.hasPrimal && next.colValue == [3, 3, 4, 5] && next.objective == -40);
    assert(first.colValue == [1, 4, 6, 3]);
    assertThrown!HighsException(solver.changeColCosts([1, 1], [4, 3]));
    assertThrown!HighsException(solver.changeRowBounds(2, [0, 0], [3, 4]));
    solver.close();
    assert(solver.tryChangeColBounds([0], [0], [1]).code == Code.invalidState);
}

// Borrow stack arrays only during the call. All six paths must compile without the GC.
@safe @nogc unittest
{
    auto owner = Solver.tryCreate();
    assert(owner.status.ok);
    double[3] cost = [1, 1, 1], lo = 0, hi = 10, x;
    Index[4] starts = [0, 1, 2, 3];
    Index[3] rows = [0, 1, 2];
    auto loaded = owner.value.tryLoad(LinearProgram(cost[], lo[], hi[], lo[], hi[],
        csc(starts[], rows[], cost[])));
    assert(loaded.ok);
    Index[2] selected = [0, 2];
    double[2] price = [-2, -3], lower = 1, upper = [3, 4];
    auto a = owner.value.tryChangeColCosts(1, price[]);
    auto b = owner.value.tryChangeColCosts(selected[], price[]);
    auto c1 = owner.value.tryChangeColBounds(1, lower[], upper[]);
    auto d = owner.value.tryChangeColBounds(selected[], lower[], upper[]);
    auto e = owner.value.tryChangeRowBounds(1, lower[], upper[]);
    auto f = owner.value.tryChangeRowBounds(selected[], lower[], upper[]);
    assert(a.ok && b.ok && c1.ok && d.ok && e.ok && f.ok);
    assert(price[1] == -3 && upper[1] == 4 && selected[1] == 2);
    selected[] = 0;
    price[] = lower[] = upper[] = 0;
    auto result = owner.value.trySolveInto(SolveBuffers(x[]));
    assert(result.status.ok && result.value.hasPrimal);
    assert(x[0] == 3 && x[1] == 3 && x[2] == 4 && result.value.objective == -24);
}

@safe unittest
{
    auto solver = Solver.create();
    assert(solver.tryChangeCoefficient(0, 0, 1).code == Code.invalidState);
    solver.load(LinearProgram([1, 3], [0, 0], [4, 5], [6], [double.infinity],
        csr([0, 1], [1], [1]), offset: 3));
    solver.changeCoefficient(0, 0, 2);
    auto original = solver.solve();
    assert(original.hasPrimal && original.objective == 6 && original.colValue == [3, 0]);
    solver.changeCoefficient(0, 0, 1);
    solver.changeObjectiveOffset(-1);
    auto revised = solver.solve();
    assert(revised.hasPrimal && revised.objective == 9 && revised.colValue == [4, 2]);
    solver.changeObjectiveOffset(4);
    assert(solver.solve().objective == 14);
    solver.changeCoefficient(0, 0, 0);
    assert(solver.solve().modelStatus == ModelStatus.infeasible);
    auto tiny = solver.tryChangeCoefficient(0, 0, 1e-12);
    assert(tiny.code == Code.warning && tiny.detail == "Highs_changeCoeff");
    assert(solver.solve().modelStatus == ModelStatus.infeasible);
    auto large = solver.tryChangeCoefficient(0, 0, 1e25);
    assert(large.code == Code.nativeError && large.detail == "Highs_changeCoeff");
    assert(original.objective == 6 && original.colValue == [3, 0]);
    solver.close();
    assert(solver.tryChangeObjectiveOffset(1).code == Code.invalidState);
    assertThrown!HighsException(solver.changeObjectiveOffset(1));
}

// The caller can reuse all three CSR arrays immediately after loading.
@safe @nogc unittest
{
    Index[5] starts = [0, 1, 3, 3, 5];
    Index[5] columns = [1, 0, 1, 0, 1];
    double[5] entries = [1, 1, 2, 3, 2];
    double[2] cost = [1, 1], lower = [0, 1], upper = [4, double.infinity];
    double[4] lo = [-double.infinity, 5, 0, 6], hi = [7, 15, 0, double.infinity];
    auto owner = Solver.tryCreate();
    assert(owner.status.ok);
    auto loaded = owner.value.tryLoad(LinearProgram(cost[], lower[], upper[], lo[], hi[],
        csr(starts[], columns[], entries[]), offset: 3));
    assert(loaded.ok);
    starts[] = 0;
    columns[] = 0;
    entries[] = 0;
    double[2] x, reduced;
    double[4] activity, dual;
    auto buffers = SolveBuffers(x[], activity[], reduced[], dual[]);
    auto first = owner.value.trySolveInto(buffers);
    assert(first.status.ok && first.value.hasPrimal && first.value.hasDual);
    assert(abs(first.value.objective - 5.75) < 1e-8);
    assert(abs(x[0] - 0.5) < 1e-8 && abs(x[1] - 2.25) < 1e-8);
    assert(abs(activity[0] - 2.25) < 1e-8 && activity[2] == 0);
    assert(abs(dual[1] - 0.25) < 1e-8 && abs(dual[3] - 0.25) < 1e-8);
    assert(abs(reduced[0]) < 1e-8 && abs(reduced[1]) < 1e-8);
    auto changed = owner.value.tryChangeColBounds(1, 1, 2);
    assert(changed.ok);
    auto revised = owner.value.trySolveInto(buffers);
    assert(revised.status.ok && revised.value.hasPrimal && abs(revised.value.objective - 6) < 1e-8);
}

@safe unittest
{
    auto lp = LinearProgram([1, 2], [1, 0], [4, 3], [0], [0], csr([0, 0], null, null));
    auto r = solve(lp);
    assert(r.hasPrimal && r.objective == 1 && r.rowValue[0] == 0);
    lp.rowLower = lp.rowUpper = null;
    lp.matrix = csr([0], null, null);
    r = solve(lp);
    assert(r.hasPrimal && r.objective == 1 && !r.rowValue.length);
}

// The native empty-model outcome depends on the column count. A row
// without coefficients is still a constraint when there are variables.
@safe unittest
{
    auto solver = Solver.create();
    auto noColumns = LinearProgram(rowLower: [1], rowUpper: [2],
        matrix: csc([0], null, null));
    solver.load(noColumns);
    double[1] activity = 42;
    auto empty = solver.solveInto(SolveBuffers(rowValue: activity[]));
    assert(empty.modelStatus == ModelStatus.empty && !empty.hasPrimal);
    assert(isNaN(empty.objective) && activity[0] == 42);

    solver.load(LinearProgram([1], [0], [1], [1], [2], csc([0, 0], null, null)));
    auto impossible = solver.solve();
    assert(impossible.modelStatus == ModelStatus.infeasible && !impossible.hasPrimal);
    solver.changeRowBounds(0, 0, 2);
    auto feasible = solver.solveInto(SolveBuffers(rowValue: activity[]));
    assert(feasible.modelStatus == ModelStatus.optimal && activity[0] == 0);
}

// A semidefinite Hessian may omit the diagonal of a purely linear column.
@safe unittest
{
    auto linear = LinearProgram([-4, 1], [0, 1], [5, 3], null, null,
        csc([0, 0, 0], null, null));
    auto qp = QuadraticProgram(linear, csc([0, 1, 1], [0], [2]));
    auto result = solve(qp);
    assert(result.modelStatus == ModelStatus.optimal && result.hasPrimal);
    assert(abs(result.objective + 3) < 1e-6);
    assert(abs(result.colValue[0] - 2) < 1e-6 && abs(result.colValue[1] - 1) < 1e-6);
}

@safe @nogc unittest
{
    double[1] cost = [1], lower = [1], upper = [2], x;
    Index[2] offsets = [0, 0];
    auto owner = Solver.tryCreate();
    auto status = owner.value.tryLoad(LinearProgram(cost[], lower[], upper[], null, null,
        csc(offsets[], null, null)));
    assert(status.ok);
    auto first = owner.value.trySolveInto(SolveBuffers(x[]));
    assert(first.status.ok && first.value.hasPrimal && x[0] == 1);
    assert(owner.value.tryChangeColCost(0, -1).ok);
    auto next = owner.value.trySolveInto(SolveBuffers(x[]));
    assert(next.status.ok && x[0] == 2);
}

@safe unittest
{
    auto solver = Solver.create();
    solver.setOption(BoolOption.logToConsole, false);
    solver.setOption(BoolOption.output, true);
    solver.setOption(DoubleOption.timeLimit, double.infinity);
    solver.setOption(DoubleOption.primalTolerance, 1e-8);
    solver.setOption(DoubleOption.dualTolerance, 1e-8);
    assert(!solver.trySetOption(DoubleOption.timeLimit, double.nan).ok);
    assert(!solver.trySetOption(DoubleOption.primalTolerance, 0).ok);
    assert(!solver.trySetOption(IntOption.simplexIterationLimit, -1).ok);
    static if (Index.sizeof < long.sizeof)
        assert(!solver.trySetOption(IntOption.simplexIterationLimit, long.max).ok);
    assert(!solver.trySetPresolve("off\0on").ok);
    assertThrown!HighsException(solver.setPresolve("invalid"));
    solver.setPresolve("off");
    solver.setOption(IntOption.simplexIterationLimit, 0);
    solver.load(exampleLP());
    double[2] x = 97;
    auto stopped = solver.trySolveInto(SolveBuffers(x[]));
    assert(stopped.status.code == Code.warning && stopped.value.warning);
    assert(stopped.value.modelStatus == ModelStatus.iterationLimit);
    assert(!stopped.value.hasPrimal && isNaN(stopped.value.objective));
    assert(x[0] == 97 && x[1] == 97);
    solver.setOption(IntOption.simplexIterationLimit, Index.max);
    assert(solver.solve().modelStatus == ModelStatus.optimal);
    solver.close();
    assert(solver.trySetPresolve("on").code == Code.invalidState);
}

@safe unittest
{
    auto mip = exampleLP();
    mip.sense = Sense.maximize;
    mip.integrality = [VariableType.integer];
    assert(trySolve(mip).status.code == Code.invalidArgument);
    mip.integrality = [VariableType.integer, cast(VariableType) 2];
    assert(!validate(mip).ok);
    mip.integrality = [VariableType.integer, VariableType.integer];
    auto r = solve(mip);
    assert(r.hasPrimal && r.modelStatus == ModelStatus.optimal);
    assert(!r.hasDual && !r.colDual.length && !r.rowDual.length);
    assert(abs(r.objective - 12) < 1e-8 && abs(r.mipDualBound - 12) < 1e-8);
    assert(r.mipNodeCount >= 0 && abs(r.mipGap) < 1e-8);
    import std.math : round;
    foreach (i, v; r.colValue)
    {
        assert(abs(v - round(v)) < 1e-8);
        assert(v >= mip.colLower[i] - 1e-8 && v <= mip.colUpper[i] + 1e-8);
    }
    foreach (i, v; r.rowValue)
        assert(v >= mip.rowLower[i] - 1e-8 && v <= mip.rowUpper[i] + 1e-8);
}

version (unittest)
{
    // Exercise cancellation through the raw interface only. No D allocation,
    // exceptions or retained context, even when called from native threads.
    private extern(C) void interrupt(int kind, const(char)* message,
        const(c.HighsCallbackDataOut)* data, c.HighsCallbackDataIn* input, void* context)
        nothrow @nogc
    {
        import std.math : isFinite;
        if (kind == c.kHighsCallbackSimplexInterrupt ||
            (kind == c.kHighsCallbackMipInterrupt && isFinite(data.mip_primal_bound)))
            input.user_interrupt = 1;
    }

    private void cancelDuring(ref Solver solver, Index kind) @trusted
    {
        assert(c.Highs_setCallback(solver.state.handle, &interrupt, null) == c.kHighsStatusOk);
        assert(c.Highs_startCallback(solver.state.handle, kind) == c.kHighsStatusOk);
    }
}

@safe unittest
{
    auto solver = Solver.create();
    solver.setPresolve("off");
    solver.load(exampleLP());
    cancelDuring(solver, c.kHighsCallbackSimplexInterrupt);
    auto stopped = solver.trySolve();
    assert(stopped.status.code == Code.warning);
    assert(stopped.value.modelStatus == ModelStatus.interrupt);
    assert(!stopped.value.hasPrimal && !stopped.value.colValue.length);
}

@safe unittest
{
    // Three knapsack constraints. Stopping after one improving solution
    // leaves a feasible incumbent and a strictly better bound in 1.16.1.
    enum n = 50;
    Index[n + 1] starts;
    Index[3 * n] indices;
    double[3 * n] values;
    double[n] costs, lower = 0, upper = 1;
    VariableType[n] types = VariableType.integer;
    foreach (j; 0 .. n)
    {
        starts[j] = 3 * j;
        costs[j] = (7 * j + 5) % 19 + 1;
        foreach (i; 0 .. 3)
        {
            indices[3 * j + i] = i;
            values[3 * j + i] = (j * (13 + 4 * i) + 4 + 5 * i) % 23 + 1;
        }
    }
    starts[n] = 3 * n;
    auto mip = LinearProgram(costs[], lower[], upper[], [0, 0, 0], [250, 250, 250],
        csc(starts[], indices[], values[]), Sense.maximize, integrality: types[]);
    auto solver = Solver.create();
    solver.setPresolve("off");
    solver.setOption(IntOption.mipImprovingSolutionLimit, 1);
    solver.load(mip);
    auto limited = solver.trySolve();
    assert(limited.status.code == Code.warning);
    auto r = limited.value;
    assert(r.modelStatus == ModelStatus.solutionLimit && r.hasPrimal && !r.hasDual);
    assert(r.colValue.length == n && r.mipDualBound > r.objective && r.mipGap > 0);
    foreach (v; r.rowValue) assert(v <= 250 + 1e-8);
    double cost = 0;
    foreach (i, v; r.colValue) cost += v * mip.cost[i];
    assert(abs(cost - r.objective) < 1e-8);
    solver.setOption(IntOption.mipImprovingSolutionLimit, Index.max);
    double[n] x, dual = 55;
    auto info = solver.solveInto(SolveBuffers(x[], null, dual[]));
    assert(info.modelStatus == ModelStatus.optimal && !info.hasDual);
    assert(abs(info.objective - 326) < 1e-8 && dual[0] == 55);
    assert(r.objective < info.objective);
    auto cancelled = Solver.create();
    cancelled.setPresolve("off");
    cancelled.load(mip);
    cancelDuring(cancelled, c.kHighsCallbackMipInterrupt);
    auto partial = cancelled.solve();
    assert(partial.warning && partial.modelStatus == ModelStatus.interrupt);
    assert(partial.hasPrimal && !partial.hasDual && partial.colValue.length == n);
    double actual = 0;
    foreach (j, value; partial.colValue) actual += value * costs[j];
    assert(abs(actual - partial.objective) < 1e-8);
    solver.load(exampleLP());
    auto lp = solver.solve();
    assert(lp.hasDual && lp.mipNodeCount == -1 && isNaN(lp.mipGap));
}

// Include each off-diagonal coefficient only once.
@safe unittest
{
    auto linear = LinearProgram([-4, -5], [0, 0], [double.infinity, double.infinity],
        null, null, csc([0, 0, 0], null, null));
    auto qp = QuadraticProgram(linear, csc([0, 2, 3], [0, 1, 1], [2, 1, 2]));
    auto result = solve(qp);
    assert(result.modelStatus == ModelStatus.optimal && result.hasPrimal);
    assert(abs(result.colValue[0] - 1) < 1e-6 && abs(result.colValue[1] - 2) < 1e-6);
    assert(abs(result.objective + 7) < 1e-7 && result.qpIterations >= 0);
    auto solver = Solver.create();
    qp.linear.offset = 3;
    solver.load(qp);
    assert(!solver.tryChangeSense(Sense.maximize).ok);
    double[2] x;
    auto info = solver.solveInto(SolveBuffers(x[]));
    assert(abs(info.objective + 4) < 1e-7 && abs(x[0] - 1) < 1e-6);
    qp.linear.integrality = [VariableType.continuous, VariableType.integer];
    assert(trySolve(qp).status.code == Code.invalidArgument);
    qp.linear.integrality = null;
    qp.linear.sense = Sense.maximize;
    assert(!qp.validate.ok);
    qp.linear.sense = Sense.minimize;
    qp.hessian = csc([0, 1, 3], [0, 0, 1], [2, 1, 2]);
    assert(!qp.validate.ok);
    qp.hessian = csc([0, 1, 2], [0, 1], [-1, 1]);
    assert(!qp.validate.ok);
    qp.hessian = csc([0, 1], [0], [2]);
    assert(!qp.validate.ok);
}

@safe unittest
{
    auto solver = Solver.create();
    solver.load(exampleLP());
    auto lp = LinearProgram([1], [0], [3], [0], [2], csc([0, 1], [0], [1e25]));
    // Above the upstream large_matrix_value threshold. HiGHS clears the model.
    auto failed = solver.tryLoad(lp);
    assert(failed.code == Code.nativeError && failed.detail == "Highs_passLp");
    assert(!solver.numCols && solver.trySolve().status.code == Code.invalidState);
    assertThrown!HighsException(solver.load(lp));
    lp.matrix = csc([0, 1], [0], [1e-12]);
    auto warning = solver.tryLoad(lp);
    assert(warning.code == Code.warning && solver.solve().warning);
    lp.matrix = csc([0, 0], null, null);
    solver.load(lp);
    auto clean = solver.solve();
    assert(!clean.warning && clean.modelStatus == ModelStatus.optimal);
    assert(clean.rowValue.length == 1 && clean.rowValue[0] == 0);

    auto empty = solve(LinearProgram(matrix: csc([0], null, null)));
    assert(empty.modelStatus == ModelStatus.empty && !empty.hasPrimal && isNaN(empty.objective));
}
