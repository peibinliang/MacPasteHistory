# FTS5 Search V2 Scale Gate

## Scope

The release scale matrix uses fixed seed `21761844554519349` to generate pre-V7 SQLite fixtures at 10,000, 50,000, and 100,000 retained-history scales. The fixtures include selective and common Latin matches, Chinese, mixed scripts, Emoji, short compatibility terms, OCR, derived content, V6 Tags, favorites, applications, deletions, and controlled FTS corruption. Each run verifies capability and `DELETE` journal policy, migration/backfill, exact index membership, independently encoded `SearchRanker` order, bounded compatibility recall, every supported structured-filter intersection, cancellation/latest-generation ownership, corruption diagnosis, and rebuild.

The final matrix covers exact membership and `SearchRanker` ordering for indexed literals, every supported structured-filter intersection, compatibility queries, cancellation/latest-generation ownership, migration/backfill, corruption diagnosis, and rebuild at every tier. It does not replace the still-open supported-macOS test/build matrix, manual QA, strict bounded-memory product decision, or release-candidate approval. OpenSpec task 8.2 is complete; tasks 4.5, 8.5, and 9.3 remain open.

## Reproduction

```bash
MACPASTE_FTS_TIERS=10k,50k,100k MACPASTE_FTS_SAMPLE_COUNT=20 \
  scripts/run-fts-scale-matrix.sh --evidence-dir /private/tmp/v1-1-fts-scale-<candidate-sha>
```

The script accepts the exact ordered `10k,50k,100k` matrix (or its space-separated equivalent) and exactly 20 samples. It rejects missing, repeated, reordered, or unknown tiers before running Xcode. It runs `FTSScaleFixtureTests` and `FTSScalePerformanceTests` with the Xcode Release configuration and `ENABLE_TESTABILITY=YES`, retaining a result bundle for each tier. Each latency figure is the p95 of 20 warmed end-to-end samples alternating selective and common indexed queries; provider and ranker phases are also attached separately to the XCTest result. The evidence producer and verifier extract those machine attachments and bind all three bundles to one candidate commit and run ID. This chain passed a real end-to-end run on clean commit `201358803b0b5d1b8925ea35f41882751faabef4` on 2026-10-05, with independent review of `/private/tmp/v1-1-fts-scale-2013588-20261005/scale-evidence.json`. The final RC still needs its own commit-matched run.

## Environment

| Field | Value |
|---|---|
| Machine | Apple Silicon MacBook Pro, 10 logical processors |
| Physical memory | 25,769,803,776 bytes |
| macOS | 26.5.2, build 25F84 |
| SQLite | 3.51.0 |
| FTS capabilities | FTS5 `true`; trigram tokenizer `true` |
| Journal mode | `delete` at every tier |
| Samples | 20 per tier |
| Fixture seed | 21761844554519349 |

## Results

| Tier | Budget p95 | Observed p95 | Provider p95 | Ranker p95 | V7 backfill | Rebuild | Peak RSS | Result |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| 10k | 100 ms | 7.146 ms | 3.689 ms | 3.491 ms | 19.885 ms | 361.961 ms | 123,568,128 bytes | PASS |
| 50k | 250 ms | 40.872 ms | 22.650 ms | 18.352 ms | 94.427 ms | 1,879.416 ms | 147,226,624 bytes | PASS |
| 100k | 500 ms | 92.390 ms | 55.075 ms | 37.119 ms | 200.956 ms | 3,892.967 ms | 168,935,424 bytes | PASS |

All three result bundles reported 6/6 tests passed and no skipped, failed, or expected-failure tests. The retained `.xcresult` evidence on the release-test machine is:

- 10k: `Test-MacPasteHistory-2026.08.13_11-54-43-+0800.xcresult`
- 50k: `Test-MacPasteHistory-2026.08.13_11-55-08-+0800.xcresult`
- 100k: `Test-MacPasteHistory-2026.08.13_11-55-15-+0800.xcresult`

Each result contains a kept `FTS scale matrix <tier>` attachment with the exact seed, sample count, journal, SQLite capabilities, latency phases, backfill/rebuild duration, peak RSS, OS, CPU, physical memory, and command.

## Final Automated Integration And Review Evidence

The post-fix automated release composite completed against integration head `9545d41`:

- The complete XCTest run executed 692 tests: 691 passed, 1 was skipped by its documented environment guard, and 0 failed.
- Debug and universal Release builds passed on the current macOS 26 host; this does not prove runtime behavior on every supported macOS release.
- Xcode project regeneration and file-reference validation passed with 270 references before the cross-change test was added and 271 references afterward.
- Strict OpenSpec validation, privacy usage-description verification, and privacy/log-safety scanning passed. The scoped final diff review found no clipboard text, query text, generated `MATCH`, Tag value, FTS payload, secret, accidental dependency, WAL-policy change, or unrelated production edit exposed by this change.
- Independent Search V2 review ran 38 focused tests with 38 passes and reported no correctness, migration-safety, privacy, performance, or test-coverage findings.
- `V11CrossChangeIntegrationTests` passed 1/1 at `9545d41`, proving ordinary and saved structured-query parity across V5 Pinned Slots, V6 Tags and Smart Collections, Application Rules, and indexed recall.

The subsequent coverage-enabled complete run at clean head `4f7855f` executed 733 tests: 732 passed, the scale test was skipped by its documented opt-in environment guard, and none failed. Differential production coverage against `main` was 4,542/5,642 executable lines (80.5033676%); application coverage was 12,132/19,677 (61.65574%). Debug and universal Release builds, file-reference validation, privacy/log scans, strict validation, and diff checks also passed on the current host.

These results close the automated integration, privacy, independent-review, exhaustive per-tier correctness, and Tags/Collections new-code coverage gates. The all-supported-macOS build/runtime task 9.3, strict bounded-memory tasks 4.5/8.5, manual QA task 9.5, and final release-candidate approval remain open.

## Search And Health Performance Design

Indexed recall uses a composite `(last_captured_at, id)` newest-first keyset cursor. Each database read and repository hydration batch is clamped to at most 2,000 candidates; there is no total age/count ceiling on FTS-compatible literal recall. `SearchCoordinator` checks its generation before and after every page and between indexed and compatibility phases, so cancelled or superseded work stops requesting pages and cannot publish stale results. Compatibility recall remains independently clamped to the newest 500 structured-filtered candidates.

The current product ordering contract still requires ranking the complete matched candidate set, so memory is O(total matches), not strict O(page). The table above records peak RSS as release evidence, but PD-014 keeps the stricter bounded-memory interpretation open until product accepts a concrete RSS budget or approves a result-pagination/top-N contract change.

Health diagnosis builds a temporary trigram shadow index from authoritative History and performs a streaming merge of actual and expected `fts5vocab` instances. This detects missing, stale, extra, and corrupt derived state without one `MATCH` query per History row. It checks cancellation during the vocabulary merge, keeps clipboard payloads out of reports, and leaves the persistent index untouched until an explicit transactional rebuild.
