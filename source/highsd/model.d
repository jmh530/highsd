/// Describe an optimization problem with D arrays.
///
/// Models borrow their arrays. Keep those arrays alive and unchanged while
/// you use the model. After `Solver.load` returns, the solver has its own
/// copy. Use $(LINK2 #validate, validate) to check the data before opening a solver.
///
/// See_Also: $(LINK2 package.html, Getting started) · $(LINK2 solver.html, Solving and options)
module highsd.model;

import highsd : Index;
import highsd.status;
import c = highsd.raw;
import std.math : isFinite;

// Resolve the optional import only for Mir slices. Restrict the adapter to
// one-dimensional, pointer-backed storage. A contiguous matrix is not a vector.
private template isMirSlice(V)
{
    import std.traits : moduleName;

    static if (is(V == S!Args, alias S, Args...) && moduleName!S == "mir.ndslice.slice")
    {
        import mir.ndslice.slice : Slice;
        import std.traits : isInstanceOf;

        enum isMirSlice = isInstanceOf!(Slice, V);
    }
    else enum isMirSlice = false;
}

package template isMirVector(V, T)
{
    static if (isMirSlice!V)
    {
        import mir.ndslice.slice : Contiguous;
        enum isMirVector = V.N == 1 && V.kind == Contiguous &&
            is(V.Iterator == P*, P) && is(typeof(V.init.field) : T[]);
    }
    else enum isMirVector = false;
}

// Never slice a static array passed by value. It would be a local copy.
package enum isVector(V, T) = is(V == typeof(null)) ||
    (is(V == E[], E) && is(V : T[])) || isMirVector!(V, T);

package T[] vectorData(T, V)(return scope V values) @safe pure nothrow @nogc
    if (isVector!(V, T))
{
    static if (isMirVector!(V, T)) return values.field;
    else return values;
}

/// Objective sense. The default is minimization.
enum Sense : Index
{
    /// Find the smallest objective value.
    minimize = c.kHighsObjSenseMinimize,
    /// Find the largest objective value.
    maximize = c.kHighsObjSenseMaximize
}

/// How the entries of a sparse matrix are grouped.
enum MatrixFormat : Index
{
    /// Compressed sparse column storage.
    csc = c.kHighsMatrixFormatColwise,
    /// Compressed sparse row storage.
    csr = c.kHighsMatrixFormatRowwise
}

/// A borrowed view of a sparse matrix. Use $(LINK2 #csc, csc) to supply
/// one column at a time or $(LINK2 #csr, csr) to supply one row at a time.
///
/// Column or row `j` occupies the slice `starts[j] .. starts[j + 1]`
/// in both `indices` and `values`. Equal offsets describe an empty column
/// or row. Sort each slice by index and combine duplicates before loading.
struct SparseMatrix
{
    /// One offset per column (CSC) or row (CSR), then the entry count. Start at zero.
    const(Index)[] starts;
    /// Zero-based row numbers (CSC) or column numbers (CSR).
    const(Index)[] indices;
    /// One finite coefficient per index, in the same order.
    const(double)[] values;
    /// Defaults to CSC. Changing this field reinterprets the arrays without converting them.
    MatrixFormat format = MatrixFormat.csc;
}

/// Compatibility alias for `SparseMatrix`. Calling `Csc(starts, indices, values)`
/// still creates a CSC view, but a `Csc` parameter accepts either layout.
/// Check `matrix.format == MatrixFormat.csc` before treating the offsets as
/// column starts.
alias Csc = SparseMatrix;

/// Describe a matrix by column without copying or validating its arrays.
///
/// Params:
///     starts = Nondecreasing offsets of length one more than the column count.
///     indices = Zero-based row numbers, strictly increasing within each column.
///     values = Coefficients with the same length as `indices`.
/// Returns: A borrowed view. Both `validate` and `Solver.load` check its structure.
SparseMatrix csc(return scope const(Index)[] starts, return scope const(Index)[] indices,
    return scope const(double)[] values) @safe pure nothrow @nogc
{
    return SparseMatrix(starts, indices, values, MatrixFormat.csc);
}

/// Store the coefficients of two row sums, x + 3z and 2x. The y column is empty.
@safe unittest
{
    import highsd;

    auto a = csc([0, 2, 2, 3], [0, 1, 0], [1, 2, 3]);
    assert(a.starts[1] == a.starts[2]);
    assert(a.values[a.starts[2]] == 3);
}

/// Borrow a contiguous Mir coefficient vector, with D offsets and indices.
SparseMatrix csc(V)(return scope const(Index)[] starts, return scope const(Index)[] indices,
    return scope V values) @safe pure nothrow @nogc
    if (isMirVector!(V, const(double)))
{
    return csc(starts, indices, values.field);
}

/// Mix D slices and contiguous Mir vectors. Use `Index` for both index vectors
/// and `double` for coefficients. The same layout rules apply as for D arrays.
SparseMatrix csc(S, I, V)(return scope S starts, return scope I indices,
    return scope V values) @safe pure nothrow @nogc
    if ((isMirVector!(S, const(Index)) || isMirVector!(I, const(Index))) &&
        isVector!(S, const(Index)) && isVector!(I, const(Index)) && isVector!(V, const(double)))
{
    return csc(vectorData!(const(Index))(starts), vectorData!(const(Index))(indices),
        vectorData!(const(double))(values));
}

/// Describe a constraint matrix by row without copying or validating its arrays.
///
/// Params:
///     starts = Nondecreasing offsets of length one more than the row count.
///     indices = Zero-based column numbers, strictly increasing within each row.
///     values = Coefficients with the same length as `indices`.
/// Returns: A borrowed view. Both `validate` and `Solver.load` check its structure.
SparseMatrix csr(return scope const(Index)[] starts, return scope const(Index)[] indices,
    return scope const(double)[] values) @safe pure nothrow @nogc
{
    return SparseMatrix(starts, indices, values, MatrixFormat.csr);
}

/// Store the same two sums, x + 3z and 2x, by row. The first row skips y.
@safe unittest
{
    import highsd;

    auto a = csr([0, 2, 3], [0, 2, 0], [1, 3, 2]);
    assert(a.indices[a.starts[0] .. a.starts[1]] == [0, 2]);
    assert(a.values[a.starts[1]] == 2);
}

/// Borrow a contiguous Mir coefficient vector, with D offsets and indices.
SparseMatrix csr(V)(return scope const(Index)[] starts, return scope const(Index)[] indices,
    return scope V values) @safe pure nothrow @nogc
    if (isMirVector!(V, const(double)))
{
    return csr(starts, indices, values.field);
}

/// Mix D slices and contiguous Mir vectors. Use `Index` for both index vectors
/// and `double` for coefficients. The same layout rules apply as for D arrays.
SparseMatrix csr(S, I, V)(return scope S starts, return scope I indices,
    return scope V values) @safe pure nothrow @nogc
    if ((isMirVector!(S, const(Index)) || isMirVector!(I, const(Index))) &&
        isVector!(S, const(Index)) && isVector!(I, const(Index)) && isVector!(V, const(double)))
{
    return csr(vectorData!(const(Index))(starts), vectorData!(const(Index))(indices),
        vectorData!(const(double))(values));
}

/// The values a variable may take within its bounds. For a binary variable,
/// use `VariableType.integer` with lower bound zero and upper bound one.
enum VariableType : Index
{
    /// Allow any real value in the interval.
    continuous = c.kHighsVarTypeContinuous,
    /// Allow only integers in the interval.
    integer = c.kHighsVarTypeInteger
}

/// A linear program, optionally with integer variables.
///
/// The objective is the dot product of `cost` and the variable vector,
/// plus `offset`. Each matrix row gives a weighted sum of the variables.
/// Equal row bounds impose an equality. Use `-double.infinity` for a missing
/// lower bound and `double.infinity` for a missing upper bound.
///
/// For n variables and m constraints, supply n costs, n pairs of column
/// bounds and m pairs of row bounds. A model with only variable bounds
/// has two empty row slices and either n + 1 zero offsets (CSC) or
/// a single zero offset (CSR).
/// Set `sense` to `Sense.maximize` to maximize the objective.
struct LinearProgram
{
    /// One finite objective coefficient per variable. Its length sets the column count.
    const(double)[] cost;
    /// Lower bound for each variable.
    const(double)[] colLower;
    /// Upper bound for each variable, at least its lower bound.
    const(double)[] colUpper;
    /// Lower bound for each row sum. Its length sets the row count.
    const(double)[] rowLower;
    /// Upper bound for each row sum, at least its lower bound.
    const(double)[] rowUpper;
    /// Constraint coefficients grouped by column (`csc`) or row (`csr`).
    SparseMatrix matrix;
    /// Minimize by default.
    Sense sense = Sense.minimize;
    /// Finite constant added to the objective. Defaults to zero.
    double offset = 0;
    /// Leave empty for continuous variables, or supply one type per column.
    const(VariableType)[] integrality;

    package bool hasIntegers() const scope @safe pure nothrow @nogc
    {
        foreach (kind; integrality)
            if (kind == VariableType.integer) return true;
        return false;
    }
}

/// Maximize 2x + y with binary x, continuous y and x + y ≤ 1.5.
@safe unittest
{
    import highsd;
    import std.math : abs;

    auto model = LinearProgram(
        cost: [2, 1], colLower: [0, 0], colUpper: [1, 1],
        rowLower: [-double.infinity], rowUpper: [1.5],
        matrix: csc([0, 1, 2], [0, 0], [1, 1]),
        sense: Sense.maximize,
        integrality: [VariableType.integer, VariableType.continuous]
    );
    auto result = solve(model);
    assert(result.modelStatus == ModelStatus.optimal && result.hasPrimal);
    assert(abs(result.colValue[0] - 1) < 1e-8 && abs(result.colValue[1] - 0.5) < 1e-8);
    assert(!result.hasDual);
}

/// Build a `LinearProgram` from D slices, array literals and contiguous
/// Mir vectors in any combination. Supply doubles for costs and bounds
/// and `VariableType` for integrality. Integer literals such as `[0, 1]`
/// work alongside Mir vectors. Existing `int[]` arrays need conversion.
///
/// Keep the borrowed storage alive and unchanged through the load or
/// one-shot solve. For a model with only variable bounds, pass null row
/// bounds and a sparse matrix with no rows. The solver validates the
/// model when loading it. Use `validate` for a separate check.
LinearProgram linearProgram(return scope const(double)[] cost,
    return scope const(double)[] colLower, return scope const(double)[] colUpper,
    return scope const(double)[] rowLower, return scope const(double)[] rowUpper,
    return scope SparseMatrix matrix, Sense sense = Sense.minimize, double offset = 0,
    return scope const(VariableType)[] integrality = null) @safe pure nothrow @nogc
{
    return LinearProgram(cost, colLower, colUpper, rowLower, rowUpper,
        matrix, sense, offset, integrality);
}

/// Build the linear part of a quadratic model from borrowed D slices.
@safe pure nothrow @nogc unittest
{
    double[2] cost = [-4, -5], lower = [0, 0], upper = [5, 5];
    Index[3] starts = [0, 0, 0];
    auto lp = linearProgram(cost[], lower[], upper[], null, null, csc(starts[], null, null));
    assert(lp.cost is cost[] && lp.colUpper is upper[]);
    assert(lp.sense == Sense.minimize && lp.offset == 0 && lp.integrality is null);
}

// A fully generic factory infers int[] for [0, 1]. Give each combination
// of Mir inputs its own signature so D can type every other argument as
// const(double)[] at the call site. Each set bit selects one Mir vector.
// Integrality has its own element type and needs no additional combinations.
private enum linearVectors = ["cost", "colLower", "colUpper", "rowLower", "rowUpper"];

private string linearOverload(size_t mask)
{
    string types, inputs, guard;
    foreach (i, name; linearVectors)
    {
        string type = "const(double)[]";
        if (mask & (1 << i))
        {
            type = name ~ "T";
            types ~= type ~ ", ";
            guard ~= "isMirSlice!" ~ type ~ " && ";
        }
        inputs ~= "return scope " ~ type ~ " " ~ name ~ ", ";
    }
    return "auto linearProgram(" ~ types ~ "I)(" ~ inputs ~
        q{return scope SparseMatrix matrix, Sense sense = Sense.minimize,
          double offset = 0, return scope I integrality = mixin(is(I) ? "I.init" : "null")} ~
        ") @safe pure nothrow @nogc if (" ~ guard ~ "isVector!(I, const(VariableType))) " ~
        q{{
            return LinearProgram(modelData!"cost"(cost), modelData!"colLower"(colLower),
                modelData!"colUpper"(colUpper), modelData!"rowLower"(rowLower),
                modelData!"rowUpper"(rowUpper), matrix, sense, offset,
                vectorData!(const(VariableType))(integrality));
        }};
}

// Check the selected view here so an invalid Mir input produces one message
// naming the parameter instead of a list of candidate overloads.
private auto modelData(string name, V)(return scope V v) @safe pure nothrow @nogc
{
    static assert(isVector!(V, const(double)), name ~
        " must be a contiguous one-dimensional vector of doubles, got " ~ V.stringof);
    return vectorData!(const(double))(v);
}

static foreach (mask; 0 .. (1 << linearVectors.length))
    mixin(linearOverload(mask));

/// A continuous convex quadratic minimization problem.
///
/// HiGHS minimizes `0.5 * x'Qx + cost' x + offset`. To represent a term
/// such as x squared, put 2 on its diagonal. For a product of two different
/// variables, store the coefficient once below the diagonal. The caller
/// must ensure that Q is positive semidefinite.
struct QuadraticProgram
{
    /// Linear objective, bounds and constraints. Use continuous variables and minimization.
    LinearProgram linear;
    /// Lower triangle of Q in CSC format, with one row and column per variable.
    SparseMatrix hessian;
}

/// Minimize x² + xy + y² − 4x − 5y with nonnegative x and y.
/// The first column of Q stores the diagonal 2 and the cross term 1.
/// The second stores only the diagonal 2.
@safe unittest
{
    import highsd;
    import std.math : abs;

    auto linear = LinearProgram([-4, -5], [0, 0], [double.infinity, double.infinity],
        null, null, csc([0, 0, 0], null, null));
    auto qp = QuadraticProgram(linear, csc([0, 2, 3], [0, 1, 1], [2, 1, 2]));
    auto result = solve(qp);
    assert(result.modelStatus == ModelStatus.optimal && result.hasPrimal);
    assert(abs(result.colValue[0] - 1) < 1e-6 && abs(result.colValue[1] - 2) < 1e-6);
    assert(abs(result.objective + 7) < 1e-7);
}

/// Combine a continuous linear model and the lower triangle of a convex
/// Hessian in CSC format. The returned `QuadraticProgram` borrows both inputs.
QuadraticProgram quadraticProgram(return scope LinearProgram linear,
    return scope SparseMatrix hessian) @safe pure nothrow @nogc
{
    return QuadraticProgram(linear, hessian);
}

package bool validBounds(double lo, double hi) @safe pure nothrow @nogc
{
    return lo <= hi && lo < double.infinity && hi > -double.infinity;
}

// Leave room for a terminal offset and combined row/column indices. Guard
// byte counts separately, even when HighsInt is as wide as size_t.
private bool fits(size_t n) @safe pure nothrow @nogc
{
    return n < Index.max && n < size_t.max / double.sizeof;
}

// An edit may insert an entry. Reserve room before HiGHS increments
// its signed count or resizes either of the native arrays.
package bool canAddEntry(Index count) @safe pure nothrow @nogc
{
    return count >= 0 && count < size_t.max && fits(cast(size_t) count + 1);
}

package bool aligned(T)(scope T[] data) @trusted pure nothrow @nogc
{
    return !data.length || cast(size_t) data.ptr % T.alignof == 0;
}

private Status checkMatrix(scope const SparseMatrix a, size_t cols, size_t rows, bool hessian = false)
    @safe pure nothrow @nogc
{
    if (a.format != MatrixFormat.csc && a.format != MatrixFormat.csr)
        return invalid("Unknown sparse matrix format");
    const byRow = a.format == MatrixFormat.csr;
    if (hessian && byRow) return invalid("Expected a CSC Hessian");
    const groups = byRow ? rows : cols;
    const indexLimit = byRow ? cols : rows;
    const nz = a.indices.length;
    if (!fits(nz) || a.values.length != nz || a.starts.length != groups + 1)
        return invalid("Inconsistent sparse matrix lengths");
    // HiGHS inserts missing diagonal entries in a triangular Hessian.
    if (hessian && !fits(nz + cols)) return invalid("Hessian size overflow");
    if (!aligned(a.starts) || !aligned(a.indices) || !aligned(a.values))
        return invalid("Unaligned sparse matrix array");
    if (a.starts[0] != 0 || a.starts[$ - 1] != nz)
        return invalid("Invalid first or terminal sparse matrix offset");
    foreach (j; 0 .. groups)
    {
        const begin = a.starts[j];
        const end = a.starts[j + 1];
        if (end < begin || end > nz) return invalid("Invalid sparse matrix offsets");
        Index previous = -1;
        foreach (k; begin .. end)
        {
            const index = a.indices[k];
            if (index <= previous || index >= indexLimit)
                return invalid(byRow ? "CSR column indices must be in range, sorted and unique"
                                     : "CSC row indices must be in range, sorted and unique");
            if (!isFinite(a.values[k])) return invalid("Nonfinite matrix entry");
            if (hessian && (index < j || (index == j && a.values[k] < 0)))
                return invalid("Expected lower triangle and nonnegative Hessian diagonal");
            previous = index;
        }
    }
    return success;
}

/// Check dimensions, bounds, coefficients, variable types and sparse storage.
///
/// Returns: A successful status or `Code.invalidArgument` with a reason.
/// This check does not call HiGHS or determine feasibility.
Status validate(scope const LinearProgram model) @safe pure nothrow @nogc
{
    const n = model.cost.length;
    const m = model.rowLower.length;
    if (!fits(n) || !fits(m) || !fits(n + m))
        return invalid("Model dimensions overflow");
    if (model.colLower.length != n || model.colUpper.length != n || model.rowUpper.length != m)
        return invalid("Inconsistent bound lengths");
    if (!aligned(model.cost) || !aligned(model.colLower) || !aligned(model.colUpper) ||
        !aligned(model.rowLower) || !aligned(model.rowUpper))
        return invalid("Unaligned model array");
    if (model.sense != Sense.minimize && model.sense != Sense.maximize)
        return invalid("Invalid objective sense");
    if (!isFinite(model.offset)) return invalid("Nonfinite objective offset");
    if (model.integrality.length)
    {
        if (model.integrality.length != n || !aligned(model.integrality))
            return invalid("Expected one variable type per column");
        foreach (kind; model.integrality)
            if (kind != VariableType.continuous && kind != VariableType.integer)
                return invalid("Unknown variable type");
    }
    foreach (j, cost; model.cost)
    {
        if (!isFinite(cost)) return invalid("Nonfinite objective coefficient");
        if (!validBounds(model.colLower[j], model.colUpper[j]))
            return invalid("Invalid column bounds");
    }
    foreach (i, lo; model.rowLower)
        if (!validBounds(lo, model.rowUpper[i])) return invalid("Invalid row bounds");
    return checkMatrix(model.matrix, n, m);
}

/// Validate the linear part and the lower triangle of the Hessian.
///
/// Returns: A successful status or `Code.invalidArgument` with a reason.
/// Negative diagonal entries fail this check. It does not factor Q or prove convexity.
Status validate(scope const QuadraticProgram model) @safe pure nothrow @nogc
{
    auto status = validate(model.linear);
    if (!status.ok) return status;
    if (model.linear.hasIntegers || model.linear.sense != Sense.minimize)
        return invalid("Quadratic models require continuous minimization");
    const n = model.linear.cost.length;
    return checkMatrix(model.hessian, n, n, true);
}

@safe pure nothrow @nogc unittest
{
    assert(!fits(Index.max));
    assert(canAddEntry(0) && !canAddEntry(-1));
    assert(!canAddEntry(Index.max) && !canAddEntry(Index.max - 1));
    static if (Index.sizeof < size_t.sizeof) assert(canAddEntry(Index.max - 2));
    assert(!fits(size_t.max / double.sizeof));
    static if (Index.sizeof < size_t.sizeof) assert(fits(Index.max - 1));
    assert(!validBounds(double.nan, 1));
    assert(!validBounds(1, double.nan));
    assert(!validBounds(double.infinity, double.infinity));
    assert(!validBounds(-double.infinity, -double.infinity));
}

@safe unittest
{
    auto lp = LinearProgram([1, 2], [0, 0], [3, 4], [1, 0], [1, 3],
        csc([0, 0, 2], [0, 1], [1, 1]));
    assert(lp.validate.ok);
    foreach (bad; [
        csc([0, 2], [0, 1], [1, 1]),
        csc([1, 1, 2], [0, 1], [1, 1]),
        csc([0, 3, 2], [0, 1], [1, 1]),
        csc([0, -1, 2], [0, 1], [1, 1]),
        csc([0, 1, 1], [0, 1], [1, 1]),
        csc([0, 0, 2], [1, 0], [1, 1]),
        csc([0, 0, 2], [0, 0], [1, 1]),
        csc([0, 1, 2], [0, 2], [1, 1]),
        csc([0, 1, 2], [-1, 0], [1, 1]),
        csc([0, 1, 2], [0, 1], [1]),
        csc([0, 1, 2], [0, 1], [1, double.nan])])
    {
        lp.matrix = bad;
        assert(lp.validate.code == Code.invalidArgument);
        // This square model has identical storage rules in both orientations.
        lp.matrix.format = MatrixFormat.csr;
        assert(lp.validate.code == Code.invalidArgument);
    }
    lp.matrix = csc([0, 0, 0], null, null);
    assert(lp.validate.ok);
    lp.colLower = [0, 5];
    assert(!lp.validate.ok);
}

@safe pure nothrow @nogc unittest
{
    Index[3] starts = [0, 2, 2];
    Index[2] columns = [0, 2];
    double[2] entries = [1, 3];
    auto a = csr(starts[], columns[], entries[]);
    assert(a.format == MatrixFormat.csr && a.values is entries[]);
    assert(checkMatrix(a, 3, 2).ok);
    assert(!checkMatrix(a, 2, 3).ok);
    assert(!checkMatrix(a, 2, 2).ok);
    assert(!checkMatrix(a, 3, 2, true).ok);
    a.format = cast(MatrixFormat) 99;
    assert(!checkMatrix(a, 3, 2).ok);
}
