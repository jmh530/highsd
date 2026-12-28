/// Exclusive ownership of a HiGHS instance.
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

/// Move-only, thread-confined owner. Use create or tryCreate before use.
/// A scope exit closes a local owner even when a D exception propagates.
struct Solver
{
    private void* handle;
    // Suppress aggregate initialization from an arbitrary pointer.
    @disable this(void*);
    @disable this(this);

    /// Create a quiet solver and check the loaded ABI before passing model data.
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

        if (result.status.ok) result.value.handle = h;
        else native!(c.Highs_destroy)(h);
        return result;
    }

    /// Like tryCreate, throwing HighsException on failure.
    static Solver create() @safe
    {
        return tryCreate().orThrow();
    }

    /// False after close or ownership transfer.
    @property bool isOpen() const @safe nothrow @nogc
    {
        return handle !is null;
    }

    /// Release the native owner once. Safe to repeat.
    void close() @trusted nothrow @nogc
    {
        if (handle !is null) native!(c.Highs_destroy)(handle);
        handle = null;
    }

    private bool loaded, loadWarning;
    private size_t cols, rows;

    /// Replace the model. Validation failure preserves the previous model.
    /// After a native load error a successful load is required before solving.
    Status tryLoad(scope const LinearProgram model) @safe @nogc
    {
        if (!isOpen) return closed;
        auto status = validate(model);
        if (!status.ok) return status;

        loaded = false;
        status = pass(model);
        if (status.ok)
        {
            cols = model.cost.length;
            rows = model.rowLower.length;
            loaded = true;
            loadWarning = status.code == Code.warning;
        }
        return status;
    }

    /// Load a validated copy into HiGHS, retaining no D references.
    void load(scope const LinearProgram model) @safe
    {
        tryLoad(model).orThrow();
    }

    // validate proved every slice length, alignment, index and narrowing.
    // Highs::passModel copies the inputs and appends its own terminal offset.
    private Status pass(scope const LinearProgram p) @trusted @nogc
    {
        const n = cast(Index) p.cost.length;
        const m = cast(Index) p.rowLower.length;
        const nz = cast(Index) p.matrix.values.length;
        return nativeStatus(native!(c.Highs_passLp)(handle, n, m, nz,
            c.kHighsMatrixFormatColwise, p.sense, p.offset, p.cost.ptr,
            p.colLower.ptr, p.colUpper.ptr, p.rowLower.ptr, p.rowUpper.ptr,
            p.matrix.starts.ptr, p.matrix.indices.ptr, p.matrix.values.ptr), "Highs_passLp");
    }

    private Status ready() const @safe nothrow @nogc
    {
        if (!isOpen) return closed;
        if (!loaded) return Status(Code.invalidState, "Load a model before solving");
        return success;
    }

    // Only compile-time string literals are used for these synchronous queries.
    private Index integerInfo(string name)() @trusted @nogc
    {
        Index value;
        auto rc = native!(c.Highs_getIntInfoValue)(handle, name.ptr, &value);
        return rc == c.kHighsStatusOk ? value : -1;
    }

    private Status run(out SolveInfo info) @trusted @nogc
    {
        auto status = nativeStatus(native!(c.Highs_run)(handle), "Highs_run");
        if (!status.ok) return status;
        if (loadWarning && status.code == Code.success)
            status = Status(Code.warning, "HiGHS model load");
        info.warning = status.code == Code.warning;
        info.modelStatus = cast(ModelStatus) native!(c.Highs_getModelStatus)(handle);
        if (info.modelStatus == ModelStatus.empty) return status;

        const primal = integerInfo!"primal_solution_status"();
        const dual = integerInfo!"dual_solution_status"();
        if (primal < 0 || dual < 0)
            return Status(Code.nativeError, "Solution status unavailable");
        info.primalStatus = cast(SolutionStatus) primal;
        info.dualStatus = cast(SolutionStatus) dual;
        info.basisValid = integerInfo!"basis_validity"() == c.kHighsBasisValidityValid;
        info.simplexIterations = integerInfo!"simplex_iteration_count"();
        info.ipmIterations = integerInfo!"ipm_iteration_count"();
        if (info.hasPrimal) info.objective = native!(c.Highs_getObjectiveValue)(handle);
        return status;
    }

    // The caller exclusively owns these exact-sized output slices. HiGHS
    // writes synchronously and skips null destinations.
    private Status extract(scope double[] x, scope double[] ax,
        scope double[] reduced, scope double[] prices) @trusted @nogc
    {
        return nativeStatus(native!(c.Highs_getSolution)(handle,
            x.length ? x.ptr : null, reduced.length ? reduced.ptr : null,
            ax.length ? ax.ptr : null, prices.length ? prices.ptr : null), "Highs_getSolution");
    }

    /// Run and allocate only available solution vectors.
    Checked!SolveResult trySolve() @safe
    {
        auto status = ready();
        if (!status.ok) return Checked!SolveResult(status);
        SolveResult result;
        status = run(result.info);
        if (!status.ok) return Checked!SolveResult(status);
        if (result.hasPrimal)
        {
            result.colValue = new double[cols];
            result.rowValue = new double[rows];
            if (result.hasDual)
            {
                result.colDual = new double[cols];
                result.rowDual = new double[rows];
            }
            auto read = extract(result.colValue, result.rowValue, result.colDual, result.rowDual);
            if (!read.ok) return Checked!SolveResult(read);
        }
        return Checked!SolveResult(status, result);
    }

    /// Solve the loaded model, throwing only for API failures.
    SolveResult solve() @safe { return trySolve().orThrow(); }

    ~this() @safe nothrow @nogc { close(); }
}

///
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

/// Create, load, run and destroy a temporary owner.
Checked!SolveResult trySolve(scope const LinearProgram model) @safe
{
    auto owner = Solver.tryCreate();
    if (!owner.status.ok) return Checked!SolveResult(owner.status);
    auto status = owner.value.tryLoad(model);
    if (!status.ok) return Checked!SolveResult(status);
    return owner.value.trySolve();
}

/// Return an independent solution snapshot from a one-shot optimization.
SolveResult solve(scope const LinearProgram model) @safe
{
    return trySolve(model).orThrow();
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
