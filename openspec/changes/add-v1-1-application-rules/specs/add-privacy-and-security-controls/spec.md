## ADDED Requirements

### Requirement: Privacy Gates Use Application Rules
The system SHALL expose Application Rules as the per-application privacy control and SHALL apply them between global pause and sensitive-content filtering without weakening existing local-only storage, cleanup, or payload-free logging behavior.

#### Scenario: Privacy controls allow a capture
- **WHEN** recording is active, the effective application action is **Record**, and enabled sensitive-content filtering permits the content
- **THEN** the content remains eligible for the existing local capture and cleanup behavior.

#### Scenario: Application rule rejects a capture
- **WHEN** the effective application action is **Don't Record**
- **THEN** copied text and images from the observed source application are not saved.

## REMOVED Requirements

### Requirement: Blocked Apps
**Reason**: Application Rules replace the deny-list-only control with explicit **Record** and **Don't Record** actions while retaining the same privacy boundary.

**Migration**: Convert each valid legacy blocked-app entry to a matching **Don't Record** rule, preserving its display name and enabled or disabled state; retain legacy deny behavior as a fail-safe if new rule data is malformed.

