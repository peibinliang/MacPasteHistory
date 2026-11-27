## Context

See `proposal.md` for motivation and `specs/v1-1-release-candidate/spec.md`
for the behavioral contract. V1.1 integrates Pinned Slots (V5), Tags and Smart
Collections (V6), Application Rules, and FTS5 Search V2 (V7) on
`release/v1.1`. The approved V1.1 bundle version is `1.1.0 (8)`. The existing
V1.0.5 ad-hoc waiver is version-specific and cannot authorize V1.1
distribution.

## Goals / Non-Goals

**Goals:**

- Create a traceable internal RC from one clean commit and one verified
  Universal Release application.
- Keep version alignment, ZIP/manifest, DMG, isolated update verification,
  readiness aggregation, manual and product gates, QA, and review separately
  verifiable.
- Preserve clear evidence boundaries so a failed or missing gate cannot become
  a release pass through aggregation.

**Non-Goals:**

- Publishing an artifact, changing the public feed, merging to `main`, creating
  or moving a tag, pushing commits or tags, or creating a GitHub Release.
- Reusing or renaming an RC artifact as a final build.
- Rewriting historical RED/GREEN chronology, Git history, timestamps, or old
  checkboxes to manufacture evidence.

## Decisions

### 1. Final-compatible metadata, commit-scoped identity

Set the candidate bundle metadata to `1.1.0 (8)`. Place candidate identity in
the source commit, artifact names, manifests, and QA-session directory rather
than `CFBundleShortVersionString` or `CFBundleVersion`. This preserves the
final-version upgrade contract while avoiding a prerelease bundle identity that
would differ from the final application. Final artifacts are rebuilt from the
approved clean `main` commit and omit the `rc.<short-sha>` suffix.

### 2. Explicit artifact boundary and verification chain

The packaging entry point accepts one physical application and one new explicit
output directory. It rejects ambiguous discovery, symlinks, unsafe nesting,
dirty source, pre-existing outputs, and identity mismatch. ZIP, DMG, checksums,
notes, manifest, and QA references identify the same commit and app checksum.
The DMG and ZIP are independently verified for application identity,
version/build, universal architecture, signature state, checksum, and safe
contents. Internal ad-hoc validation remains visibly non-distributable; formal
Developer ID and notarization checks remain separate strict-final gates.

### 3. Isolated, source-attributed upgrade evidence

Upgrade work uses an isolated local HTTPS appcast and a copied V1.0.5 baseline.
Each retry receives a new copy. Evidence covers data preservation; V5/V6/V7
convergence; Application Rules preference migration; capability fallback and
retry; restart and failure handling; and retained, payload-free diagnostics.
The public `docs/appcast.xml`, public feed, existing release directories, and
the authoritative baseline are not mutation targets.

### 4. Readiness only aggregates named gate results

The readiness report consumes separately verified artifacts, upgrade evidence,
the release change and four V1.1 feature changes, coverage, scale, build,
supported macOS, manual QA, product decisions, signing/notarization, and
independent QA/reviewer reports. It reports every missing or failed gate by
name. A waiver applies only to its stated gate and cannot imply that another
gate passed.

### 5. Product decisions and external actions stay explicit

Tasks keep PD-014 through PD-018 open until evidence or a decision resolves
each one. Manual QA, Developer ID signing, notarization, merge, tag, push,
artifact upload, GitHub Release, and public appcast remain explicit tasks.
Merge to `main`, final tag creation, push, GitHub Release publication, artifact
upload, and public appcast modification require separate user authorization at
execution time.

## Risks / Trade-offs

- [A final-looking bundle can be mistaken for a published release] → Candidate
  names, manifest status, QA records, readiness state, and strict-final checks
  must all identify it as internal until formal gates and authorization exist.
- [A packaging or migration failure can damage evidence] → Use immutable
  commit-scoped output, isolated baseline copies, atomic artifact publication,
  and quarantined rejected outputs.
- [Indirect evidence may mask incomplete manual or product gates] → Require
  direct evidence or a gate-specific explicit waiver; preserve `Not run` and
  unresolved-decision state in reports.
- [Supported macOS or signing infrastructure may be unavailable] → Keep the
  named gate blocked unless an explicit decision changes its scope; do not
  convert unavailability into a pass.

## Migration Plan

1. Align application and verifier metadata to `1.1.0 (8)` while retaining
   historical V1.0.x references only in historical locations.
2. Build and verify immutable ZIP/manifest and DMG candidate tooling from one
   explicit app and clean release commit.
3. Add isolated V1.0.5-to-V1.1.0 upgrade evidence and make readiness consume
   it alongside the automated, manual, decision, signing, QA, and review gates.
4. Document the operator path and execute local candidate verification without
   any public or external release action.
5. After all gates and separate authorization, merge, rebuild from clean
   `main`, reverify final artifacts, and perform each final publication action
   only under its own explicit authorization.

## Open Questions

PD-027 asks whether the isolated HTTPS installed-update rehearsal may route a
re-signed V1.0.5 QA copy to localhost, with its code-identity limitation
explicitly disclosed, or must preserve the original published app identity
through another approved isolation method. Neither a generated loopback XML
nor database-only migration tests settle this installed-client question.
PD-014 through PD-018, signing/notarization, and final publication
authorization remain explicit release gates rather than deferrable design
questions.
