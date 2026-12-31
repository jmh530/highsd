/// Measure edits separately from solving. Verify the final objective after timing.
module app;

import highsd;
import core.memory : GC;
import std.datetime.stopwatch : StopWatch;
import std.exception : enforce;
import std.stdio : writefln;

private enum Method { scalar, range, indexed, reload }
private enum n = 1_024, first = 32, count = 448;

private void measure(Method method)
{
    // Fix x[j] = j + 1 so the objective depends on which columns changed.
    Index[n + 1] starts;
    Index[n] rows;
    double[n] cost = 1, lower = 0, upper = n, rhs, entries = 1;
    foreach (j; 0 .. n)
    {
        starts[j] = rows[j] = j;
        rhs[j] = j + 1;
    }
    starts[n] = n;
    Index[count] selected;
    double[count] two = 2, three = 3;
    double weight = 0;
    foreach (j; 0 .. count)
    {
        selected[j] = first + 2 * j;
        weight += rhs[method == Method.indexed ? selected[j] : first + j];
    }
    auto lp = LinearProgram(cost[], lower[], upper[], rhs[], rhs[],
        csc(starts[], rows[], entries[]));
    auto solver = Solver.create();
    solver.load(lp);

    foreach (repeats; [3, 200])
    {
        StopWatch clock;
        auto before = GC.allocatedInCurrentThread();
        clock.start();
        foreach (i; 0 .. repeats)
        {
            auto prices = i % 2 ? three[] : two[];
            final switch (method)
            {
                case Method.scalar:
                    foreach (j, price; prices)
                        enforce(solver.tryChangeColCost(first + j, price).ok, "Single edit failed");
                    break;
                case Method.range:
                    enforce(solver.tryChangeColCosts(first, prices).ok, "Range edit failed");
                    break;
                case Method.indexed:
                    enforce(solver.tryChangeColCosts(selected[], prices).ok, "Indexed edit failed");
                    break;
                case Method.reload:
                    cost[first .. first + count] = prices;
                    enforce(solver.tryLoad(lp).ok, "Reload failed");
                    break;
            }
        }
        clock.stop();
        auto bytes = GC.allocatedInCurrentThread() - before;
        enforce(bytes == 0, "Unexpected D GC allocation during model updates");
        auto result = solver.solveInto(SolveBuffers.init);
        double expected = n * (n + 1) / 2 + (repeats % 2 ? 1 : 2) * weight;
        enforce(result.modelStatus == ModelStatus.optimal && result.hasPrimal &&
            result.objective == expected, "Wrong objective after updates");
        if (repeats == 200)
            writefln("%s: %d batches of %d costs, %.2f us/batch, %d D GC bytes",
                method, repeats, count, clock.peek.total!"nsecs" / 1000.0 / repeats, bytes);
    }
}

void main()
{
    foreach (method; [Method.scalar, Method.range, Method.indexed, Method.reload])
        measure(method);
}
