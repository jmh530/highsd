/// D interface to the native HiGHS optimizer.
module highsd;

import c = highsd.raw;
public import highsd.status;
public import highsd.solver;
public import highsd.model;
public import highsd.result;

/// Signed index type selected by the installed HConfig.h.
alias Index = c.HighsInt;

unittest
{
    static assert(Index.min < 0 && (Index.sizeof == 4 || Index.sizeof == 8));
    auto handle = c.Highs_create();
    assert(handle !is null);
    scope(exit) c.Highs_destroy(handle);
    assert(c.Highs_getSizeofHighsInt(handle) == Index.sizeof);
}
