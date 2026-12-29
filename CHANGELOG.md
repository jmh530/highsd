# Changelog

## 0.1.0 (2026-12-29)

The first version of highsd provides a D interface to HiGHS 1.16.1 for
linear programs, mixed-integer linear programs and continuous convex
quadratic minimization.

### Models and solvers

- Build a `LinearProgram` from D arrays and a sparse matrix in compressed
  sparse column format. Specify integer variables with `integrality`.
  Pair the linear data with a lower-triangular Hessian for a `QuadraticProgram`.
- Use `solve(model)` for a single optimization. Keep a move-only `Solver`
  to change bounds, linear costs or objective sense between solves.
  Configure logging, presolve, feasibility tolerances and search limits.
- Keep an owned `SolveResult` or request selected vectors with
  `solveInto`. The checked `trySolveInto` path avoids D GC allocations.
  HiGHS still allocates native memory.
- Handle API failures with `HighsException` or the checked `try` functions.
  Inspect `modelStatus`, `hasPrimal` and `hasDual` separately. A solve that
  stops at a limit can still return a feasible solution.

### Installation and compatibility

Install the HiGHS shared library and matching headers separately.
`highsd.raw` imports the C API directly through ImportC. The wrapper
has no third-party D dependencies. Use DMD or LDC with D frontend 2.112.0
or later. Windows x64 and Linux x86-64 have been tested with both 32-bit
and 64-bit `HighsInt`.

[Native setup](docs/native.md) · [First solve](README.md#a-first-solve) ·
[Reusing buffers](docs/guide.md#example-with-two-suppliers)
