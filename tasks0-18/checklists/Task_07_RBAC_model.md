# Task 7: RBAC model (EDD §23)

Rebuilt from `packages/rbac-policy/README.md`, `policy.yaml` and `validate_policy.py`. The Go evaluator `policy.go` is Task 11. Owner decision: ACCEPT (2026-12-10, review pack R-64)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T07-01 | `policy.yaml` is the single canonical policy: 5 roles × the EDD §23 resource types, with the grant matrix exactly as EDD §23 draws it, and implicit deny on every unlisted cell (no wildcards, no inheritance) | `cmd:python3 packages/rbac-policy/validate_policy.py` | — | README "What's here" |
| T07-02 | The role list in `policy.yaml` matches the `users.role` CHECK constraint in migration 0003 (read from the file, not copied) | `cmd:python3 packages/rbac-policy/validate_policy.py` | — | validate_policy.py |
| T07-03 | The policy loads and has exactly the five EDD roles | `go:packages/rbac-policy:TestLoad_Succeeds`; `go:packages/rbac-policy:TestLoad_HasExactlyTheFiveEDDRoles` | — | policy_test.go |
| T07-04 | Viewer is read-only; Billing Admin is denied on model resources; an empty or unknown role, resource or action is denied | `go:packages/rbac-policy:TestAuthorize_Viewer_ReadOnly`; `go:packages/rbac-policy:TestAuthorize_BillingAdmin_DeniedEntirely`; `go:packages/rbac-policy:TestAuthorize_EmptyRole_AlwaysDenied`; `go:packages/rbac-policy:TestAuthorize_UnknownRoleOrResourceOrAction_Denied` | — | policy_test.go |
| T07-05 | RBAC and RLS stay independent layers (the README explains why) | `review` | — | README |
| T07-06 | The Task 20 addition of `notification_channel` (Owner/Admin only) is a recorded, approved deviation from EDD §23 | `go:packages/rbac-policy:TestAuthorize_ExistingGrantsUnchangedByTask20`; `review` | — | README "Recorded deviation" |
