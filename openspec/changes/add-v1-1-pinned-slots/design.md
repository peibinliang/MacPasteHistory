## Context

The current database has migrations V1–V4, History images are cleanup-managed, `PasteCoordinator` assumes a History-oriented request, and the Carbon shortcut service owns one global hot key. See proposal.md and the capability spec for user behavior.

## Goals / Non-Goals

**Goals:**

- Reserve migration V5 for durable slot metadata and snapshot state.
- Make repository operations safe against silent or partial replacement.
- Keep slot reuse on the shared paste path and make non-History attribution explicit.
- Keep slot images valid independently of History cleanup.

**Non-Goals:**

- Snippet Library, templates, Paste Queue, arbitrary slot counts, or cloud synchronization.
- A second paste implementation or unreviewed Accessibility workaround.

## Decisions

### V5 stores one row per populated slot

Create `pinned_slots` with `slot_number INTEGER PRIMARY KEY CHECK(slot_number BETWEEN 1 AND 9)`, snapshot kind/content metadata, nullable source kind/source identifier for provenance only, owned image paths/metadata, usage timestamps, and created/updated timestamps. Empty slots are absent rows. This is simpler and safer than nine nullable singleton rows or UserDefaults blobs, and it supports transactional uniqueness and migrations.

### Snapshot assets have their own storage root

Text is stored in the row. Image assignment first writes validated temporary original/thumbnail files under a `PinnedSlots` Application Support root, then commits paths and atomically promotes assets. Replacement/delete cleans only paths proven to be canonical children of that root. Reusing History paths was rejected because normal cleanup would break slots; keeping image blobs in SQLite was rejected to avoid database bloat.

### Replacement intent is a repository precondition

Repository assignment accepts an expected state/replacement authorization and performs compare-and-replace in one transaction. UI confirmation supplies the authorization, but stale or non-UI callers cannot silently overwrite a slot. Asset staging is cleaned on rollback; the old row/assets remain until the new transaction commits.

### Paste requests describe a reusable source

Generalize paste attribution from mandatory `historyID` to a typed optional source (`history`, `slot`, future sources) while retaining existing History accounting. Slot copy/paste updates slot usage exactly once and uses the same `PasteCoordinator` outcomes. This avoids fake History IDs and prepares the existing coordinator for planned sources without implementing those sources.

### Keyboard behavior is layered

Number keys operate on slots while the main panel is active. Global per-slot shortcuts are registered through a multi-registration extension of the existing conflict-reporting service and are disabled individually on conflict; they never replace the main panel shortcut. Default global bindings must use a reviewed modifier namespace and remain user-configurable before release.

### Cleanup boundaries are separate services

Ordinary History cleanup never enumerates the slot root. Confirmed Clear All Data invokes the slot repository and image store in the same coordinated deletion workflow. Orphan reconciliation uses the existing conservative canonical-path/age principles and never deletes uncertain files.

## Risks / Trade-offs

- [Nine global shortcuts increase conflicts] → Keep panel-local access always available, register independently, and surface exact conflict state.
- [Crash between asset and row operations can orphan files] → Stage atomically and add conservative slot-asset reconciliation.
- [Database rollback cannot restore an already deleted file] → Delete superseded assets only after the replacement transaction commits.
- [Pinned images increase storage outside History caps] → Report slot storage separately and bound individual snapshots; do not let ordinary cleanup erase user-pinned data.

## Migration Plan

1. Apply append-only V5 inside the existing migration transaction; do not modify V1–V4.
2. Create the slot storage root lazily with canonical-path and permission checks.
3. Existing databases start with nine empty logical slots; no History is auto-pinned.
4. A failed migration rolls back schema/version recording. Downgrading binaries ignore the new table and slot directory without deleting them.
