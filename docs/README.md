# 粘易 Docs

This directory records project architecture, development decisions, database design, testing notes, and release preparation.

Core development must keep these documents synchronized with code changes. See `AI_CODING_RULES.md` for the full documentation requirements.

## Product And Implementation Plans

- `superpowers/specs/2026-08-05-enhanced-search-and-content-actions-prd.md`: approved product and technical requirements for enhanced search, developer content actions, capture events, derived records, and manual OCR.
- `superpowers/plans/2026-08-05-enhanced-search-and-content-actions-implementation-plan.md`: Loop-based Codex implementation plan with task dependencies, file-level changes, test-first steps, commits, and release gates.

## User And Release Docs

- `user-guide.md`: end-user usage guide for the current app.
- `feature-list.md`: concise production-aligned feature and boundary list, including V1.1 Pinned Slots, Tags, and Smart Collections.
- `privacy-policy.md`: local-first privacy policy draft for release review.
- `release/V1.1-release-notes.md`: bilingual candidate release notes and explicit remaining manual-release gates for V1.1.
- `release/RELEASE_PREP_GUIDE.md`: release build, QA, and store-preparation checklist.
- `release/local-release-environment.md`: current machine, Xcode, signing, and common-app availability snapshot.

## Current Development Notes

- `development/appearance-and-smart-actions.md`: appearance preference, smart classification, action visibility mapping, configuration, privacy, and test design.
- `development/automatic-paste-and-ai-configuration.md`: default-off automatic paste, DeepSeek model and translation configuration, local AI credential storage, remote privacy boundary, and token accounting.
