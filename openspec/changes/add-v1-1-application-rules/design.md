## Context

The current capture path reads pause state and a structured `blockedApps` JSON value from `UserDefaults`, snapshots `NSWorkspace`'s frontmost application, checks enabled blocked entries, and then applies sensitive filtering before persistence. SQLite stores captured source metadata but does not own privacy settings. See `proposal.md` and the two delta specs for the behavioral contract.

The pasteboard does not expose the application that produced its contents. Foreground attribution is therefore best-effort and can be wrong when focus changes near the copy event. Opening Settings also makes this app frontmost, so a direct foreground lookup there commonly selects the wrong application.

## Goals / Non-Goals

**Goals:**

- Introduce one testable policy decision for pause, application rules, sensitive filtering, and normal capture.
- Preserve every valid legacy blocked-app choice across upgrade, restart, repeated migration, and malformed new data.
- Keep settings persistence outside SQLite and make rule identity deterministic.
- Prevent Settings from selecting this app when offering the most recently used external application.

**Non-Goals:**

- No retention, preferred-content, temporary, encrypted, or other future rule actions.
- No claim of exact source attribution and no new macOS permission or background application tracking.
- No SQLite schema or migration-version change.

## Decisions

### 1. Persist versioned Codable rules in UserDefaults

Add a dedicated application-rules key containing a versioned Codable envelope and rule records with normalized bundle ID, display name, `record`/`dontRecord` action, enabled state, and timestamps. Continue reading the legacy `config.blockedApps` key for migration and fallback. This is application configuration, so storing it beside current settings avoids an unnecessary SQLite migration and repository coupling.

Alternative considered: a new SQLite table. Rejected because rules are small configuration data already owned by `UserDefaults`, and database versioning would add deployment and rollback risk without a query or scale benefit.

### 2. Normalize identity at every boundary

Trim surrounding whitespace and lowercase bundle identifiers before validation, deduplication, persistence, lookup, and migration comparison. Preserve a user-facing display name separately. A single rule per normalized identifier avoids case-variant duplicates and produces stable matching.

Alternative considered: exact-string matching. Rejected because manually entered and system-provided identifiers could represent the same app with different casing or whitespace.

### 3. Make legacy migration additive and idempotent

On read, decode the new envelope. For each valid legacy `BlockedAppEntry` lacking a normalized rule, create a `dontRecord` rule while preserving display name, timestamps where representable, and `isEnabled`, including disabled entries. Existing new rules win so rerunning migration never reverts later user edits. After successfully encoding the merged result, keep the legacy key during v1.1 as a rollback/fail-safe source rather than destructively deleting it.

Alternative considered: overwrite the new list from legacy data and delete the old key. Rejected because it is not restart-safe, loses post-migration edits, and removes the safe fallback.

### 4. Fail safely without inventing broad policy

If the new envelope is absent, migrate legacy data. If it is malformed, do not replace it with an empty encoded list. Re-evaluate valid enabled legacy entries as `dontRecord` so corruption cannot expand capture for previously blocked applications; ignore invalid individual identities and surface a non-payload diagnostic. With no matching valid new or legacy entry, use the documented default `record` action.

Alternative considered: treat all malformed data as either “record everything” or “block everything.” Both are rejected: the first weakens established choices, while the second invents restrictions unrelated to user intent.

### 5. Centralize policy precedence

Return a small capture-policy result/reason from one policy boundary: global pause first; then the normalized application rule; then sensitive filtering for text; then existing content-type and normal persistence behavior. `record` means “continue,” not “force save,” so it never bypasses pause, sensitive detection, format settings, validation, or deduplication. `dontRecord` stops before payload inspection where possible.

Alternative considered: retain independent checks scattered through the monitor. Rejected because ordering becomes implicit and a future action could accidentally bypass a privacy gate.

### 6. Track the last external application for Settings

The source provider maintains a best-effort `lastExternalApplication` snapshot whenever a valid foreground application differs from this app's normalized bundle ID. The capture pipeline snapshots the observed application once per pasteboard change and uses that same value for both policy and saved metadata. Settings' “add current app” action uses `lastExternalApplication`; if unavailable, it explains the limitation and retains manual bundle-ID entry rather than adding itself.

Alternative considered: querying `frontmostApplication` when the Settings button is clicked. Rejected because Settings has already made this app frontmost.

### 7. Disclose and constrain attribution and diagnostics

Privacy UI and documentation state that pasteboard origin is unavailable and that the observed foreground application may be wrong during focus races. Logs contain only decision category and normalized bundle identifier when needed, never clipboard payloads. Rule data stays local in `UserDefaults`.

## Risks / Trade-offs

- [Foreground attribution can race with focus changes] → Snapshot once per change, use it consistently, and disclose the limitation instead of claiming certainty.
- [Keeping the legacy key duplicates configuration temporarily] → Treat new valid rules as authoritative and use legacy data only for additive migration or malformed-data deny fallback; cover restart and repeated migration in tests.
- [Malformed individual rules may be ignored] → Validate normalized identities and actions independently, retain valid entries, emit payload-free diagnostics, and preserve valid legacy denies.
- [Default `record` can capture unknown-source content] → This preserves current behavior; pause and sensitive filtering remain higher/later mandatory gates, and no-source attribution is disclosed.

## Migration Plan

1. Ship the new Codable envelope and dual-read migration while continuing to write only the new application-rules key.
2. On first access, normalize and add missing legacy entries as `dontRecord`, preserving enabled state; atomically persist the merged envelope before using it as authoritative.
3. Keep the legacy key unchanged through v1.1 so downgrade remains possible and malformed new data cannot weaken old enabled blocks.
4. Verify fresh install, enabled and disabled legacy entries, case-variant duplicates, user edits followed by relaunch, repeated migration, malformed envelope, and downgrade behavior.
5. Roll back by returning to the prior binary; because no SQLite version changes and the legacy key remains intact, its blocked-app behavior remains available.
