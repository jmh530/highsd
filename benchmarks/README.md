# Repeated solves

The [benchmark](repeated/source/app.d) measures the cost of changing a
bound, solving a small LP and checking the resulting vectors. It compares
two ways to retrieve the same information from one open solver.

| Output | Call | Storage |
| --- | --- | --- |
| `owned` | `solver.trySolve()` | A new snapshot with four D arrays per solve. |
| `caller` | `solver.trySolveInto(buffers)` | Four stack arrays reused within each batch. |

## Reproduce

Follow [native setup](../docs/native.md). Use a release build of HiGHS
without sanitizers. From the checkout, run each compiler separately in
the shell that selects the matching headers and library.

```sh
dub run --root=benchmarks/repeated --build=release --compiler=dmd --skip-registry=all --force
dub run --root=benchmarks/repeated --build=release --compiler=ldc2 --skip-registry=all --force
```

For a timing comparison, repeat each command five times on an otherwise
idle machine. Record the OS, compiler, HiGHS version and index width.
Take the median of the ten batch times for each method and compiler.
Compilation and process startup are outside the timed region.

## Interpret the output

The solver loads the [first LP](../README.md#a-first-solve) once. Each
batch alternates the upper bound of y between 2 and infinity. The expected
minimum alternates between 6 and 5.75. Every iteration checks the objective,
variable values, row activities, reduced costs and row duals.

After two warm-up solves per method, the benchmark measures batches of
1,000 solves in the order `owned`, `caller`, `caller`, `owned`. Each line
gives the mean microseconds per solve and D GC bytes per solve for one
batch. The timer includes validation, the bound change, optimization,
extraction and result checks. Model construction and loading occur before
timing starts.

`GC.allocatedInCurrentThread` measures allocations on the calling D thread.
In the 0.1.0 checks with DMD 2.114.0 and LDC 1.43.0, the caller path used
zero D GC bytes per solve and the snapshot used 128. The benchmark fails
if the caller path allocates D GC memory. Snapshot costs can vary with the
D runtime and vector sizes. HiGHS allocates native memory outside this
counter. Timing on this two-variable LP tells you little about the cost
of solving larger models.

## Updating a loaded model

Run the [update benchmark](updates/source/app.d) to measure the time spent
changing costs before a solve.

```sh
dub run --root=benchmarks/updates --build=release --compiler=dmd --skip-registry=all
dub run --root=benchmarks/updates --build=release --compiler=ldc2 --skip-registry=all
```

The model has 1,024 variables and a diagonal constraint matrix. Each
batch sets 448 costs to either 2 or 3, alternating between batches.
The `scalar` and `range` methods edit the same consecutive columns with
448 calls or one call respectively. The `indexed` method edits every
other column in one call. The `reload` method copies the consecutive
costs into the input array and loads the entire model again.

Each method runs three warm-up batches and then 200 timed batches.
The timer includes validation and model updates. The benchmark solves
after each group of batches to verify the objective outside the timed
region. It fails on any D GC allocation during the edits. Native
allocations are outside the D GC counter. Timings are descriptive and
depend on the model, batch size and machine.
