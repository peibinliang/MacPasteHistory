# Manual Release QA Record

Use this file to record manual evidence that cannot be proven by local automation. Do not mark an OpenSpec task complete until the matching evidence below is filled in with tester, date, build path, environment, and result.

Generate a current machine/build baseline before testing:

```bash
scripts/release-qa-baseline.sh --build
```

Copy the generated build, environment, signing, sandbox, and common-app availability values into the tables below, then replace each `Not run` result only after direct manual evidence exists.

Recommended one-command session setup:

```bash
scripts/start-manual-release-qa-session.sh
```

This creates a timestamped directory under `build/manual-release-qa-session/` with a QA package, package verification, baseline, synthetic fixtures, this record template, and a session `README.md`. Use the generated files as evidence inputs only; manual results still require direct tester confirmation.

Verify a generated session directory before manual testing:

```bash
scripts/verify-manual-release-qa-session.sh build/manual-release-qa-session/<session>
```

This also validates `release-qa-baseline.md`. To check only the baseline evidence file, run:

```bash
scripts/verify-release-qa-baseline.sh build/manual-release-qa-session/<session>/release-qa-baseline.md
```

To check only the package manifest and its embedded baseline, run:

```bash
scripts/verify-release-qa-manifest.sh build/manual-release-qa-session/<session>/package/MacPasteHistory-*-manifest.md
```

The session command pre-fills objective build, package, signing, current-machine, and fixture fields in the generated record copy. To pre-fill another record manually, run:

```bash
scripts/prefill-manual-qa-record.sh \
  --record /path/to/manual-qa-record.md \
  --baseline /path/to/release-qa-baseline.md \
  --verification /path/to/package-verification.md \
  --checksum /path/to/MacPasteHistory.zip.sha256 \
  --fixture-dir /path/to/fixtures
```

Pre-fill does not change any manual scenario result from `Not run`.

After filling this record, validate that no obvious placeholders or final-approval blockers remain:

```bash
scripts/validate-manual-qa-record.sh docs/release/manual-qa-record.md
```

For internal QA before distribution signing exists, use `--allow-adhoc`; do not use that flag for final release approval.

Strict-final readiness also passes `--require-v11-pass` to the record validator.
Every required Pinned Slots, Application Rules, Tags/Smart Collections, Search V2,
and V1.0.5 → V1.1.0 upgrade row (including network, malformed-feed,
signature, and cancellation failure paths) must have an exact `✅ Pass` result.
`N/A`, `❌ Fail`, and `⚠️ Blocked` do not satisfy this gate. This check does not
replace direct tester evidence or decide whether a future, explicitly scoped
product waiver may be allowed for other manual scenarios.

V1.1 readiness consumes every artifact and evidence source explicitly. The
paths must identify one exact commit-scoped candidate; omission is a named
blocker, not an implicit skip:

```bash
scripts/release-readiness-report.sh \
  --candidate-manifest /absolute/path/to/release-candidate-manifest.md \
  --candidate-dmg /absolute/path/to/MacPasteHistory-1.1.0-9-rc.<sha>.dmg \
  --candidate-zip /absolute/path/to/MacPasteHistory-1.1.0-9-rc.<sha>.zip \
  --candidate-appcast /absolute/path/to/isolated-local-appcast.xml \
  --upgrade-evidence /absolute/path/to/v1.1-upgrade-evidence \
  --supported-macos-evidence /absolute/path/to/supported-macos-evidence.json \
  --coverage-evidence /absolute/path/to/differential-coverage-evidence.json \
  --focused-xctest-evidence /absolute/path/to/focused-xctest-evidence.json \
  --scale-evidence /absolute/path/to/search-v2-scale-evidence.json \
  --full-xctest-evidence /absolute/path/to/full-xctest-evidence.json \
  --debug-build-evidence /absolute/path/to/debug-arm64-build-evidence.json \
  --universal-release-evidence /absolute/path/to/universal-release-build-evidence.json \
  --manual-record /absolute/path/to/manual-qa-record.md \
  --qa-session /absolute/path/to/manual-qa-session \
  --strict-final
```

`--allow-adhoc` is valid only for internal RC inspection and is incompatible
with `--strict-final`. The candidate appcast remains isolated and is never
copied to `docs/appcast.xml` by readiness or session tooling.
Its automated gate checks only XML/archive integrity against a future public
download URL. It does not prove the separate local HTTPS/Sparkle installed-
update and failure-path scenarios below; those rows remain `Not run` until
directly observed on a copied V1.0.5 baseline.

The eight automated evidence inputs are machine-verifiable sources, not
editable PASS tables. The upgrade source is an attested directory; the other
evidence files are versioned strict UTF-8 JSON. Their schemas differ: Debug
and Universal Release build evidence uses schema 2, while the source-bound
full-XCTest and differential-coverage evidence currently use schema 1.
Readiness binds the focused XCTest input to the same exact candidate commit
and checks its source-attested result independently of the complete suite.
It also re-exports XCTest source attachments and `xccov` report/per-file line
archives, recomputes Git's changed production Swift lines and file/tree
digests, validates every 10k/50k/100k scale tier, and inspects the Debug and
Release app identity and executable architectures. An empty `.xcresult`, a
handwritten percentage, a PASS label without attachments, or a path whose
digest changed remains a blocker. A normal full-suite result without
`-enableCodeCoverage YES` cannot satisfy differential coverage.

For QA on another Mac, create a zip package and use the generated manifest:

```bash
scripts/package-release-qa-build.sh
```

Verify the received QA zip before testing:

```bash
scripts/verify-release-qa-package.sh /path/to/MacPasteHistory-*.zip
```

The formal Sparkle update is a separate artifact. It must be named
`MacPasteHistory-1.1.4-14.zip`, have an adjacent `.sha256`, and pass the strict
verifier. Internal RC artifacts append `-rc.<short-sha>`; final artifacts are
rebuilt from the approved clean `main` commit and do not carry that suffix.

PD-011 is a V1.0.5-only historical waiver and does not authorize V1.1 ad-hoc
distribution. Keep Developer ID signing and notarization as unresolved V1.1
gates until a separate V1.1 decision supplies direct evidence or a scoped waiver.

Current V1.1 formal-artifact verification:

```bash
scripts/verify-release-qa-package.sh \
  --formal-update \
  /path/to/MacPasteHistory-1.1.4-14.zip
```

The appcast command below is a final-publication verification example. It does
not authorize changing `docs/appcast.xml`, creating a release, or uploading an
artifact:

```bash
scripts/verify-sparkle-appcast.sh \
  --appcast /path/to/appcast.xml \
  --archive /path/to/MacPasteHistory-1.1.4-14.zip \
  --expected-public-key "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' MacPasteHistory/Resources/Info.plist)" \
  --expected-version 1.1.4 \
  --expected-build 14 \
  --expected-url https://github.com/peibinliang/MacPasteHistory/releases/download/v1.1.4-fix/MacPasteHistory-1.1.4-14.zip
```

The verifiers reject unsafe archive paths, a top-level app symlink, and bundle
symlinks that resolve outside the extracted application. The appcast verifier
also requires the exact Sparkle namespace and canonical Base64 encoding of a
64-byte Ed25519 signature. That shape check is not cryptographic authenticity:
formal evidence must show the appcast came from Sparkle's official
`generate_appcast` workflow, and Sparkle performs the archive signature check
against the embedded `SUPublicEDKey` during the real update.

Do not paste a private Sparkle key into any command, record, or log. The public
key argument above is safe evidence and must match the committed Info.plist.

Run the install preflight before manual workflow testing:

```bash
scripts/release-install-preflight.sh
```

This launches a copied Release app from a temporary install directory, verifies isolated local storage initialization, and confirms quit behavior. Manual menu bar, restore, clear-all, and login-item checks still require direct tester evidence.

The final readiness report runs the same install preflight by default:

```bash
scripts/release-readiness-report.sh \
  --manual-record build/manual-release-qa-session/<session>/manual-qa-record.md \
  --qa-session build/manual-release-qa-session/<session> \
  --output build/release-readiness-report.md
```

The final readiness report also runs the synthetic Release smoke test by default. Use `--skip-release-smoke` or `--skip-install-preflight` only for temporary diagnostics, not for final release approval.

Generate synthetic, non-private copy fixtures for common-app and large-content testing:

```bash
scripts/generate-manual-qa-fixtures.swift
scripts/verify-manual-qa-fixtures.sh
```

The generated `05-sensitive-curl-sample.txt` and
`06-sensitive-long-documentation-sample.txt` are the only approved inputs for
the V1.0.2 filtering regression below. Record their paths and results, but do
not paste either payload into this record, screenshots, or logs.

Before final approval, run the static log privacy scan:

```bash
scripts/scan-privacy-log-safety.sh
scripts/verify-privacy-usage-descriptions.sh
```

This checks app Swift sources for direct console logging, public OSLog messages, and obvious clipboard-content fields in log calls. It is an automated guardrail; the manual Logs row below still requires runtime review.

Verify the App Icon asset catalog before release packaging:

```bash
scripts/verify-app-icon-assets.sh
```

Verify generated screenshot assets before release packaging:

```bash
scripts/verify-release-screenshot-assets.sh
```

## Build Under Test

| Field | Value |
|---|---|
| Date | TBD |
| Tester | TBD |
| Git commit | TBD |
| App path | TBD |
| Version / build | `1.1.4 (14)` |
| Signing identity | TBD |
| Package SHA-256 | TBD |
| Package manifest | TBD |
| Package verification | TBD |
| Candidate DMG | TBD |
| Candidate ZIP | TBD |
| Isolated candidate appcast | TBD |
| Upgrade evidence | TBD |
| Supported macOS evidence | TBD |
| Differential coverage evidence | TBD |
| Focused XCTest evidence | TBD |
| Complete XCTest evidence | TBD |
| Debug arm64 build evidence | TBD |
| Universal Release build evidence | TBD |
| Search V2 scale evidence | TBD |
| Formal update ZIP | TBD |
| Formal update SHA-256 | TBD |
| Verified appcast | TBD |
| Fixture directory | TBD |
| Notes | TBD |

## Environment Coverage

| Item | Environment | Result | Evidence / Notes |
|---|---|---|---|
| Apple Silicon | TBD | ⬜ Not run | Release smoke covers local automation; manual menu bar and restore still needed. |
| Intel Mac | TBD | ⬜ Not run | Required hardware or equivalent CI evidence. |
| macOS 14.x | TBD | ⬜ Not run | Minimum supported version. |
| macOS 15.x | TBD | ⬜ Not run | Additional supported version. |
| Current macOS | TBD | ⬜ Not run | Record exact `sw_vers` output. |

## Scoped V1.1 GUI QA Harness Session (Not Formal Release Evidence)

This session preserves useful partial observations without changing the current
formal Build Under Test above, which is assigned `1.1.4 (14)`. The temporary bundle
changed identity and Dock metadata and was re-signed ad hoc so Computer Use could
address its window. It therefore cannot prove package identity, signing,
menu-bar-only lifecycle, update, upgrade, or distribution behavior of the exact
versioned RC or final artifact. All formal manual rows remain **Not run** until
repeated against the actual release candidate.

| Field | Value |
|---|---|
| Date | `2026-08-13` |
| Operator | Codex Computer Use in the user-unlocked macOS session |
| Production source commit | `0d227bbefea1f789e5671440a1ae4946f9def200` |
| Original built app | `/private/tmp/MacPasteHistory-GUI-QA-DD/Build/Products/Release/粘易.app` |
| Addressable QA Harness | `/private/tmp/粘易-V1.1-Codex-QA.app` |
| Harness changes | Bundle ID `com.peibin.MacPasteHistory.qa.codexv11`; `LSUIElement=false`; QA-only display name; ad-hoc re-sign; isolated UserDefaults and App Support |
| Version / build | Historical embedded `1.0.5 (7)`; it predates the current formal `1.1.4 (14)` target and is not exact versioned RC/final evidence |
| macOS | `26.5.2 (25F84)`, Apple Silicon |
| Locale | Simplified Chinese (`zh-Hans`) |
| Signing / package status | QA Harness ad hoc, no Team ID; no package SHA, appcast, notarization, update ZIP, or distribution approval |
| Data boundary | Synthetic fixture data in an isolated App Support directory and QA-only defaults suite; no production History/preferences used |
| Evidence boundary | Scoped feature observations only; not formal Release, upgrade, menu-bar lifecycle, supported-macOS, VoiceOver, or distribution evidence |

## Scoped V1.1 Unmodified Release Build Session (Not Final Versioned Evidence)

Computer Use later addressed the original built app by its canonical full path,
without changing its Bundle ID, `LSUIElement`, resources, or ad-hoc signature. This
removes the QA Harness identity caveat for the observations below, but the embedded
version remains the historical `1.0.5 (7)` rather than the current formal
`1.1.4 (14)` target. The source commit and built artifact are not the exact versioned
RC or final artifact, so these observations remain scoped development-candidate
evidence and do not populate the current formal Build Under Test or close a V1.1
final release gate.

| Field | Value |
|---|---|
| Date | `2026-08-13` |
| Operator | Codex Computer Use in the user-unlocked macOS session |
| Production source commit | `0d227bbefea1f789e5671440a1ae4946f9def200` |
| App path | `/private/tmp/MacPasteHistory-GUI-QA-DD/Build/Products/Release/粘易.app` |
| Package identity | Original `com.peibin.MacPasteHistory`, `LSUIElement=true`, universal `x86_64 arm64` |
| Embedded version / build | Historical `1.0.5 (7)`; predates the current formal `1.1.4 (14)` target and is not exact versioned RC/final evidence |
| Signing | Original ad-hoc signature, no Team ID; no re-signing for this session |
| macOS / locale | `26.5.2 (25F84)`, Apple Silicon, Simplified Chinese (`zh-Hans`) |
| Isolated App Support | `/Users/peibin/Library/Containers/com.peibin.MacPasteHistory/Data/v11-formal-gui.CWYPkl` |
| Data boundary | Fresh database; recording paused before synthetic clipboard operations; final read-only check observed zero History rows |
| Direct observations | Nine empty slots; synthetic custom text save; exact Copy Slot pasteboard text; menu Quit with process exit; same-profile relaunch with the populated slot preserved |
| Intentionally not executed | Image path, blank/oversized validation, clear-one, Clear All, VoiceOver, global shortcut, external automatic paste, supported-macOS matrix, upgrade, signing/update/distribution |

## Release App Workflow

| Scenario | Steps | Expected Result | Result | Evidence / Notes |
|---|---|---|---|---|
| First launch | Open Release app from Finder or `scripts/preview-release-app.sh` | Menu bar icon appears and app stays running. | ⬜ Not run | TBD |
| Open history | Click menu bar icon, choose Open History if needed | History window opens and is usable. | ⬜ Not run | TBD |
| Quit and relaunch | Quit from menu, reopen Release app | App exits cleanly and relaunches. | ⬜ Not run | The unmodified development build later completed application-menu Quit, confirmed process exit, and reopened the same isolated profile. It is retained only as scoped reference: the current formal target is `1.1.4 (14)`, but this earlier embedded `1.0.5 (7)` pre-RC source build is not exact `1.1.4 (14)` RC/final evidence. |
| Restart persistence | Copy sample text/image, quit, relaunch | Existing history remains visible. | ⬜ Not run | Scoped QA Harness observation only: six pre-seeded synthetic rows remained visible, but the required text/image copy-after-launch sequence was not exercised. |
| Restore text | Click restore on a text item, paste into TextEdit | Pasted text matches source. | ⬜ Not run | TBD |
| Double-click paste | Open history from a text-field app, double-click a text history item | History window closes, focus returns to the original app, and matching text is pasted; grant Accessibility permission first if prompted. | ⬜ Not run | TBD |
| Restore image | Click restore on an image item, paste into Preview/Notes | Pasted image matches source. | ⬜ Not run | TBD |
| Pinned Slots empty state | Open History with a fresh isolated profile | Exactly nine numbered empty slots fit the supported panel size with localized accessible labels. | ⬜ Not run | The unmodified development build later showed all nine numbered empty slots in a fresh isolated profile with localized `槽位 N，空` labels. It remains scoped evidence until a versioned V1.1 release candidate is tested. |
| Pin History text/image | For representative text and image rows, choose Pin to Slot and destinations 1–9 | Each chosen slot shows a bounded matching preview and remains usable after relaunch. | ⬜ Not run | TBD |
| Custom Pinned text | Choose Edit Custom Text on an empty slot, enter text, save, then relaunch | Trimmed non-empty text persists; blank/oversized input shows an actionable localized error. | ⬜ Not run | The unmodified development build saved synthetic custom text and preserved it after application-menu Quit/relaunch. Blank and oversized validation were not executed, so the row remains incomplete. |
| Occupied replacement | Assign different content to an occupied slot; cancel once, then confirm | Cancel preserves the old snapshot and files; confirm replaces only that slot. | ⬜ Not run | TBD |
| Pinned copy | Choose Copy Slot for text and image without granting Accessibility | Clipboard receives the snapshot and no Accessibility prompt is needed. | ⬜ Not run | The unmodified development build copied exact synthetic text without an Accessibility prompt; a read-only AppKit check matched `V1.1 formal QA slot one 2026-08-13`. The image half was not repeated on the unmodified build, so the row remains incomplete. |
| Pinned Automatic Paste | Exercise enabled/authorized, disabled, and missing-permission cases from an external target app | Authorized paste dispatches once; other cases retain clipboard content and explain manual Command-V. | ⬜ Not run | TBD |
| Pinned local number keys | With History list focused press 1–9, then type digits in search and custom-text editing | List focus reuses the matching slot; text-entry focus receives digits and existing navigation/Command-K remains intact. | ⬜ Not run | TBD |
| Pinned global shortcuts | In Settings, enable representative slot shortcuts and create one conflict | Enabled shortcuts reuse the exact slot; the conflict appears inline only for that slot; the main History shortcut and other slots still work. Defaults remain all disabled. | ⬜ Not run | TBD |
| Pinned cleanup isolation | Pin text/image, delete source History, run retention/count/storage cleanup, and relaunch | Slot rows and slot-owned image copies remain usable. | ⬜ Not run | TBD |
| Clear one Pinned Slot | Clear a populated text slot and image slot separately | Only the chosen slot and its proven owned image asset are removed. | ⬜ Not run | Scoped QA Harness observation only: image slot 2 and text slot 1 were cleared separately, and the isolated `PinnedSlots` root had no remaining files. Formal Release-artifact execution remains required. |
| Clear all data | Settings -> Clear All Data -> confirm | History, images, Token usage, all Pinned Slots, and proven slot-owned files are removed; list and slot bar refresh. | ⬜ Not run | TBD |
| Launch at login | Enable setting, log out/in or restart | App starts automatically if setting remains enabled. | ⬜ Not run | TBD |

## Common App Copy Matrix

| App | Text Copy | Image Copy | Restore Back | Notes |
|---|---|---|---|---|
| Google Chrome | ⬜ Not run | ⬜ Not run | ⬜ Not run | TBD |
| Safari | ⬜ Not run | ⬜ Not run | ⬜ Not run | TBD |
| VS Code | ⬜ Not run | N/A | ⬜ Not run | Verify code text preserves content. |
| WeChat | ⬜ Not run | ⬜ Not run | ⬜ Not run | Use non-private test account/chat only. |
| DingTalk | ⬜ Not run | ⬜ Not run | ⬜ Not run | Use non-private test account/chat only. |

## Privacy And Safety Checks

| Scenario | Expected Result | Result | Evidence / Notes |
|---|---|---|---|
| Pause recording | New clipboard content is not saved while paused. | ⬜ Not run | TBD |
| Sensitive text | Password/token-like sample is skipped. | ⬜ Not run | TBD |
| Application Rules privacy gate | Content from an observed app with an enabled **Don't Record** rule is skipped for both text and images. | ⬜ Not run | TBD |
| Logs | Logs contain no full clipboard content or sensitive data. | ⬜ Not run | TBD |
| Local storage | History and images stay under app Application Support. | ⬜ Not run | TBD |

## V1.1 Application Rules

These scenarios validate the user-visible replacement for legacy Blocked Apps.
Use an isolated Release profile and synthetic, non-private clipboard content.
For upgrade cases, preserve copies of the pre-upgrade preferences and record only
rule metadata, screenshots, and payload-free logs. Foreground attribution is
best-effort; compare the observed application shown by the UI rather than
claiming the pasteboard identified the true origin. Leave every row as **Not
run** until a tester records the date, commit, app path, macOS version, locale,
steps, and direct result.

| Scenario | Steps | Expected Result | Result | Evidence / Notes |
|---|---|---|---|---|
| Fresh install default Record | Start with no Application Rules, copy synthetic text and an image from an identifiable external app | With recording active and other normal gates enabled, both changes remain eligible for capture; no rule is created implicitly. | ⬜ Not run | TBD |
| Enabled Don't Record | Add an enabled **Don't Record** rule for an external app, then copy synthetic text and an image from that observed app | Neither change is saved, and payload-free feedback/log evidence does not expose the copied text or image. | ⬜ Not run | TBD |
| Enabled Record | Change the same rule to **Record**, then copy allowed synthetic text and an image | Both changes continue through the normal content-type, validation, deduplication, and persistence gates. | ⬜ Not run | TBD |
| Missing and disabled rules | Test one app with no matching rule and one with its matching rule disabled | Both use default **Record** behavior without deleting the disabled rule. | ⬜ Not run | TBD |
| Pause overrides Record | Enable a **Record** rule, pause global recording, then copy text and an image from that app | Nothing is saved while paused. Resuming restores rule evaluation without changing the rule. | ⬜ Not run | TBD |
| Sensitive filter overrides Record | Enable a **Record** rule and sensitive filtering, then copy the approved synthetic sensitive fixtures from that app | Matching sensitive text is skipped; **Record** does not bypass sensitive filtering. | ⬜ Not run | Record fixture paths, not payloads. |
| Content-type gates after Record | With an enabled **Record** rule, disable text recording and then image recording while copying the corresponding synthetic content | The disabled content type is not saved; **Record** does not force persistence. | ⬜ Not run | TBD |
| Enabled legacy migration | Upgrade a profile containing an enabled legacy Blocked Apps entry and no corresponding new rule | One enabled **Don't Record** rule appears with preserved application identity, and capture remains blocked. | ⬜ Not run | Preserve pre/post preference evidence paths. |
| Disabled legacy migration | Upgrade a profile containing a disabled legacy Blocked Apps entry and no corresponding new rule | One disabled **Don't Record** rule appears with preserved application identity, but default **Record** behavior applies while it stays disabled. | ⬜ Not run | Preserve pre/post preference evidence paths. |
| Migration idempotence and later edits | After migration, edit the rule's name/action/enabled state, relaunch twice, and revisit Privacy settings | No duplicate appears and the user's newer rule values remain authoritative; the legacy preference remains retained through V1.1. | ⬜ Not run | TBD |
| Malformed new rules fail safe | In a controlled QA profile, provide malformed new-rule data while a valid enabled legacy block remains | The legacy application remains excluded, malformed data is not replaced with an empty rule list, and diagnostics contain no clipboard payload. | ⬜ Not run | Record controlled fixture and redacted log paths. |
| Add and normalize a manual rule | Enter a display name and Bundle ID with surrounding whitespace/case variation, add it, then attempt an equivalent duplicate | One normalized rule is stored; the duplicate is rejected with actionable localized feedback. | ⬜ Not run | TBD |
| Edit, enable, disable, and remove | Exercise every row control, relaunch after each persisted state, then remove the rule | Each valid change persists and takes effect; removal deletes only that rule and applications with no enabled match return to default **Record**. | ⬜ Not run | Record the exact remove interaction presented by the build. |
| Last external app while Settings is frontmost | Observe an external app, open Settings so MacPasteHistory is frontmost, then choose **Use Last External App** | The form proposes the previously observed external app, never MacPasteHistory itself. | ⬜ Not run | TBD |
| Two external applications | Copy synthetic content from two identifiable external apps and alternate their rules | Each clipboard change uses one observed foreground snapshot consistently for rule lookup and saved source metadata. | ⬜ Not run | Do not claim exact pasteboard origin. |
| Rapid focus change around copy | Change focus rapidly between external apps around a synthetic copy | Behavior follows the single observed foreground app, remains internally consistent, and the Privacy disclosure does not promise exact attribution. | ⬜ Not run | Record observed identity and timing without payload. |
| Unavailable external identity | In a controlled state with no valid last external app, choose **Use Last External App** | No rule is created; the UI gives an actionable explanation and leaves manual Bundle ID entry available. | ⬜ Not run | TBD |
| Three localized Privacy interfaces | Repeat add/edit/action/enable/remove, validation, and attribution-disclosure checks in English, Simplified Chinese, and Traditional Chinese | Labels, actions, errors, enabled state, and best-effort explanation are complete, readable, and accessibility-identifiable in all three languages. | ⬜ Not run | Record screenshot and accessibility-inspection paths. |

## V1.1 Tags And Smart Collections

These are user-visible organization workflows. Automated repository, search,
and ViewModel tests do not replace direct GUI evidence. Use synthetic History in
an isolated Release profile and leave every row as **Not run** until observed.

| Scenario | Steps | Expected Result | Result | Evidence / Notes |
|---|---|---|---|---|
| Tag entry points | Open **Manage Tags** from a representative text row, image row, and each detail view | Every entry point opens the same accessible management flow for the selected item. | ⬜ Not run | TBD |
| Create, reuse, attach, and detach | Create a valid Tag, attach it to both text and image History, then remove it from one item | Equivalent Tag input reuses one Tag; visible chips and search state update without changing either History payload. | ⬜ Not run | TBD |
| Tag validation and limit | Exercise blank, control-character, over-32-character, Unicode-equivalent, and 21st-distinct-Tag inputs | Invalid inputs and the 21st Tag are rejected with localized actionable feedback; the prior associations remain intact. | ⬜ Not run | Use synthetic names and record no clipboard payload. |
| Rename and confirmed delete | Rename a reused Tag, cancel deletion once, then confirm it | Rename updates associated rows/search; cancellation preserves everything; confirmation removes the Tag and associations but no History. | ⬜ Not run | TBD |
| Tag structured search | Search one quoted Tag, repeated distinct Tags, and a malformed Tag token | Valid repeated Tags use AND semantics; malformed input stays removable and never broadens to all History. | ⬜ Not run | TBD |
| Create and open Smart Collection | Save a valid named structured query, add newly matching History, and reopen the Collection | The saved Collection appears in the main-panel bar and dynamically includes the new match without copied membership. | ⬜ Not run | Scoped QA Harness observation only: a saved `tag:Work` Collection changed from one to two existing rows after attaching an equivalent Tag, but the required newly created matching History and formal Release artifact were not exercised. |
| Collection validation and failure | Exercise duplicate/blank/oversized definitions, malformed queries, and a controlled unsupported query version/provider failure | Save errors are actionable; persisted invalid/unsupported/failed execution shows no History and never falls back to an unfiltered list. | ⬜ Not run | Record controlled fixture and redacted error paths. |
| Edit, reorder, relaunch, and delete | Edit a Collection, move it up/down, relaunch, cancel delete once, then confirm | Definition and order persist; cancellation preserves it; confirmed deletion removes only the Collection definition. | ⬜ Not run | TBD |
| Organization cleanup boundaries | Delete/clean tagged History, delete a referenced Tag, then confirm Clear All Data | Ordinary cleanup does not treat Tags as protection; a deleted referenced Tag yields zero Collection matches; Clear All Data removes Tags, associations, and Collections with other managed data. | ⬜ Not run | TBD |
| Organization localization and accessibility | Repeat representative Tag and Collection flows in all three supported languages using keyboard and accessibility inspection | Controls, confirmation dialogs, validation, errors, focus, and labels remain usable in English, Simplified Chinese, and Traditional Chinese. | ⬜ Not run | Record evidence paths. |

## V1.0.2 Sensitive Filtering Regression

Use an isolated Release build and the two generated synthetic sensitive
fixtures. Unit tests and fixture hashes do not replace these GUI/manual results.

| Scenario | Expected Result | Result | Evidence / Notes |
|---|---|---|---|
| Default filtering | With no stored preference, **Filter sensitive content** is enabled. | ⬜ Not run | Record build, tester, date, macOS version, and screenshot path only. |
| Enabled fixture capture | Copy both sensitive fixtures while filtering is enabled. | ⬜ Not run | Both are skipped; record fixture paths, not payloads. |
| Cancel disable warning | Request disable, then cancel the unencrypted-database warning. | ⬜ Not run | Filtering remains enabled. |
| Confirm disable warning | Request disable and accept the unencrypted local SQLite risk. | ⬜ Not run | Filtering becomes disabled immediately. |
| Disabled exact capture | Recopy both fixtures, then search, open, and restore each item. | ⬜ Not run | Exact multiline text, URL, Chinese text, quotes, and Emoji are preserved. Record evidence paths only. |
| Disabled preference persistence | Quit and relaunch the same isolated build. | ⬜ Not run | Filtering remains disabled and capture behavior is unchanged. |
| Re-enable filtering | Re-enable filtering and recopy a matching fixture. | ⬜ Not run | Later matching text is skipped immediately. |
| Runtime logs | Review logs across every state above. | ⬜ Not run | No clipboard payload appears. Record redacted log path and review interval. |

## Enhanced Search, Actions And OCR

| Scenario | Expected Result | Result | Evidence / Notes |
|---|---|---|---|
| Structured search | `app:terminal type:shell docker`, `fav:true`, and `before:7d` produce expected tokens and results. | ⬜ Not run | TBD |
| Action panel layouts | Wide display keeps history and action panel visible; narrow display uses Back/overlay behavior. | ⬜ Not run | TBD |
| Action categories | JSON, URL, Base64, JWT, timestamp, SQL, shell and text actions produce expected local output. | ⬜ Not run | TBD |
| JWT warning | Unsigned JWT displays signature-not-verified warning and any expiry state. | ⬜ Not run | TBD |
| Editable chain | Base64 decode → JSON format can edit, move back and branch. | ⬜ Not run | TBD |
| Result attribution | Copy/direct-paste/save produce the expected reuse/paste counters and derived record. | ⬜ Not run | TBD |
| Manual OCR | Synthetic English/简体/繁體 image is only recognized after click, remains editable, then searchable after Save. | ⬜ Not run | TBD |
| Derived origin | Deleting an origin retains the derived summary and indicates missing source. | ⬜ Not run | TBD |

## V1.1 FTS5 Search V2

These are direct user-visible and recovery workflows. Automated unit, integration,
and 10k/50k/100k Release scale results do not replace this matrix. Use only
synthetic clipboard content in an isolated Release profile, record tester/date/
commit/macOS/build paths, and leave every row as **Not run** until observed.

| Scenario | Expected Result | Result | Evidence / Notes |
|---|---|---|---|
| Old-record indexed recall | A stable Latin literal present only beyond the former newest-500 window is displayed with unchanged Swift ranking. | ⬜ Not run | TBD |
| Structured-filter intersections | Indexed keywords combined with application, content type, favorite, date, and one or more Tags return only the expected intersection; ordinary and saved Smart Collection execution agree. | ⬜ Not run | TBD |
| Compatibility query classes | Short terms, Chinese, mixed scripts, Emoji/symbols, normalization-sensitive input, and fuzzy-only input retain documented newest-500 compatibility behavior without a false full-history claim. | ⬜ Not run | TBD |
| Rapid query replacement | Repeatedly replace a common query while pages are loading. | ⬜ Not run | Only the latest query may publish; the panel stays responsive. |
| OCR and derived updates | Save corrected OCR and create a derived item, then search their canonical text. | ⬜ Not run | Both become searchable without relaunch or duplicate index writes. |
| Delete and cleanup | Delete one match, run retention/count cleanup, then search again. | ⬜ Not run | Removed History is no longer searchable; unrelated History and Tags remain correct. |
| Clear All Data | Confirm Clear All Data, then repeat representative indexed and compatibility searches. | ⬜ Not run | No deleted History or index payload is returned; other documented clear behavior remains correct. |
| V6 to V7 upgrade | Upgrade an isolated pre-V7 database containing old, OCR, derived, Tag, empty, and null searchable-text rows. | ⬜ Not run | Base History remains intact, expected records are searchable, and the app remains in `DELETE` journal mode. |
| Detected missing/stale/extra state | Exercise each controlled derived-index inconsistency through the diagnostic UI or supported operator path. | ⬜ Not run | A recoverable payload-free category is shown without mutating base History. |
| Successful rebuild | Explicitly rebuild a controlled inconsistent index, quit/relaunch, and repeat searches. | ⬜ Not run | Search recovers and base History, Tags, Slots, and rules remain intact. |
| Failed or cancelled rebuild | Inject a supported rebuild failure/cancellation in the QA build. | ⬜ Not run | The prior committed database remains usable and no clipboard payload appears in errors or logs. |
| Unsupported FTS capability | Run the supported capability-failure QA fixture/build. | ⬜ Not run | Startup reports a recoverable Search V2 unavailability state without partial V7 schema or History loss. |
| Common-result memory and scrolling | Run the approved high-frequency 100k fixture and inspect Activity Monitor plus result navigation. | ⬜ Not run | Record peak RSS and responsiveness. PD-014 must be decided before this can satisfy the strict bounded-memory gate. |

## V1.0.5 → V1.1.0 Upgrade Evidence

Use a real V1.0.5 installation and the Developer ID signed, notarized, EdDSA-signed
formal update. A synthetic fixture, direct app replacement, or ad-hoc build is not
valid evidence for this section. Record the source installation path, pre/post
counts, timestamps, screenshots or logs that contain no clipboard payloads, and
the tester for every passed row.

Automated migration evidence is deliberately narrower than the manual matrix.
`V11UpgradeEvidenceTests` uses a synthetic, source-attributed V1.0.5 V4 database,
preferences, and local credential-presence fixture; verifies immutable-baseline
copies, V5/V6/V7 convergence, unavailable-FTS fallback/retry, stage rollback,
reopen behavior, integrity, and foreign keys; and writes no clipboard payload to
evidence. Each focused test writes a payload-free machine record when the
`MACPASTE_HISTORY_UPGRADE_EVIDENCE_DIR`, run ID, and candidate commit environment
are present. Collect the four migration/reopen identifiers plus the cleanup-
ownership test identifier from the
`MacPasteHistoryTests` target and their retained result bundle, then verify the
produced directory with:

```bash
scripts/collect-v1-1-upgrade-evidence.sh \
  --xcresult /absolute/absent/path/to/new-focused-upgrade-tests.xcresult \
  --output-dir /absolute/path/to/v1.1-upgrade-evidence \
  --candidate-commit <40-character-candidate-commit>
scripts/verify-v1-1-upgrade-evidence.sh \
  --expected-commit <40-character-candidate-commit> \
  /absolute/path/to/v1.1-upgrade-evidence
```

Production collection and verification always use `/usr/bin/xcrun`; tool
substitution is restricted to explicitly marked shell-test fixtures. The
collector requires a clean exact candidate commit, creates a unique run ID,
runs the five focused tests itself, and requires both values in every retained
XCTest attachment. It rejects old/pre-existing xcresults, mixed test runs,
mixed actual or contract baseline checksums, mismatched source or candidate
commits, wrong test identifiers, and payload-shaped fields. The formal verifier
re-exports the four migration/reopen attachments and the cleanup-ownership
attachment, then verifies the canonical artifact manifest;
summaries copied outside the retained xcresult are not independent evidence.

This automated evidence proves database migration, preference preservation, and
local credential presence only. It does not prove GUI behavior, Sparkle download,
signature validation, application replacement, restart, or the formal installed
upgrade. Consequently, every manual row below remains **Not run** until direct
evidence from the exact release candidate exists.

| Scenario | Expected Result | Result | Evidence / Notes |
|---|---|---|---|
| V1.0.5 baseline captured | Installed app reports V1.0.5 (7) and pre-upgrade history, favorites, settings, and shortcut values are recorded. | ⬜ Not run | TBD |
| Manual update check | Check for Updates reaches the fixed HTTPS appcast and offers V1.1.0 (9). | ⬜ Not run | TBD |
| Automatic update prompt | Sparkle's scheduled check offers the same signed V1.1.0 update without a second updater instance. | ⬜ Not run | TBD |
| Download, install, and restart | Sparkle downloads, verifies, replaces, and restarts the app as V1.1.0 (9). | ⬜ Not run | TBD |
| History and favorites preserved | Post-upgrade history count and favorite state match the recorded V1.0.5 baseline. | ⬜ Not run | TBD |
| Settings and shortcut preserved | Sensitive-filter preference, other settings, and configured shortcut match the recorded V1.0.5 baseline. | ⬜ Not run | TBD |

### Update Failure And Cancellation Evidence

Run these cases only with a real installed V1.0.5 and controlled update inputs.
Synthetic XML/archive fixtures used by shell tests are not release evidence.

| Scenario | Expected Result | Result | Evidence / Notes |
|---|---|---|---|
| Network unavailable | Update check reports a recoverable failure. | ⬜ Not run | V1.0.5 remains usable and data is unchanged. |
| HTTP 404 | Missing appcast or enclosure is reported without replacement. | ⬜ Not run | Record controlled HTTPS URL and redacted evidence path. |
| Malformed appcast | Sparkle rejects invalid XML/metadata. | ⬜ Not run | V1.0.5 remains installed. |
| Invalid EdDSA signature | Sparkle refuses installation. | ⬜ Not run | V1.0.5 remains usable; no bundle replacement occurs. |
| Invalid code signature | Sparkle refuses installation. | ⬜ Not run | History and settings remain unchanged. |
| User cancellation | Cancel download or installation. | ⬜ Not run | Current app and data remain unchanged. |

## Decision

| Item | Value |
|---|---|
| Ready for distribution? | ⬜ No |
| Blocking issues | PD-011 is V1.0.5 history and does not waive V1.1 signing or notarization. Genuine V1.1 EdDSA artifact verification, all GUI/manual QA, the real V1.0.5 → V1.1.0 upgrade, cross-device coverage, and public-feed evidence are not yet recorded. |
| Follow-up issues | Obtain explicit user approval for the exact release assets and each remote GitHub publication action after all local gates pass. |
| Approver | TBD |
