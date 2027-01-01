/// Compile-only regression checks for the caller's DIP1000 configuration.
module lifetimes;

version (HighsdCheckLifetimes)
@safe unittest
{
    import highsd;
    import mir.ndslice.slice : sliced;

    // Each positive call uses the same types as the corresponding escape
    // below. The negative checks must fail because of the return lifetime.
    double[1] local;
    Index[2] starts = [0, 0];
    auto matrix = csr(starts[].sliced, null, null);
    auto lp = linearProgram(local[], null, null, null, null, matrix);
    auto mir = linearProgram(local[].sliced, null, null, null, null, matrix);
    auto qp = quadraticProgram(lp, matrix);
    auto x = solveBuffers(colValue: local[]);
    auto y = solveBuffers(rowDual: local[].sliced);

    static assert(!__traits(compiles, () @safe {
        double[1] a;
        return solveBuffers(colValue: a[]);
    }));
    static assert(!__traits(compiles, () @safe {
        double[1] a;
        return solveBuffers(rowDual: a[].sliced);
    }));
    static assert(!__traits(compiles, () @safe {
        Index[2] offsets = [0, 0];
        return csr(offsets[].sliced, null, null);
    }));
    static assert(!__traits(compiles, () @safe {
        double[1] a;
        return linearProgram(a[], null, null, null, null, SparseMatrix.init);
    }));
    static assert(!__traits(compiles, () @safe {
        double[1] a;
        return linearProgram(a[].sliced, null, null, null, null, SparseMatrix.init);
    }));
    static assert(!__traits(compiles, () @safe {
        double[1] a;
        auto model = linearProgram(a[], null, null, null, null, SparseMatrix.init);
        return quadraticProgram(model, SparseMatrix.init);
    }));
}
