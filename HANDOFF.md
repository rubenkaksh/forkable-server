# Handoff — Phase 9 (Serverpod 4.0.0 stable rebaseline & production gaps)

Written 2026-09-24 ahead of context compaction. Canonical state for the next session; read this before touching anything.

- GitHub repo: `rubenkaksh/forkable-server`, milestone "Phase 9 — Stable rebaseline & production gaps"
- Local checkout: `/Users/rubenk/projects/infra/server_base` (branch `main`, synced to `0fb9b27`)
- Source plan: `serverpod_4_mvp_backend_template (2).md` (project-root copy, deliberately untracked). Only the delta between that plan and the implemented repo (`REVIEW.md`) was converted to issues.

## Status at a glance

| # | Title | State | Notes |
|---|---|---|---|
| 1 | Rebaseline Serverpod rc.2 → 4.0.0 stable | Closed (PR #8) | Also reworked CI, see below |
| 2 | Rate-limit auth-sensitive endpoints (§17a) | Closed (PR #10) | Found sign-up start had no limit; added one |
| 5 | Build & smoke-test production Docker image | Closed (PR #11) | Old Dockerfile did not build; rewritten from fresh scaffold |
| 7 | Flutter todos UI screen | Closed (PR #12) | |
| 6 | Live Flutter sign-in acceptance test | Closed (PR #13) | Closed by hand (edited PR body lost "Closes #6") |
| 9 | CI: `dart test` crashes silently on Linux runner | **Open** (infra) | Masked by `continue-on-error`; see below |
| 4 | Record observability decision + audit log secrets (§37a) | **Open, HITL** | Needs product decision (adopt vs defer Sentry) |
| 3 | Backup/PITR policy + staging restore drill (§31a) | **Open, HITL** | Needs real managed Postgres / staging and a human to run the drill |

All AFK issues are done. #3 and #4 are human-in-the-loop by design; do not resolve them unilaterally.

## Open work

### #9 — Linux-only `dart test` crash in CI (unresolved)
- Symptom: on the GitHub Actions Linux runner, `dart test` in `server_base_server` dies silently during test-kernel compilation. It does not reproduce on macOS (only slow compile). Local `dart test` is 15/15 green.
- Ruled out: OOM, hook logs (`.dart_tool/hooks_runner/<pkg>/<hash>/{stdout,stderr}.txt` are clean), `tee`, `-r expanded`, `--concurrency=1`, `-c vm:source`, bumping the Flutter version.
- Current mitigation (user chose this): the test step in `.github/workflows/ci.yml` has `id: test` + `continue-on-error: true`, followed by a "Warn if test step failed" step (`::warning::`) and a "Dump diagnostics on failure" step, both gated on `steps.test.outcome == 'failure'`.
- Done means: root cause found, fix landed, `continue-on-error` and the warning step removed, CI test step blocking again.
- Ideas not yet tried: run the test step under `strace`/`ulimit -c` or `dmesg` on the runner, pin a different Dart SDK than the one bundled with flutter-action 3.47.2, run with `dart test --no-chain-stack-traces` off/on, split the test run per file to find the crashing compile unit, try `ubuntu-24.04` vs `ubuntu-22.04`, try running the embedded Postgres start separately from kernel compile.

### #4 — Observability decision (HITL)
Record an adopt/defer decision on Sentry (or alternative) and audit logs for secrets. The decision is the user's. A useful prep step, if asked: draft a decision doc listing options and the log-audit checklist.

### #3 — Backup/PITR + restore drill (HITL)
Needs a real staging/managed Postgres. A useful prep step, if asked: draft the policy (RPO/RTO, retention) and a step-by-step drill runbook in `server_base_server/DEPLOY.md`. The drill itself is human-run.

### Known gap, not filed as an issue
CI's `flutter` job has format + analyze but **no `flutter test` step**, so the widget tests in `server_base_flutter/test/screens/todos_screen_test.dart` (3 tests) are only verified locally. Cheap to add; consider filing an issue and adding the step (`flutter test` from `server_base_flutter`).

## What changed in Phase 9 (where to look)

- **Pins:** all `serverpod*` deps 4.0.0-rc.2 → 4.0.0 in the three pubspecs. Single root `pubspec.lock` (pub workspace: `server_base_client`, `server_base_server`, `server_base_flutter`).
- **Migration:** `server_base_server/migrations/20260918100432479-serverpod-4-stable/` drops/recreates `serverpod_auth_idp_rate_limited_request_attempt` (framework table, no app data). Created with `serverpod create-migration --tag "serverpod-4-stable" --force`.
- **Auth setup:** `server_base_server/lib/src/core/auth/auth_setup.dart` (`AuthRateLimits.production` 5/5min login, 3/hour reset, 5/10min sign-up start; `.development` is looser; `configureAuthServices`). `registration_rate_limiter.dart` implements sign-up-start limiting; `lib/src/auth/email_idp_endpoint.dart` overrides `startRegistration` to call it; `lib/server.dart` picks limits from `pod.runMode` (staging/production = prod-like). New `TooManyRequestsException` in `core/errors/app_exceptions.dart`.
- **Why `EmailIdpConfigFromPasswords`:** `ServerpodCloudEmailIdpConfig` does not expose rate-limit fields, so we reuse its send callbacks inside the passwords config.
- **Tests (server):** `test/features/auth/rate_limit_test.dart` (3) and `sign_in_flow_test.dart` (5). Both need `rollbackDatabase: RollbackDatabase.disabled` (nested transactions) and must call `configureAuthServices(Serverpod.instance, ...)` in `setUpAll`, because `withServerpod` does not run `server.dart`'s `run()` and `AuthServices` is a process-global singleton.
- **Docker:** `server_base_server/Dockerfile`, two-stage (dart:3.12.2 build with `dart build cli`, alpine runtime). Build from the **repo root**: `docker build -f server_base_server/Dockerfile .`. Verified with a container smoke test; probes `/livez`, `/readyz`, `/startupz` on port 8080. Documented in `server_base_server/DEPLOY.md` (also describes the in-app rate limits).
- **Flutter:** `lib/screens/todos_screen.dart`, `TodosRepository` got a `const` constructor, `lib/main.dart` now has Greetings/Todos tabs with Todos behind `SignInScreen`. Live-verified in the iOS Simulator: sign-up → authenticated todo create → full app kill and relaunch → session persists.
- **CI (`.github/workflows/ci.yml`):** the old `format.yml`, `analyze.yml`, `tests.yml` were deleted and merged into `ci.yml`. Server job: flutter-action 3.47.2, `flutter pub get` at root (the workspace needs Flutter), `dart pub global activate serverpod_cli 4.0.0` + `$GITHUB_PATH`, `serverpod generate`, stale-code check `git diff --exit-code -- . ':!pubspec.lock'`, format, `dart analyze --fatal-infos`, then the non-blocking test step. Flutter job: format + analyze only.
- **REVIEW.md:** has a dated "Update — 2026-09-18" section (rebaseline, new migration, CI first-run findings, #9). **This edit is still uncommitted** (`M REVIEW.md`).

## Verification baseline (as of `0fb9b27`)
`dart analyze` and `flutter analyze` clean; `dart format` clean; server `dart test` 15/15; `flutter test` 3/3; Docker build + container smoke; `serverpod start` boots, HTTP 200. Run `dart test` from `server_base_server`, `flutter test` from `server_base_flutter`. Per the user's rtk rule use e.g. `rtk test dart test`.

## Working-tree state
- Branch `main`, up to date with `origin/main` at `0fb9b27`.
- Modified, uncommitted: `REVIEW.md` (the update section above). Commit it (or fold into the next PR) if it should be kept.
- Deliberately untracked, never commit: `learn/`, `serverpod_4_mvp_backend_template (2).md`, `server_base_flutter/ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`, `server_base_flutter/ios/Runner.xcworkspace/xcshareddata/swiftpm/` (Xcode SwiftPM build artifacts).
- Dev server and simulator were stopped/detached. Nothing is running in the background.
- This checkout is a fork of the original session's tree (`/Users/rubenk/projects/sandbox/workspaces/server_base`); use this path.

## Project rules to keep following
- `AGENTS.md`: use the `serverpod` MCP tools (never start the server yourself; ask the user to run `serverpod start`), never edit generated code (`lib/src/generated/`, the `server_base_client` package), migrations only via `create_migration`/`apply_migrations` (hand-edit `migration.sql` only to avoid data loss). Checklist order: `dart analyze` → `dart format` → migration → hot_restart → tests → tail logs.
- `AGENTS.md` still has its "After building the first version of the app, update this AGENTS.md ... Remove this paragraph" instruction pending. It is app-level documentation and has not been done; do it when the user is ready.
- `~/.claude/CLAUDE.md` rulebook: rtk for all Bash, scribe for mechanical work, cost discipline in SDD, write state to files before compaction.
- Push/link to `forkable-server` was explicitly approved for this work only; ask before pushing anything new outside the established branch+PR flow.

## Gotchas learned
- The iOS Simulator tool's tap/swipe space is 393x852 device points, not screenshot pixels.
- `gh pr edit` with a rewritten body drops the `Closes #N` keyword; re-add it or close the issue manually.
- In GitHub Actions YAML, a plain-scalar `run:` treats ` #` as a comment start; use `run: |`.
- `serverpod upgrade` refuses when the CLI was installed via `dart pub global`; use `dart pub global activate serverpod_cli <ver>`.
- `serverpod start` warns about DB schema mismatch after a framework bump; fix with `create-migration --force`.
- `ScheduleWakeup` is `/loop`-only; do not use it for ad-hoc waiting.

## Tranche 2026-12-05

- Merged to main: Needle Layer A (on-device command bar, ADR-0001, ADR-0002), this handoff and the REVIEW.md update.
- Held back: the temporary dev-only auth bypass (7a3eac8: unauthenticated todo calls in development run mode, sign-in skipped in debug builds). It stays on `feat/needle-layer-a`; main reverts it. This repo is public, so merging it is an owner decision.
- Local gates (Flutter 3.47.5): serverpod generate clean, format and analyze clean, server `dart test` 15/15, `flutter test` 42 passed, 3 skipped.
- A fresh worktree needs the gitignored `server_base_server/config/passwords.yaml`, otherwise `dart test` exits 1 with no message.
- Not committed, still only in the local checkout: `docs/sessions/2026-09-25.md` (the focus guard blocked creating the directory), `learn/` and the template copy (deliberately untracked), Xcode SwiftPM files, build and graph output.
