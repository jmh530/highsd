/// Direct access to the installed HiGHS C API through ImportC.
///
/// Use a qualified import such as `import c = highsd.raw;` to keep the
/// C names separate. Callers manage handle lifetime, check native return
/// codes and supply correctly sized buffers. Match the headers to the loaded
/// library, including the width of `HighsInt`.
///
/// For a handle created by `Highs_create`, arrange exactly one call to
/// `Highs_destroy`. The high-level `Solver` manages its own handle.
///
/// See_Also: $(LINK2 package.html, Getting started) ·
/// $(LINK2 https://ergo-code.github.io/HiGHS/dev/interfaces/c_api/, HiGHS C API reference)
module highsd.raw;

public import highs_c_api;

/// Check the integer width on a raw handle.
unittest
{
    import c = highsd.raw;
    auto handle = c.Highs_create();
    assert(handle !is null);
    scope(exit) c.Highs_destroy(handle);
    assert(c.Highs_getSizeofHighsInt(handle) == c.HighsInt.sizeof);
}
