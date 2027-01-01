# Changelog

## Unreleased

- Use `linearProgram`, `quadraticProgram` and `solveBuffers` to build the
  existing structs. Mix [contiguous Mir vectors and D slices](docs/mir.md)
  in model inputs, sparse matrices and solution buffers. `linearProgram`,
  `csc` and `csr` accept array literals alongside Mir vectors. Named output
  buffers can appear in any order. The factories
  [borrow their inputs](docs/guide.md#borrowed-storage). Mir is optional.
- Pass Mir vectors directly to `changeColCosts` for consecutive columns
  and `solveInto` for variable values. The checked calls accept the same vectors.
- When taking a [delegate to `solveInto` or `trySolveInto`](docs/guide.md#reuse-a-variable-buffer),
  specify its type to select the `SolveBuffers` overload. Direct calls
  with `SolveBuffers` still work as before. Function pointers to `csc`
  and `csr` also need an explicit type to select the D slice overload.

## 0.3.1 (2026-12-31)

The [README](README.md) and DUB homepage now link to the
[documentation website](https://jmh530.github.io/highsd/). The D API,
solver behavior and native library requirements are unchanged.

- Search the guides and [API reference](https://jmh530.github.io/highsd/highsd.html)
  together. On the home page, try **Limit y to 2** to see how the feasible
  region and minimum change in the first example.
- The [model guide](docs/guide.md) explains how to lay out sparse
  constraints, interpret solve outcomes and reuse solution buffers.
  The batch setter documentation spells out the index ordering and
  array lengths each overload requires.
- [Build a local preview](site/README.md) to read the documentation for
  a specific checkout.

## 0.3.0 (2026-12-31)

Reuse a loaded model when costs, bounds, constraint coefficients or
the objective offset change. The native library requirements are unchanged.

- [Update several linear costs or bounds](docs/guide.md#update-several-costs-or-bounds)
  in one call using a starting index or a strictly increasing slice of
  indices. The solver validates the entire batch before applying it.
- Use `changeCoefficient` to insert, replace or remove a constraint
  coefficient and `changeObjectiveOffset` to set the constant term.
  Each operation also has a checked `try` form.
- Direct calls to the scalar bound setters still work. If you take a
  delegate such as `&solver.changeColBounds`, [specify its type](docs/guide.md#bound-setter-delegates)
  so the compiler can select the scalar overload. This also applies to
  `changeRowBounds` and both checked forms.

## 0.2.0 (2026-12-30)

You can now build a constraint matrix one row at a time. Both sparse
layouts use the same solver API and return results in the same order.
The native library requirements are unchanged.

- Supply constraints by row with `csr` or by column with `csc` for LP,
  MILP and continuous convex QP models. Hessians still require
  lower-triangular CSC storage.
- `Csc` is now an alias for `SparseMatrix`. Existing three-argument
  constructors still select CSC, but `Csc` parameters accept either layout.
  [Check the format](docs/guide.md#building-the-constraint-matrix) in code
  that requires CSC. The new `format` field changes the layout of the matrix
  and the models that contain it. Rebuild code that passes these types
  across a binary interface.

## 0.1.1 (2026-12-30)

This release updates the documentation. The D API, solver behavior and
native library requirements are unchanged.

- The [README](README.md#use-highsd-in-your-own-application) shows how to
  add highsd to an existing DUB project or run the first example in a new
  application. It also explains how to switch from the published package
  to a local checkout.
- The [installation guide](docs/native.md) separates HiGHS setup from
  checks that require a highsd checkout. The
  [Windows linking notes](docs/native.md#windows-import-library) link to
  the upstream report and proposed fix for unintended C runtime exports.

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
