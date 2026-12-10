# Task 15: Drift engine library (Python, EDD §20)

Rebuilt from `packages/drift-engine/README.md` and `tests/`. Pure unit tests; no services needed. Owner decision: ACCEPT (2026-12-10, review pack R-72)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T15-01 | Lint is clean and the full test suite passes on Python ≥ 3.12 | `cmd:cd packages/drift-engine && ruff check . && pytest -q` | — | README "Tests" |
| T15-02 | PSI is correct (hand fixture), zero for identical distributions, uses the 1e-4 epsilon floor with renormalization | `py:packages/drift-engine:*::test_psi_*` | — | README "Numerical semantics" |
| T15-03 | KS is correct, zero for identical, one and bounded for disjoint, exact when values lie on bin edges | `py:packages/drift-engine:*::test_ks_*` | — | README |
| T15-04 | Chi-squared is correct (textbook 2×3), symmetric for one-sided categories, drops all-zero columns | `py:packages/drift-engine:*::test_chi_squared_*` | — | README |
| T15-05 | JS divergence (not SciPy's distance) is bounded: 0 for identical, 1 for disjoint | `py:packages/drift-engine:*::test_js_*` | — | README |
| T15-06 | No detector ever returns NaN or ±Inf, even on extreme inputs; bad counts are rejected | `py:packages/drift-engine:*::test_detectors_never_return_nan_or_inf_on_extreme_inputs`; `py:packages/drift-engine:*::test_results_are_never_nan_or_inf`; `py:packages/drift-engine:*::test_numeric_detectors_reject_bad_counts`; `py:packages/drift-engine:*::test_categorical_detectors_reject_bad_counts` | — | README "Missing data and errors" |
| T15-07 | Binning: exact edge handling, under/overflow and infinities, NaN counted and excluded, every value in exactly one bin, category caps | `py:packages/drift-engine:tests/test_binning.py::*` | — | README "Numerical semantics" |
| T15-08 | Results are deterministic: independent of input, dictionary, category and feature order, and of the hash seed | `py:packages/drift-engine:tests/test_determinism.py::*` | — | README "Determinism" |
| T15-09 | Baseline statistics format v1 round-trips exactly, rejects malformed or duplicate input, and baselines are immutable | `py:packages/drift-engine:tests/test_models.py::*` | — | README "Baseline statistics format" |
| T15-10 | The engine reports per feature, marks too-small or all-NaN windows as insufficient data without aborting, enforces size caps, and error messages never contain data values | `py:packages/drift-engine:tests/test_engine.py::*` | — | README "Public API", "Missing data" |
| T15-11 | Expected values come from closed-form formulas, not from the SciPy functions under test | `review` | — | README "Tests" |
