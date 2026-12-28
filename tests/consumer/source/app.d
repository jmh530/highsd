module app;

import highsd;
import c = highsd.raw;
import std.exception : enforce;
import std.stdio : writeln;

void main()
{
    static assert(is(Index == c.HighsInt));
    static assert(!__traits(compiles, Solver(cast(void*) 1)));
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
