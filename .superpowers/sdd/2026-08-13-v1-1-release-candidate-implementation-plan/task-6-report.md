# Task 6 Report: V1.1 Readiness Gates

## Checkpoints

- Original RED: `b4e59c5 test: define v1.1 readiness gate contract`
- Original GREEN: `8a1dc38 feat: gate v1.1 release readiness`
- Review RED: `9090b1b test: expose v1.1 readiness evidence gaps`
- Supplemental review RED: `199c14e test: harden v1.1 readiness evidence contract`
- Review GREEN: `b595d0f fix: harden v1.1 readiness evidence gates`

## Review Findings Closed

- Readiness exposes separate inputs and named checks for supported macOS 14/15,
  differential coverage, Search V2 scale, complete XCTest, Debug arm64, and
  Universal Release evidence.
- Automated evidence is strict commit-bound JSON. It recomputes retained
  file/tree digests, executes `xcresulttool`, re-exports `xccov`, validates
  numerator/denominator math, inspects app identity and executable
  architectures, and rejects handwritten PASS tables or empty result bundles.
- Strict-final derives Developer ID, Team ID, notarization, and distribution
  status from verified artifacts and requires the formal ZIP verifier; flags
  and pending-decision text cannot promote ad-hoc output.
- Manual readiness uses the V1.0.5-to-V1.1.0 scenario names and validates the
  complete Pinned Slots, Application Rules, Tags/Collections, Search V2,
  installed-upgrade, and update-failure row schema.
- PD-014 through PD-018 accept only their documented exact scope tokens.
  PD-019 cleanup ownership and attested XCTest evidence are explicitly
  non-waivable through this register, and no waiver bypasses artifact security.
- Candidate session indexes are exact-schema UTF-8 JSON written with exclusive
  creation and parsed as inert data. New session output refuses pre-existing
  destinations.
- Public appcast drift is compared byte-for-byte with the immutable candidate
  commit (or HEAD before a manifest is trusted), not merely with the index.
- Markdown and JSON report outputs must be absent, physical, outside the
  repository, and in one directory; they are staged privately and published
  with no-clobber hard links after a final strict clean-worktree check.
- JSON retains raw caller input while Markdown uses display paths. Quoted,
  Unicode, newline, backslash, and injection-shaped inputs remain inert.

## Verification Results

| Gate | Exit | Result |
|---|---:|---|
| `scripts/test-release-readiness-openspec-progress.sh` | 0 | PASS, 28 named gates, 0 failures |
| `scripts/test-manual-qa-record-validator.sh` | 0 | PASS, 0 failures |
| `scripts/test-v1-1-upgrade-evidence-verifier.sh` | 0 | PASS contract only |
| `scripts/test-v1-1-upgrade-evidence-producer.sh` | 0 | PASS contract only |
| `bash -n` on all Task 6 owned scripts | 0 | PASS |
| cached OpenSpec strict `prepare-v1-1-release-candidate` | 0 | PASS |
| `git diff --check` | 0 | PASS |
| `git status --short docs/appcast.xml` | 0 | unchanged |
| Real current readiness probe | 1 | Correctly BLOCKED |

No Python source file was added, so a separate `py_compile` target was not
applicable; embedded Python is exercised by the readiness and session tests.

## Truthful Remaining Blockers

- The real current probe remains blocked by missing candidate artifacts,
  V1.0.5-to-V1.1.0 attested evidence, macOS/coverage/scale/test/build evidence,
  unresolved PD-014 through PD-019, incomplete manual QA, and formal signing
  and notarization.
- The Task 5 producer/verifier shell contracts passing does not constitute a
  real Xcode-attested Task 5 evidence run. PD-019 remains open.
- This round did not run Xcode builds/tests, `hdiutil`, DMG tooling, RC
  packaging regressions, or Task 3/4 artifact production and makes no PASS
  claim for them.

## Static Safety Review

- No `eval` or evidence-controlled command execution is present.
- No formal-evidence test override exists in readiness.
- Recursive cleanup remains limited to the validated private
  `/private/tmp/macpastehistory-readiness-update.*` extraction directory;
  report cleanup removes only exact private stage files.
- Candidate index values cross the shell boundary through JSON plus NUL-framed
  transport and are never reparsed as shell commands.

## Round 2 Hardening (Current)

- `fae49f9` makes PD-019 non-waivable by default; only an explicit `已解决`
  status with independent upgrade, cleanup-ownership, and complete XCTest
  evidence can pass.
- `9a31225` and `bde4e34` recompute differential coverage from retained
  changed-line arrays and raw `xccov` output, and bind the changed paths to
  the production Swift files returned by `git diff base...candidate`.
- `7ebc7df` and `2451410` bind Search V2 tiers to a retained results JSON,
  producer command, run ID, raw output, fixture, and their digests.
- `ea83f4a` requires unique macOS 14/15 runs with host/sw_vers identity,
  exact project/scheme/destination, and the retained xcresult target.
- `626bb4d` binds cleanup ownership to the upgrade run ID, producer marker,
  retained attachment tree, stage device/inode, replacement fixture digest,
  and a cleanup-race XCTest identifier.
- `ece31f5` and `6ebe577` reject empty/placeholder manual identity, date,
  environment, result, evidence, and candidate DMG/ZIP/local-appcast paths.
- `c79bdef` binds the isolated appcast enclosure to the exact V1.1.0 candidate
  ZIP URL and manifest archive digest before Sparkle checks.

The post-hardening self-tests completed with zero failures:

- `scripts/test-release-readiness-openspec-progress.sh`
- `scripts/test-manual-qa-record-validator.sh`

These changes are contract hardening only. No synthetic evidence was promoted;
the real readiness report remains blocked until independently produced artifacts,
Xcode-attested evidence, manual QA, and the pending decisions are supplied.

## Public/External State

- No merge, tag, push, artifact upload, GitHub Release, or public appcast
  action was performed.
