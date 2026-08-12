## Why

Clipboard history helps users recover recent content, but frequently reused values still require repeated searching and can disappear when ordinary history is cleared. V1.1 needs a small, predictable set of persistent slots so users can keep important text or images immediately available from the main clipboard workflow.

## What Changes

- Add nine fixed Pinned Slots, numbered 1 through 9, with at most one item in each slot.
- Allow users to pin a stable snapshot of an existing text or image History item, or enter custom text directly into a slot. Snippet Library integration is outside this change and remains a V1.2 concern.
- Keep slot snapshots independent from their source History records and image files so clearing or expiring ordinary History does not invalidate pinned content.
- Require explicit confirmation before replacing an occupied slot; never overwrite pinned content silently.
- Add a lightweight Pinned area to the main panel with slot identity, content preview, empty-state treatment, and management actions.
- Provide keyboard-accessible per-slot actions to copy content or request automatic paste. Route both text and image reuse through the existing `PasteCoordinator` so Automatic Paste readiness, Accessibility permission handling, target activation, clipboard-only fallback, feedback, and usage semantics remain consistent.
- Support explicit slot clearing and include pinned data in the product's intentional all-data deletion boundary without coupling it to ordinary History cleanup.

## Capabilities

### New Capabilities

- `pinned-slots`: Nine persistent text-or-image snapshot slots with custom-text entry, confirmed replacement, main-panel access, and coordinated copy or automatic-paste actions.

### Modified Capabilities

None.

## Impact

- Adds an independently persisted slot model and repository, including durable storage for pinned image snapshots and migration coverage for existing databases.
- Affects the main panel, History item actions, keyboard command handling, dependency assembly, and localized strings.
- Reuses `PasteCoordinator`; it does not introduce a second clipboard, Accessibility, or automatic-paste implementation.
- Requires tests for slot numbering and uniqueness, text/image snapshot durability, occupied-slot confirmation, custom text, ordinary History cleanup independence, explicit deletion, keyboard actions, and paste fallback behavior.
- Does not add Tags, Smart Collections, App Rules, FTS5 Search V2, Snippet Library, templates, or Paste Queue.
