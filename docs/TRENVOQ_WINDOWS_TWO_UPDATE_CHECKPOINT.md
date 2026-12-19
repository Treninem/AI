# Windows: full bridge, then component update

Draft milestone only. Retained the existing stable endpoint, signature verification, full package, and download behavior. The successor validates the canonical post-update receipt, waits for app startup and restored preferences, and supports the legacy helper's split arguments for paths with spaces. The new helper binds health to the expected version and fresh update nonce. The exact deployed 1.5.0.3 helper remains unchanged and is not certified by the new helper's fixture.

The pure component planner accepts already-verified descriptors and trusted inventory. It is intentionally not wired to download or installation. In the synthetic test a changed app file does not select matching model data. The two-hop evidence contract is a fixture, not a native Windows receipt.

Release gates: default installed Windows UI matches approved appearance; exact older Windows 1.5.0.3 discovers and applies a complete signed package; second signed component update is downloaded only for changes; byte counts, unchanged model, resume, readiness and rollback are observed on an isolated Windows runner. There is no release or stable endpoint change in this checkpoint.
