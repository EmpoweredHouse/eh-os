<!--
The first line says what this belongs to; keep one of them:
  Closes #N      the pull request that finishes an issue's work (a step, a follow-up)
  Part of #N     an earlier pull request of the same issue
  No issue: …    a change that needs none, and why (a typo, a dependency bump)
-->
Closes #

## What

<!-- What changes, in a few sentences. -->

## Why

<!-- The problem, or the decision this implements. -->

## Changelog

<!-- The line added under `## [Unreleased]` in CHANGELOG.md, or, for a change no user of EHOS can
see, a line `No changelog: <why>` (D-91; the Changelog check reads it). -->

## How it was tested

<!-- Tests added or changed, and anything checked by hand, with its result. -->

## Review

<!-- What each of the two reviews found and what happened to each finding (ehos-dev:pre-pr-review), with the
follow-ups filed, or that the change is documentation only. -->

## Traceability

<!-- Decisions, requirements and tests this serves: D-xx, REQ-xx, FM-xx, P-x. Write "none" if none. -->

- [ ] `mix precommit` passes
- [ ] Documentation that describes this behaviour is updated in this pull request
- [ ] A decision that is costly to reverse has a record in `docs/adr/`
- [ ] A step's row in its plan says ◐ or ☑ and links this pull request
