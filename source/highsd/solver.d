/// Exclusive ownership of a HiGHS instance.
module highsd.solver;

import c = highsd.raw;
import highsd : Index;
import highsd.status;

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
