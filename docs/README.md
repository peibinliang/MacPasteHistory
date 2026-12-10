# 粘易 Docs

This directory records project architecture, development decisions, database design, changelogs, testing notes, and release preparation.

Core development must keep these documents synchronized with code changes. See `AI_CODING_RULES.md` for the full documentation requirements.

## Changelogs & Release Notes

- `changelog/CHANGELOG_ZH.md`: code-verified Chinese changelog covering `v1.0.0` through `v1.1.6` and SQLite Schema V1–V7 evolution.
- `changelog/CHANGELOG.md`: Keep-a-Changelog formatted English release history (`v1.0.0` – `v1.1.6`).
- `release/V1.1.6-release-notes.md`: release notes for `v1.1.6 (Build 16)` scrolling capture 8-frame pool exhaustion fix, non-hijacking Auto Scroll, lossless `32BGRA` 1:1 pixel sharpness, and `64,000 px` max height update.
- `release/V1.1.5-release-notes.md`: release notes for `v1.1.5 (Build 15)` 60 FPS live-stream scrolling capture, multi-peak high-speed stitching, and PixPin-style Auto Scroll update.
- `release/V1.1.4-fix-release-notes.md`: release notes for `v1.1.4-fix (Build 14)` exclusive hotkey conflict detection, low-conflict screenshot defaults, and multi-display/4K scrolling capture coordinate precision hotfix.
- `release/V1.1.4-release-notes.md`: release notes for `v1.1.4 (Build 13)` Screenshot Workbench, Scrolling Long Capture, Retina Annotations/Mosaic, Pin-to-Screen, and custom AI Role Prompts update.
- `release/V1.1.3-release-notes.md`: release notes for `v1.1.3 (Build 12)` inline selected-text AI translation update.
- `release/V1.1.2-release-notes.md`: release notes for `v1.1.2 (Build 11)` inline selected-text AI polishing update.
- `release/V1.1.1-release-notes.md`: release notes for `v1.1.1 (Build 10)` Developer ID signing update.
- `release/V1.1-release-notes.md`: bilingual feature release notes and boundary notes for `v1.1.0`.

## User, Architecture & Privacy Docs

- `user-guide.md`: end-user usage guide for the current app.
- `feature-list.md`: production-aligned feature and safety boundary list for `v1.1.1`.
- `privacy-policy.md`: local-first privacy policy for release review.
- `architecture/overall-architecture.md`: layered Swift/SwiftUI/AppKit module architecture.
- `database/schema.md`: SQLite schema design and migrations.
- `roadmap/V1.0-V1.4-PRODUCT_ROADMAP.md`: multi-milestone product roadmap from V1.0 through V1.4.

## Release Engineering & Development Notes

- `release/RELEASE_PREP_GUIDE.md`: release build, signing, QA, and distribution checklist.
- `release/local-release-environment.md`: local machine, Xcode, signing, and common-app availability snapshot.
- `development/appearance-and-smart-actions.md`: appearance preference, smart classification, action visibility mapping, and test design.
- `development/automatic-paste-and-ai-configuration.md`: default-off automatic paste, DeepSeek model and translation configuration, local AI credential storage, and token accounting.
- `development/crash-and-lag-hotfix.md`: V1.0.6 background serial capture, `PreviewImageCache`, and regex backtracking hotfix notes.
