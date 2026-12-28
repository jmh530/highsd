module app;

import highsd;
import c = highsd.raw;
import std.exception : enforce;
import std.stdio : writeln;
import std.math : abs;

private void checkLp() @safe
{
    auto lp = LinearProgram([1], [0], [4], [2], [2], csc([0, 1], [0], [1]));
    auto result = solve(lp);
    enforce(result.modelStatus == ModelStatus.optimal && result.hasPrimal &&
        abs(result.objective - 2) < 1e-8, "Equality LP failed");
    lp.matrix = csc([0, 2], [0], [1]);
    enforce(trySolve(lp).status.code == Code.invalidArgument, "Bad terminal offset accepted");
    try
    {
        cast(void) solve(lp);
        throw new Exception("Expected validation exception");
    }
    catch (HighsException e)
    {
        enforce(e.status.code == Code.invalidArgument, "Inconsistent checked and throwing APIs");
    }
}

void main()
{
    checkLp();
    static assert(is(Index == c.HighsInt));
    static assert(!__traits(compiles, Solver(cast(void*) 1)));
    static assert(!__traits(compiles, () @safe { Solver s; auto state = s.tupleof[0]; }));
    static assert(!__traits(compiles, () @safe { Solver s; s.tupleof[1] = null; }));
    static assert(!__traits(compiles, () @safe { Solver s; s.tupleof[0].cols = 0; }));
    static assert(!__traits(compiles, () @safe { Solver a, b; b = a; }));
    static assert(!__traits(compiles, { Solver.tryCreate(); }));
    auto owned = Solver.create();
    enforce(owned.isOpen, "Missing solver");
    owned.close();
    enforce(!owned.isOpen, "Failed to close solver");
    static assert(__traits(compiles, &c.Highs_qpCall));
    auto handle = c.Highs_create();
    enforce(handle !is null, "Highs_create failed");
    scope(exit) c.Highs_destroy(handle);
    enforce(c.Highs_getSizeofHighsInt(handle) == Index.sizeof, "HighsInt mismatch");
    enforce(c.Highs_versionMajor() == c.HIGHS_VERSION_MAJOR &&
        c.Highs_versionMinor() == c.HIGHS_VERSION_MINOR &&
        c.Highs_versionPatch() == c.HIGHS_VERSION_PATCH, "HiGHS version mismatch");
    writeln("HiGHS ", c.Highs_versionMajor(), ".", c.Highs_versionMinor(),
        ".", c.Highs_versionPatch(), " / ", Index.sizeof * 8, "-bit HighsInt");
}
