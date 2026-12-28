/// Checked operations and their throwing counterparts.
module highsd.status;

import core.attribute : mustuse;

/// Outcome of a wrapper operation, independent of the optimization outcome.
enum Code
{
    uninitialized, success, warning, invalidArgument, invalidState,
    incompatibleLibrary, nativeError
}

/// Inspect ok before using any output. Warnings count as successful operations.
@mustuse struct Status
{
    Code code;
    /// Name of the native operation or reason for a validation failure.
    string detail;

    @property bool ok() const @safe pure nothrow @nogc
    {
        return code == Code.success || code == Code.warning;
    }

    /// Throw HighsException on failure, including uninitialized status.
    void orThrow() const @safe
    {
        if (!ok) throw new HighsException(this);
    }
}

/// Thrown by the convenience API when a checked operation fails.
class HighsException : Exception
{
    immutable Status status;

    private this(Status status) @safe
    {
        super(status.detail.length ? status.detail : "Uninitialized highsd result");
        this.status = status;
    }
}

/// A checked output. The value is usable only when status.ok.
@mustuse struct Checked(T)
{
    Status status;
    T value;

    /// Transfer a move-only value once. Copyable values share any array storage.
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
