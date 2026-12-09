---
quick_id: 261202-d7m
status: complete
---

# Quick 261202-d7m: dismiss (×) control on deploy banners

- `DeployRow` (expanded/open notch) has a × on every state (live, failed, unknown, building). The closed-notch wing is not clickable; it goes when serve drops the deploy.
- Tap hides the banner at once (`OrchestratorManager.dismissDeploy`), POSTs `/api/deploys/dismiss {"project"}` with `x-orch: 1`. While the POST is out, polls and SSE events for that project are filtered (`deploysHiding`). A 200 refreshes state; anything else puts the banner back (`deploysRestoring`).
- Tests: `Tests/QuickDismissTests.swift` (request shape, hide for all four states, restore) and `ORCH_DISMISS_MOCK=1` against `Tests/dismiss-mock.py` (200 / 500 / 400 without header). Synthetic data only.

## Checks
- swiftc harness: OK, and OK with ORCH_DISMISS_MOCK=1 (nothing left listening on 47999).
- Debug (`./build/dd-Debug`) and Release (`./build/dd-Release`, `ENABLE_HARDENED_RUNTIME=NO`, ad-hoc) BUILD SUCCEEDED. The app was not launched; no on-screen check yet.
