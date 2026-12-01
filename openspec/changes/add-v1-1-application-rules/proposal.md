## Why

The existing Blocked Apps setting can only express a deny list, even though the capture pipeline already needs a single, explainable policy decision for every source application. V1.1 should establish Application Rules as the extensible privacy model while preserving every existing blocked-app choice and making the limits of macOS foreground-app attribution clear to users.

## What Changes

- Replace the Blocked Apps concept with **Application Rules** and support exactly two first-version actions: **Record** and **Don't Record**.
- Migrate every existing blocked-app entry losslessly to a matching **Don't Record** rule; applications without an explicit rule continue to use the normal recording path, so an upgrade does not broaden capture from previously blocked sources.
- Evaluate capture decisions in the explicit order **Global Pause > Application Rule > Sensitive Filter > Normal Capture**. Pause always stops capture, an application rule decides whether processing continues, and sensitive filtering still applies to content allowed by a **Record** rule.
- Move rule management into **Privacy / Application Rules**, with clear application identity, current action, add/edit/remove controls, and privacy-oriented explanations of how each action affects future captures.
- State in the UI and privacy documentation that source attribution is best-effort: macOS pasteboard data does not identify the originating application, so the app uses the foreground application observed for the capture and cannot guarantee correct attribution if focus changes around the copy event.
- Preserve current local-only privacy behavior and ensure policy decisions and diagnostics do not log clipboard payloads.
- Deliberately defer Retention, Preferred Content Type, Temporary, Encrypted, and other future per-application policies; this change must not add placeholder behavior or storage semantics for them.

## Capabilities

### New Capabilities

- `application-rules`: Per-application **Record** / **Don't Record** capture policy, deterministic policy precedence, lossless migration from Blocked Apps, and best-effort source-attribution disclosure.

### Modified Capabilities

- `add-privacy-and-security-controls`: Replace the Blocked Apps privacy control with Application Rules while preserving prior deny-list behavior and integrating it with pause and sensitive-content filtering.

## Impact

- Affects the capture policy path around `ClipboardMonitor`, foreground-source snapshots, privacy services, persisted settings, settings view models, and the Privacy settings UI.
- Requires a backward-compatible settings migration from the existing blocked-app identifiers to **Don't Record** rules, including idempotent upgrade and restart coverage with no loss or silent weakening of old choices.
- Requires tests for both rule actions, missing-rule defaults, the full precedence matrix, source-app focus races, migration, malformed persisted entries, and settings add/edit/remove behavior.
- Requires localized Privacy / Application Rules copy plus updates to the user guide, privacy policy, architecture/development documentation, changelog, and release QA.
- Adds no network access and no new handling for retention, preferred content type, temporary history, encryption, or other deferred rule actions.
