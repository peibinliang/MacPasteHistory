## Purpose

Pinned Slots keep a small numbered set of frequently reused text or image content durable, predictable, and immediately available independently of ordinary clipboard-history cleanup.

## ADDED Requirements

### Requirement: Nine durable numbered slots
The system SHALL expose exactly nine persistent slots numbered 1 through 9, each of which is empty or contains one stable snapshot.

#### Scenario: Slots survive relaunch
- **WHEN** the user assigns content to a slot and relaunches the application
- **THEN** the same slot number and snapshot remain available

#### Scenario: Invalid slot is rejected
- **WHEN** a caller attempts to address a slot outside 1 through 9
- **THEN** the system rejects the operation without changing any slot

### Requirement: Text, image, and custom-text snapshots
The system SHALL allow a text or image History item, or bounded non-blank custom text, to be stored as an independent slot snapshot.

#### Scenario: Source History is cleaned
- **WHEN** ordinary History cleanup later removes the source record and its files
- **THEN** the slot snapshot remains usable with identical content

#### Scenario: Image snapshot owns its data
- **WHEN** an image History item is assigned to a slot
- **THEN** the slot uses an independently managed image asset rather than a cleanup-sensitive History file reference

### Requirement: No silent replacement
The system MUST require an explicit replacement decision before changing an occupied slot and SHALL enforce that decision beyond the presentation layer.

#### Scenario: Replacement is cancelled
- **WHEN** the user declines replacement of an occupied slot
- **THEN** the existing slot remains byte-for-byte unchanged and no orphan asset is created

#### Scenario: Confirmed replacement succeeds atomically
- **WHEN** the user confirms replacement and the new snapshot is valid
- **THEN** the slot changes atomically and the superseded slot-owned asset is safely removed

### Requirement: Pinned area and management
The system SHALL show a keyboard-accessible Pinned area in the main panel with slot number, bounded preview, empty state, assign/edit, and clear actions.

#### Scenario: Empty slot is visible
- **WHEN** a slot has no snapshot
- **THEN** the Pinned area identifies that numbered slot as empty without showing stale content

#### Scenario: Clear one slot
- **WHEN** the user clears a populated slot
- **THEN** only that slot and its owned assets are removed

### Requirement: Consistent copy and paste behavior
The system SHALL route slot reuse through the shared clipboard and automatic-paste policy, including Accessibility gating, target activation, clipboard-only fallback, user feedback, cancellation, and exact-once usage attribution.

#### Scenario: Copy a slot
- **WHEN** the user requests a slot copy
- **THEN** its text or image snapshot is written to the clipboard without requiring Accessibility permission

#### Scenario: Automatic paste lacks permission
- **WHEN** the user requests slot automatic paste without required Accessibility permission
- **THEN** the snapshot remains on the clipboard and the system presents the manual paste fallback without claiming automatic paste succeeded

#### Scenario: Keyboard slot action conflicts
- **WHEN** a slot keyboard action cannot be registered or conflicts with another shortcut
- **THEN** the system reports the conflict and leaves existing working shortcuts unchanged

### Requirement: Explicit deletion boundaries
The system SHALL exclude slots from ordinary History retention, count, and storage cleanup but SHALL remove slot records and owned assets during the confirmed Clear All Data operation.

#### Scenario: Ordinary cleanup runs
- **WHEN** History cleanup evicts records or image files
- **THEN** no populated slot is cleared or invalidated

#### Scenario: Clear All Data is confirmed
- **WHEN** the user confirms Clear All Data
- **THEN** all slot records and owned slot assets are removed together with other managed application data
