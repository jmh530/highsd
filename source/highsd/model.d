/// Borrowed input for numerical optimization.
module highsd.model;

import highsd : Index;
import highsd.status;
import c = highsd.raw;
import std.math : isFinite;

/// Objective sense. The default is minimization.
enum Sense : Index
{
    minimize = c.kHighsObjSenseMinimize,
    maximize = c.kHighsObjSenseMaximize
}

/// Zero-based compressed columns. Entries within a column must be strictly
/// increasing by row. Repeated starts represent empty columns.
struct Csc
{
    const(Index)[] starts;
    const(Index)[] indices;
    const(double)[] values;
}

/// Borrow all three arrays without conversion. Validation happens at load time.
Csc csc(return scope const(Index)[] starts, return scope const(Index)[] indices,
    return scope const(double)[] values) @safe pure nothrow @nogc
{
    return Csc(starts, indices, values);
}

/// Native integrality. A binary variable is an integer with bounds [0, 1].
enum VariableType : Index
{
    continuous = c.kHighsVarTypeContinuous,
    integer = c.kHighsVarTypeInteger
}

/// Optimize cost' x + offset subject to column bounds and rowLower <= A x <= rowUpper.
/// Storage must remain alive and unchanged until load or the one-shot call returns.
struct LinearProgram
{
    const(double)[] cost;
    const(double)[] colLower;
    const(double)[] colUpper;
    const(double)[] rowLower;
    const(double)[] rowUpper;
    Csc matrix;
    Sense sense = Sense.minimize;
    double offset = 0;
    /// Empty for LP, otherwise one type per column.
    const(VariableType)[] integrality;

    package bool hasIntegers() const scope @safe pure nothrow @nogc
    {
        foreach (kind; integrality)
            if (kind == VariableType.integer) return true;
        return false;
    }
}

/// Minimize 0.5 * x'Qx + cost' x + offset. Supply only the lower triangle
/// of a symmetric positive semidefinite Q. Convexity is the caller's contract.
struct QuadraticProgram
{
    LinearProgram linear;
    Csc hessian;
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

package bool aligned(T)(scope T[] data) @trusted pure nothrow @nogc
{
    return !data.length || cast(size_t) data.ptr % T.alignof == 0;
}

private Status checkMatrix(scope const Csc a, size_t cols, size_t rows, bool hessian = false)
    @safe pure nothrow @nogc
{
    const nz = a.indices.length;
    if (!fits(nz) || a.values.length != nz || a.starts.length != cols + 1)
        return invalid("Inconsistent CSC lengths");
    // HiGHS inserts missing diagonal entries in a triangular Hessian.
    if (hessian && !fits(nz + cols)) return invalid("Hessian size overflow");
    if (!aligned(a.starts) || !aligned(a.indices) || !aligned(a.values))
        return invalid("Unaligned CSC array");
    if (a.starts[0] != 0 || a.starts[$ - 1] != nz)
        return invalid("Invalid first or terminal CSC offset");
    foreach (j; 0 .. cols)
    {
        const begin = a.starts[j];
        const end = a.starts[j + 1];
        if (end < begin || end > nz) return invalid("Invalid CSC offsets");
        Index previous = -1;
        foreach (k; begin .. end)
        {
            const row = a.indices[k];
            if (row <= previous || row >= rows)
                return invalid("CSC row indices must be in range, sorted and unique");
            if (!isFinite(a.values[k])) return invalid("Nonfinite matrix entry");
            if (hessian && (row < j || (row == j && a.values[k] < 0)))
                return invalid("Expected lower triangle and nonnegative Hessian diagonal");
            previous = row;
        }
    }
    return success;
}

/// Validate the entire borrowed descriptor without calling HiGHS.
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

/// Check dimensions, triangular form and diagonal signs without factoring Q.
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
    }
    lp.matrix = csc([0, 0, 0], null, null);
    assert(lp.validate.ok);
    lp.colLower = [0, 5];
    assert(!lp.validate.ok);
}
