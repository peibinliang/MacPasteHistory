# FTS5 Search V2 Scale Gate

## Scope

The release scale matrix uses fixed seed `21761844554519349` to generate pre-V7 SQLite fixtures at 10,000, 50,000, and 100,000 retained-history scales. The fixtures include selective and common Latin matches, Chinese, mixed scripts, Emoji, short compatibility terms, OCR, derived content, V6 Tags, favorites, applications, deletions, and controlled FTS corruption. Each run verifies capability and `DELETE` journal policy, migration/backfill, expected index membership, independently encoded `SearchRanker` order, bounded compatibility recall, a structured Tag/favorite/application intersection, corruption diagnosis, and rebuild.

This evidence does not prove every structured-filter intersection or cancellation scenario at every tier. It also does not replace the still-open manual QA, full-suite/build/privacy gates, independent review, strict bounded-memory product decision, or release-candidate approval. OpenSpec tasks 8.2 and 8.5 therefore remain open.

## Reproduction

```bash
MACPASTE_FTS_SAMPLE_COUNT=20 scripts/run-fts-scale-matrix.sh
```

The script runs `FTSScaleFixtureTests` and `FTSScalePerformanceTests` with the Xcode Release configuration and `ENABLE_TESTABILITY=YES`. Each latency figure is the p95 of 20 warmed end-to-end samples alternating selective and common indexed queries; provider and ranker phases are also attached separately to the XCTest result.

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
| 10k | 100 ms | 13.238 ms | 7.585 ms | 5.653 ms | 36.767 ms | 700.230 ms | 115,146,752 bytes | PASS |
| 50k | 250 ms | 75.299 ms | 48.107 ms | 27.192 ms | 189.305 ms | 3,922.193 ms | 140,591,104 bytes | PASS |
| 100k | 500 ms | 180.266 ms | 120.922 ms | 59.671 ms | 407.254 ms | 7,934.794 ms | 153,600,000 bytes | PASS |

All three result bundles reported 6/6 tests passed and no skipped, failed, or expected-failure tests. The retained `.xcresult` evidence on the release-test machine is:

- 10k: `Test-MacPasteHistory-2026.08.13_09-52-00-+0800.xcresult`
- 50k: `Test-MacPasteHistory-2026.08.13_09-57-35-+0800.xcresult`
- 100k: `Test-MacPasteHistory-2026.08.13_09-52-08-+0800.xcresult`

Each result contains a kept `FTS scale matrix <tier>` attachment with the exact seed, sample count, journal, SQLite capabilities, latency phases, backfill/rebuild duration, peak RSS, OS, CPU, physical memory, and command.

## Search And Health Performance Design

Indexed recall uses a composite `(last_captured_at, id)` newest-first keyset cursor. Each database read and repository hydration batch is clamped to at most 2,000 candidates; there is no total age/count ceiling on FTS-compatible literal recall. `SearchCoordinator` checks its generation before and after every page and between indexed and compatibility phases, so cancelled or superseded work stops requesting pages and cannot publish stale results. Compatibility recall remains independently clamped to the newest 500 structured-filtered candidates.

The current product ordering contract still requires ranking the complete matched candidate set, so memory is O(total matches), not strict O(page). The table above records peak RSS as release evidence, but PD-014 keeps the stricter bounded-memory interpretation open until product accepts a concrete RSS budget or approves a result-pagination/top-N contract change.

Health diagnosis builds a temporary trigram shadow index from authoritative History and performs a streaming merge of actual and expected `fts5vocab` instances. This detects missing, stale, extra, and corrupt derived state without one `MATCH` query per History row. It checks cancellation during the vocabulary merge, keeps clipboard payloads out of reports, and leaves the persistent index untouched until an explicit transactional rebuild.
