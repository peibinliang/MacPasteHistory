# Task 6 Report: V1.1 Readiness Gates

## Commits

- RED: `b4e59c5 test: define v1.1 readiness gate contract`
- GREEN: `8a1dc38 feat: gate v1.1 release readiness`

## Implemented Contract

- Readiness requires explicit candidate manifest, DMG, ZIP, isolated appcast,
  attested upgrade, supported-macOS, differential-coverage, and scale evidence.
- Every missing or invalid input emits its own named JSON check and blocker;
  later checks continue after earlier failures.
- The candidate manifest, ZIP, DMG, source app tree, and current exact commit
  are cross-checked. The public `docs/appcast.xml` is never written and drift
  is a named failure.
- All four V1.1 feature changes plus
  `prepare-v1-1-release-candidate` receive independent strict OpenSpec and
  checkbox gates.
- PD-014 through PD-019 are parsed structurally. Only the exact decision ID is
  affected by a recognized `已豁免` status.
- Strict-final rejects ad-hoc allowance, dirty worktrees, incomplete manual QA,
  unresolved decisions, incomplete Definition of Done, and the existing
  Developer ID/notarization gates.
- Manual-session tooling can reference an existing immutable candidate triad,
  verifies it in place, and records a candidate evidence index without copying
  a local appcast into the public feed.
- Candidate manifests are accepted by the manual-record validator without
  weakening legacy QA-manifest validation.

## Verification

- `scripts/test-release-readiness-openspec-progress.sh`: PASS, 0 failures.
- `scripts/test-manual-qa-record-validator.sh`: PASS, 0 failures.
- `scripts/test-v1-1-upgrade-evidence-verifier.sh`: PASS.
- `bash -n` for all owned shell scripts: PASS.
- `git diff --check`: PASS.
- `git status --short docs/appcast.xml`: clean.
- Real current readiness remains blocked by design: required artifacts and
  evidence are not supplied; PD-014 through PD-019 and manual/signing gates are
  open. No synthetic Task 5 evidence was promoted to release evidence.

## Regression Blockers Outside Task 6 Ownership

- `scripts/test-v1-1-release-candidate-packaging.sh`: FAIL before its summary;
  its success fixture does not receive `release-candidate-manifest.md` because
  the nested DMG builder exits at `/usr/bin/hdiutil create`.
- `scripts/test-release-dmg-tooling.sh`: FAIL in the same current host path;
  `/usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO ...` exits 1 without
  producing the DMG. Task 6 did not modify Task 3/4 tooling.
- A subsequent direct real-readiness probe was refused by the platform's
  execution-usage limit. The controlled readiness self-test had already passed
  and proves the blocked JSON matrix; no alternate execution workaround was
  attempted.

## Public/External State

- No merge, tag, push, artifact upload, GitHub Release, or public appcast action
  was performed.
