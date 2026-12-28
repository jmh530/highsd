/// Compare the same sequence of bound changes, including all four result vectors.
module app;

import highsd;
import core.memory : GC;
import std.datetime.stopwatch : StopWatch;
import std.exception : enforce;
import std.math : abs;
import std.stdio : writefln;

private void measure(bool into)(ref Solver solver, size_t repeats)
{
    double[2] x, reduced;
    double[3] ax, prices;
    auto buffers = SolveBuffers(x[], ax[], reduced[], prices[]);
    StopWatch clock;
    const before = GC.allocatedInCurrentThread();
    clock.start();
    foreach (i; 0 .. repeats)
    {
        const limit = i % 2 ? double.infinity : 2.0;
        enforce(solver.tryChangeColBounds(1, 1, limit).ok, "Bound change failed");
        static if (into)
        {
            auto result = solver.trySolveInto(buffers);
            auto data = buffers;
            auto info = result.value;
        }
        else
        {
            auto result = solver.trySolve();
            auto data = result.value;
            auto info = result.value.info;
        }
        enforce(result.status.ok && info.modelStatus == ModelStatus.optimal && info.hasDual,
            "Missing solution");
        const a = i % 2 ? 0.5 : 1.0;
        const b = i % 2 ? 2.25 : 2.0;
        const price = i % 2 ? 0.25 : 1.0;
        enforce(abs(info.objective - (a + b + 3)) < 1e-8 &&
            abs(data.colValue[0] - a) < 1e-8 && abs(data.colValue[1] - b) < 1e-8 &&
            abs(data.rowValue[0] - b) < 1e-8 && abs(data.rowValue[1] - 5) < 1e-8 &&
            abs(data.rowValue[2] - (3*a + 2*b)) < 1e-8 &&
            abs(data.colDual[0]) < 1e-8 && abs(data.colDual[1] - (i % 2 ? 0 : -1)) < 1e-8 &&
            abs(data.rowDual[0]) < 1e-8 && abs(data.rowDual[1] - price) < 1e-8 &&
            abs(data.rowDual[2] - (i % 2 ? 0.25 : 0)) < 1e-8, "Wrong repeated solution");
    }
    clock.stop();
    const bytes = GC.allocatedInCurrentThread() - before;
    if (repeats > 2)
        writefln("%s: %d solves, %.2f us/solve, %.1f D GC bytes/solve",
            into ? "caller" : "owned", repeats, clock.peek.total!"nsecs" / 1000.0 / repeats,
            cast(double) bytes / repeats);
    static if (into) enforce(bytes == 0, "Unexpected D GC allocation in caller path");
}

void main()
{
    auto lp = LinearProgram([1, 1], [0, 1], [4, double.infinity],
        [-double.infinity, 5, 6], [7, 15, double.infinity],
        csc([0, 2, 5], [1, 2, 0, 1, 2], [1, 3, 1, 2, 2]), offset: 3);
    auto solver = Solver.create();
    solver.load(lp);
    measure!false(solver, 2);
    measure!true(solver, 2);
    measure!false(solver, 1000);
    measure!true(solver, 1000);
    measure!true(solver, 1000);
    measure!false(solver, 1000);
}
