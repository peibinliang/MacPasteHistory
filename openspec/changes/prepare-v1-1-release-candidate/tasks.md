## 1. Version And Current-Target Alignment

- [x] 1.1 Add failing fixtures that reject stale `1.0.5 (7)` current release targets while allowing scoped historical references.
- [x] 1.2 Set the canonical bundle metadata and release verifiers to `1.1.0 (9)` without changing the deployment target or bundle identifier.
- [x] 1.3 Add a scoped current-target verifier for the version, build, archive naming, upgrade heading, guide, QA record, and Sparkle configuration.
- [x] 1.4 Update current release guide, QA, and V1.1 notes examples for commit-scoped RC names and final artifact names while preserving V1.0.x history.
- [x] 1.5 Run the positive and negative version-target, release-configuration, version/build, and Sparkle verification suite.

## 2. Immutable ZIP, Manifest, And Local Appcast Tooling

- [x] 2.1 Add failing contract fixtures for one explicit physical `粘易.app`, empty output, clean source, version/build and bundle identity, and no public appcast write.
- [x] 2.2 Implement commit-scoped ZIP packaging that rejects ambiguous discovery, symlinks, unsafe nesting, dirty sources, existing output, and identity mismatch.
- [x] 2.3 Produce ZIP checksum, release notes, and a manifest that links commit, bundle identity, version/build, universal architectures, signature, entitlements, notarization state, app checksum, archive checksum, and packaging commands.
- [x] 2.4 Extend reusable ZIP and manifest verification with candidate mode while retaining strict Developer ID and notarization requirements for formal mode.
- [x] 2.5 Verify exact RC names, archive contents, manifest consistency, checksum integrity, and unchanged `docs/appcast.xml`.

## 3. Reproducible DMG Tooling

- [x] 3.1 Add failing DMG fixtures for mounted layout, one physical app, optional `/Applications` symlink, identity, version/build, universal architecture, checksum, and absent output.
- [x] 3.2 Implement an explicit-app DMG builder that stages safely, creates only the permitted layout, writes an adjacent checksum, and removes validated temporary state.
- [x] 3.3 Implement read-only DMG verification that rejects extra files, multiple apps, symlink apps, identity mismatches, checksum drift, and non-universal executables.
- [x] 3.4 Integrate DMG construction into candidate packaging so DMG and ZIP originate from the same verified app checksum and source commit.
- [x] 3.5 Run DMG and Sparkle artifact regression tests and retain the distinct internal ad-hoc versus formal-distribution status.

## 4. Isolated V1.0.5 To V1.1.0 Upgrade Evidence

- [x] 4.1 Add source-attributed V1.0.5 baseline helpers with synthetic text/image History, favorites, usage counters, settings, shortcuts, AI preferences, local credential behavior, and legacy enabled/disabled blocked apps.
- [x] 4.2 Add failing upgrade tests for V5/V6/V7 convergence, Application Rules migration, capability fallback and retry, restart preservation, and stage rollback with immutable baseline copies.
- [x] 4.3 Implement isolated upgrade evidence that records candidate version/build/commit, baseline checksums, focused `xcresult`, schema versions, integrity checks, capability summaries, and payload-free rollback/retry outcomes.
- [ ] 4.4 Resolve PD-027's installed-client identity boundary, then verify failure, interrupted verification, failed download, and invalid-signature paths retain the baseline and failed isolated copy without claiming GUI or Sparkle proof from database tests or static appcast generation.
- [x] 4.5 Run the focused V1.1 upgrade suite with V5, V6, V7, and cross-change integration regressions.

## 5. Automated Readiness Gates

- [x] 5.1 Add failing readiness fixtures for missing or inconsistent DMG/ZIP/manifest evidence, public-appcast drift, upgrade evidence, incomplete V1.1 feature changes, supported-macOS evidence, unresolved product decisions, and direct manual evidence.
- [x] 5.2 Make readiness consume the release change and all four V1.1 feature changes, RC artifacts, filesystem-isolated appcast artifact integrity, upgrade evidence, coverage, scale, builds, and supported macOS 14/15 evidence through explicit safe inputs. This does not prove the separate local HTTPS/Sparkle upgrade path in 4.4.
- [x] 5.3 Require strict OpenSpec validation, focused and full XCTest success, 80% differential coverage for modified production Swift lines, Debug arm64 and Universal Release builds, and Xcode/privacy/migration/release-identity checks.
- [x] 5.4 Require fixed-seed 10k, 50k, and 100k Search V2 correctness, cancellation, migration/rebuild, latency, and memory evidence; preserve `DELETE` journal verification.
- [x] 5.5 Keep strict-final blocked for ad-hoc output, missing Developer ID or notarization, dirty worktree, unresolved manual/decision gates, incomplete Definition of Done, or any other failed named gate.

## 6. Manual, Product, Signing, And Notarization Gates

- [ ] 6.1 Keep PD-014 open until Search V2 memory-gate semantics are decided with evidence or an explicit scoped waiver.
- [ ] 6.2 Keep PD-015 open until GUI, VoiceOver, external-app, three-language, layout, restart, cleanup, failure-path, and upgrade manual QA ownership or waiver is recorded.
- [ ] 6.3 Keep PD-016 open until Application Rule removal semantics are explicitly decided.
- [ ] 6.4 Keep PD-017 open until the forward-only treatment of historical distributed TDD chronology deviations is explicitly decided without rewriting history or old evidence.
- [ ] 6.5 Keep PD-018 open until macOS 14 and macOS 15 runner or physical-host evidence is recorded or a scoped release decision changes the required destinations.
- [ ] 6.6 Obtain Developer ID Application signing and Apple notarization evidence, or a V1.1-only distribution waiver that states Gatekeeper and Accessibility-permission consequences.
- [ ] 6.7 Run and retain manual QA against the exact RC; keep unavailable rows as `Not run` and do not replace direct evidence with automation or static inspection.

## 7. Independent QA And Reviewer Follow-Up

- [x] 7.1 Give an independent QA reviewer read-only access to artifacts, manifests, checksums, tests, coverage, builds, scale results, upgrade evidence, manual QA provenance, OpenSpec state, and privacy scans.
- [x] 7.2 Give an independent reviewer the complete release-branch diff, QA findings, and evidence for correctness, privacy, migration, rollback, update identity, signing, notarization, appcast isolation, missing tests, and unrelated-change review.
- [ ] 7.3 Address every P0/P1 finding through a new tests-first RED/GREEN loop and rerun affected focused, full, strict-validation, build, privacy, and scale gates.
- [ ] 7.4 Record only evidence-backed task state, retained artifacts, warnings, blockers, unresolved decisions, and QA/reviewer results in the final readiness report.

## 8. Final Authorization Boundaries

- [ ] 8.1 Obtain explicit authorization before merging `release/v1.1` into `main` and rebuild and reverify final DMG and ZIP from the resulting clean `main` commit.
- [ ] 8.2 Obtain explicit authorization before creating the immutable `v1.1.0` tag and before pushing commits or tags.
- [ ] 8.3 Obtain explicit authorization before artifact upload or GitHub Release publication.
- [ ] 8.4 Obtain explicit authorization before modifying the public Sparkle appcast or feed, then perform post-publication update verification.
- [ ] 8.5 Do not treat completion of any prior task as authorization for merge, tag, push, upload, GitHub Release, or public-appcast action.
