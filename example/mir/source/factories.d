/// Test the public calls independently of the overload generator in highsd.model.
module factories;

version (unittest):

import highsd;
import mir.ndslice.slice : sliced;

@safe unittest
{
    double[1] cost = [1], lo = [2], hi = [3], left = [4], right = [5];
    VariableType[1] kinds = [VariableType.integer];
    auto a = csc([0, 1], [0], [2]);

    // All 32 placements of Mir costs and bounds, with each integrality form.
    static foreach (mask; 0 .. 32)
    {{
        enum args = "rowUpper: " ~ (mask & 16 ? "right[].sliced" : "[5]") ~
            ", cost: " ~ (mask & 1 ? "cost[].sliced" : "[1]") ~
            ", matrix: a, colLower: " ~ (mask & 2 ? "lo[].sliced" : "[2]") ~
            ", rowLower: " ~ (mask & 8 ? "left[].sliced" : "[4]") ~
            ", colUpper: " ~ (mask & 4 ? "hi[].sliced" : "[3]");
        auto expected = LinearProgram(cost[], lo[], hi[], left[], right[], a);
        auto lp = mixin("linearProgram(" ~ args ~ ")");
        assert(lp == expected);
        static foreach (i; 0 .. 5)
            static if (mask & (1 << i))
                assert(lp.tupleof[i] is expected.tupleof[i]);

        assert(mixin("linearProgram(integrality: [], " ~ args ~ ")") == expected);
        assert(mixin("linearProgram(" ~ args ~ ", integrality: null)") == expected);
        expected.integrality = kinds[];
        assert(mixin("linearProgram(integrality: [VariableType.integer], " ~ args ~ ")") == expected);
        assert(mixin("linearProgram(" ~ args ~ ", integrality: kinds[])") == expected);
        auto mip = mixin("linearProgram(integrality: kinds[].sliced, offset: 7, " ~
            args ~ ", sense: Sense.maximize)");
        expected.sense = Sense.maximize;
        expected.offset = 7;
        assert(mip == expected && mip.integrality is kinds[]);
    }}

    void[] untyped;
    static assert(!__traits(compiles, linearProgram(cost[].sliced, [2], [3], [4], [5],
        a, integrality: untyped)));
}

@safe unittest
{
    Index[3] starts = [0, 1, 2];
    Index[2] indices = [1, 0];
    double[2] values = [2, 3];
    int[] stored = [1, 0];
    static if (Index.sizeof != int.sizeof)
        static assert(!__traits(compiles, csr(starts[].sliced, stored, [2, 3])));
    static assert(!__traits(compiles, csc(starts[].sliced, [1, 0], stored)));

    static foreach (mask; 0 .. 8)
    {{
        enum args = "(indices: " ~ (mask & 2 ? "indices[].sliced" : "[1, 0]") ~
            ", values: " ~ (mask & 4 ? "values[].sliced" : "[2, 3]") ~
            ", starts: " ~ (mask & 1 ? "starts[].sliced" : "[0, 1, 2]") ~ ")";
        static foreach (name; ["csc", "csr"])
        {{
            auto a = mixin(name ~ args);
            auto expected = SparseMatrix(starts[], indices[], values[], mixin("MatrixFormat." ~ name));
            assert(a == expected);
            static foreach (i; 0 .. 3)
                static if (mask & (1 << i))
                    assert(a.tupleof[i] is expected.tupleof[i]);
        }}
    }}
}

// Test each ordered subset, including the empty call. Each selected
// argument can independently be a D slice or a Mir view.
private void checkBuffers(string args = "", uint used = 0)(ref double[1][4] data) @safe @nogc
{
    auto buffers = mixin("solveBuffers(" ~ args ~ ")");
    foreach (i, actual; buffers.tupleof)
        assert(actual is (used & (1 << i) ? data[i][] : null), args);

    static foreach (i, name; ["colValue", "rowValue", "colDual", "rowDual"])
        static if (!(used & (1 << i)))
            static foreach (suffix; ["", ".sliced"])
                checkBuffers!(args ~ (args.length ? ", " : "") ~ name ~
                    ": data[" ~ cast(char) ('0' + i) ~ "][]" ~ suffix, used | (1 << i))(data);
}

@safe @nogc unittest
{
    double[1][4] data;
    checkBuffers(data);
}
