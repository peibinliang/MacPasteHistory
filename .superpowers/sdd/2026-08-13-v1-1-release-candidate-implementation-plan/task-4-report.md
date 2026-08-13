# Task 4 Report: Verified Release DMG Tooling

## Outcome

Task 4 is implemented and locally verified on `release/v1.1`. The RC
orchestrator now creates a commit-scoped DMG and adjacent checksum from the
same explicit application used for the ZIP, records both artifact digests and
the shared application-tree digest in the candidate manifest, and publishes
the staged artifact set with no-clobber rollback semantics.

Candidate verification mounts each DMG read-only and non-browsable at a unique
private mountpoint, derives the exact attached device from `hdiutil` plist
output, verifies the physical mounted layout and application, and confirms
that exact device is detached before returning success. Ad-hoc candidates are
reported only as `Internal RC only`; formal mode still requires a Developer ID
Application identity and notarized Gatekeeper acceptance.

## TDD Evidence

- `f64eadb` — RED: `test: define release dmg safety contract`
  - `scripts/test-release-dmg-tooling.sh` failed only because the builder and
    verifier did not exist.
- `cb92a25` — RED: `test: require candidate dmg orchestration`
  - isolated RC packaging failed because no commit-scoped DMG/checksum was
    produced.
- `ce7808e` — RED: `test: bind candidate dmg manifest digest`
  - a manifest with a tampered DMG application digest was incorrectly
    accepted before reusable manifest verification learned the DMG contract.
- `af0242c` — GREEN: `feat: add verified release dmg tooling`
- `9bbb5ac` — follow-up: `fix: verify release dmg mount cleanup`
  - records the exact mounted device independently of mount-path comparison,
    validates the physical mount path, requires successful detach before PASS,
    and tests that no Task 4 mount remains.
- `e02fee3` — test isolation: `test: isolate release dmg mountpoints`
  - pins all test verifier mountpoints below the per-run private test root.

## Final Verification Evidence

All commands below were run against the committed implementation through
`e02fee3` unless noted otherwise.

| Verification | Result |
|---|---|
| `scripts/test-release-dmg-tooling.sh` | PASS; positive build/verify, negative layout, identity, architecture, checksum, app-tree digest, signature, sandbox, formal-mode, no-clobber, partial-output, orchestration, manifest-tamper, and zero-residual-mount checks |
| `scripts/test-v1-1-release-candidate-packaging.sh` | PASS; 21 contract cases, 0 failures (run after production fix `9bbb5ac`; `e02fee3` is test-only isolation) |
| `scripts/test-sparkle-release-artifact-tooling.sh` | PASS; 0 failures |
| `bash -n` for all modified shell scripts | PASS |
| `git diff --check` | PASS |
| `git status --short docs/appcast.xml` | empty; public appcast unchanged |

The real `hdiutil` contract requires macOS disk-image facilities that are not
available inside the filesystem sandbox (`hdiutil create` reports device not
configured there). The tests were therefore executed with the already
approved scoped permission, using only unique `/private/tmp` fixtures and the
exact device identifiers returned for those fixtures. An early parser defect
left temporary read-only test mounts; each was first proven by `hdiutil info
-plist` to reference a missing Task 4 fixture and then detached by its exact
device identifier. The final zero-residual-mount assertion passes.

## Files

- Added `scripts/build-release-dmg.sh`.
- Added `scripts/verify-release-dmg.sh`.
- Added `scripts/test-release-dmg-tooling.sh`.
- Updated `scripts/package-v1-1-release-candidate.sh`.
- Updated `scripts/verify-release-qa-manifest.sh` so later QA cannot accept a
  candidate whose DMG, checksum, commit name, or application digest diverges.
- Updated the isolated Task 3 packaging fixture to include the new DMG tools.

## Remaining Release Boundaries

- No final distributable DMG was created in this task.
- No Developer ID identity or notarization was configured; formal verification
  correctly rejects the ad-hoc fixture.
- No merge, tag, push, upload, GitHub Release, or public appcast modification
  was performed.
- Developer ID/notarization or a separately approved V1.1-only distribution
  waiver remains a release gate, together with the existing PD-014 through
  PD-018 and manual QA decisions tracked by the release plan.

