# highsd development

- Keep `import highsd;` usable with D arrays and Phobos alone. Expose the
  installed HiGHS C header through `highsd.raw`. Keep native builds, probes,
  comparison code and raw measurements in `../highsd-investigations/`.
  Package builds and tests must work independently of that directory.
- Keep the checked operation and its throwing wrapper on one implementation
  path. Distinguish API errors, model outcomes and solution availability.
  A limit can leave a feasible incumbent.
- Document ownership, sizes, alignment and lifetime before widening a
  trusted boundary. Derive indices from the header. Check narrowing and
  buffer lengths in release builds. Keep the caller-buffer path free of D
  GC allocations and distinguish those from native allocations.
- Keep Ddoc examples and unit tests near the declarations. Use release-active
  checks in the downstream consumer. Follow [verification](docs/guide.md#verification)
  with explicit DMD and LDC compilers and matching native installations.
  Recheck both integer widths for ABI, model loading and extraction changes.
- On HiGHS upgrades, update the tested version and CI together. Review the
  installed header, native copy and status behavior, the optional export
  hook and the [Windows link workaround](docs/native.md#rechecking-the-workaround-on-highs-upgrades).
- Review staged paths and test before committing. Follow the recent commit style.
- For AI-assisted commits, use the `AI-Assisted-By` trailer with the tool,
  model and reasoning level used for that work. If any detail is unknown,
  ask the maintainer before committing. Never guess or copy the attribution
  from a previous commit.

## GitHub workflow

Keep work local until the maintainer authorizes the transition. A branch
push requires permission. After an authorized push, propose a PR title and
description in chat and leave creation to the maintainer unless explicitly
authorized for that PR. Open an authorized PR as a draft and return its link.
Wait for the maintainer's final GitHub review and separate explicit permission
before marking it ready or merging. Obtain separate permission for each
GitHub comment, reply or review, including inline feedback.
Obtain approval before tagging or publishing.
