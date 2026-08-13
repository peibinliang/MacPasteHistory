# Task 4 Report: Verified Release DMG Tooling

## Outcome

Task 4 is implemented and locally verified on `release/v1.1`. The RC
orchestrator now creates a commit-scoped DMG and adjacent checksum from the
same explicit application used for the ZIP, records both artifact digests and
the shared application-tree digest in the candidate manifest, and publishes
the staged artifact set with no-clobber rollback semantics.

Candidate verification mounts each DMG read-only and non-browsable at a unique
private mountpoint, derives the exact associated device set only from
structured `hdiutil` plist entities, verifies the physical mounted layout and
application, and confirms that every associated image and mount is gone before
returning success. Ad-hoc candidates are reported only as `Internal RC only`;
formal mode still requires a Developer ID Application identity and notarized
Gatekeeper acceptance.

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
- `570dc62` — Fix Round 1 RED: `test: cover dmg verifier cleanup and checksum binding`
  - three malformed post-attach plist shapes were incorrectly accepted, and
    an unrelated non-empty DMG checksum file was incorrectly accepted.
- `bef5920` — Fix Round 1 GREEN: `fix: close release dmg verification gaps`
  - retains every safely recoverable device from the exact attach output
    before semantic parsing, detaches that set on every later failure, binds
    the manifest checksum to the adjacent DMG checksum path and strict single
    line content, and replaces shared candidate-DMG logs with private files.
- `0cbb8d8` — Fix Round 2 RED: `test: tighten dmg checksum and detach completion`
  - six contract cases failed: the DMG and manifest verifiers accepted checksum
    files with extra physical lines, and the DMG verifier reported success when
    all detach attempts failed or the verified image remained associated.
  - the contract also proves that an unrelated `/dev/disk*` string outside
    structured `system-entities` is never detached.
- `63c661c` — Fix Round 2 GREEN:
  `fix: require exact dmg checksum and detach completion`
  - a shared verifier now requires exactly 64 lowercase hexadecimal bytes, two
    ASCII spaces, the exact adjacent DMG basename, and one terminal LF, with no
    other bytes; it also directly verifies the DMG digest.
  - before/after `hdiutil info -plist` snapshots constrain recovery to
    structured devices associated with the exact image or private mountpoint.
    Verification tries ordinary and forced detach for every associated device,
    then fails closed unless the image and mountpoint have both disappeared.
- `9408723` — Fix Round 3 RED:
  `test: define dmg mount ownership and state parsing`
  - verification did not preserve a controlled pre-existing device and mount
    for the same DMG, and malformed post-detach plist/schema states were
    incorrectly allowed to reach PASS.
- `5697929` — Fix Round 3 GREEN:
  `fix: isolate dmg verifier mount ownership`
  - owned devices are now the exact-image device IDs added after attach, plus
    structured entities bound to the private mountpoint; devices present in the
    before snapshot are never re-owned merely because the image path matches.
  - post-detach state has three outcomes: valid and clear passes, valid but
    still associated fails, and unreadable or malformed state fails closed.
    Existing same-image devices remain valid and are proven never detached.
  - candidate DMG diagnostics remain available in final manifest failure output
    and are removed only by the exit trap.

## Final Verification Evidence

All commands below were run against the committed implementation through
`5697929`.

| Verification | Result |
|---|---|
| `scripts/test-release-dmg-tooling.sh` | PASS; includes exact checksum bytes, owned-device isolation with a preserved same-image mount, malformed post-detach state rejection, zero residual private mounts, unrelated-device protection, and all prior contracts |
| `scripts/test-v1-1-release-candidate-packaging.sh` | PASS; 21 contract cases, 0 failures |
| `scripts/test-sparkle-release-artifact-tooling.sh` | PASS; 0 failures |
| `bash -n` for all modified shell scripts and no-write Python compilation | PASS |
| `git diff --check 150b7f5..HEAD` | PASS |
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
- Added `scripts/verify-exact-sha256-file.py`.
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
