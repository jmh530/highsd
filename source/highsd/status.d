/// Handle errors with a status code or an exception.
///
/// A checked operation returns $(LINK2 #Status, Status) for an action
/// such as loading a model or $(LINK2 #Checked, Checked!T) when it also
/// produces a value. Inspect `status.ok` before reading that value.
/// The corresponding convenience operation throws `HighsException` on
/// failure. Both forms report mathematical outcomes such as infeasibility
/// in the solve result.
///
/// See_Also: $(LINK2 package.html, Getting started) · $(LINK2 result.html, Results and buffers)
module highsd.status;

import core.attribute : mustuse;

/// Outcome of a wrapper operation, independent of the optimization outcome.
enum Code
{
    /// No operation has completed, or ownership has already been transferred.
    uninitialized,
    /// The operation completed without a warning.
    success,
    /// The operation completed with a warning. Check the result for a stopping reason.
    warning,
    /// An argument, model or output buffer failed validation.
    invalidArgument,
    /// The solver is closed, was moved from or needs a model.
    invalidState,
    /// The loaded library differs from the headers in version or integer width.
    incompatibleLibrary,
    /// A HiGHS operation failed or required solution information was unavailable.
    nativeError
}

/// Outcome of a checked operation, with a short explanation when available.
///
/// A default-constructed status has code `Code.uninitialized`.
/// Inspect `code` if you need to distinguish a warning from success.
@mustuse struct Status
{
    /// Outcome of this operation.
    Code code;
    /// Reason for rejection or name of the native operation. May be empty.
    string detail;

    /// True for `Code.success` and `Code.warning` only.
    @property bool ok() const @safe pure nothrow @nogc
    {
        return code == Code.success || code == Code.warning;
    }

    /// Return normally for success or a warning.
    ///
    /// Throws: `HighsException` for any other code, including `Code.uninitialized`.
    void orThrow() const @safe
    {
        if (!ok) throw new HighsException(this);
    }
}

/// Thrown by the convenience API when a checked operation fails.
class HighsException : Exception
{
    /// The same status that the checked operation returned.
    immutable Status status;

    private this(Status status) @safe
    {
        super(status.detail.length ? status.detail : "Uninitialized highsd result");
        this.status = status;
    }
}

/// An operation's status and its output of type `T`.
///
/// Check `result.status.ok` before using `result.value`. Alternatively,
/// call `result.orThrow()` to get the value or raise an exception.
/// A default-initialized result has status `Code.uninitialized`.
/// A warning counts as success in both forms. Inspect `result.status.detail`
/// for the operation that produced it.
@mustuse struct Checked(T)
{
    /// Indicates whether the operation produced a usable value.
    Status status;
    /// The output. Use it only when `status.ok` is true.
    T value;

    /// Unwrap the result, accepting a warning.
    ///
    /// For a solver, this transfers ownership and resets the status to
    /// `Code.uninitialized`. A second call then throws. Copying a solve
    /// result shares its arrays with the original.
    ///
    /// Returns: The value produced by the operation.
    /// Throws: `HighsException` if `status.ok` is false.
    T orThrow()
    {
        import std.traits : isCopyable;
        status.orThrow();
        static if (isCopyable!T) return value;
        else
        {
            import core.lifetime : move;
            status = Status.init;
            return move(value);
        }
    }
}

/// Take ownership of a solver once and handle a rejected option without throwing.
@safe unittest
{
    import highsd;

    auto created = Solver.tryCreate();
    assert(created.status.ok);
    auto solver = created.orThrow();
    assert(solver.isOpen && !created.value.isOpen);
    auto status = solver.trySetPresolve("invalid");
    assert(!status.ok && status.code == Code.invalidArgument);
}

package enum success = Status(Code.success);

package Status invalid(string reason) @safe pure nothrow @nogc
{
    return Status(Code.invalidArgument, reason);
}

package Status nativeStatus(long code, string operation) @safe pure nothrow @nogc
{
    import c = highsd.raw;
    if (code == c.kHighsStatusOk) return success;
    if (code == c.kHighsStatusWarning) return Status(Code.warning, operation);
    return Status(Code.nativeError, operation);
}

@safe unittest
{
    import std.exception : assertThrown;
    Checked!int empty;
    assert(!empty.status.ok);
    assertThrown!HighsException(empty.orThrow());
    static assert(!__traits(compiles, { invalid("test"); }));
    static assert(!__traits(compiles, { Checked!int f() { return Checked!int.init; } f(); }));
    assert(Checked!int(Status(Code.warning), 42).orThrow() == 42);
}
