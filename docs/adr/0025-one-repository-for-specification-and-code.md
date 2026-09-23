---
status: accepted
date: 2026-09-23
decision-makers: [Emil]
---

# D-25 · The specification and the code of EHOS live in one repository

## Context and problem statement

Until now this repository held only the specification: vision, requirements, architecture, the
decision record, testing and the roadmap. Implementation of EHOS starts now, and the code needs a
home. [BUILDING.md](../BUILDING.md) makes the documentation the source of truth for product and
engineering, which only holds if a change to one can be reviewed next to the other.

`ehos-contract` (formerly `pns_prototype`) is a different kind of thing: a library that a client's
application pulls in through Mix, released on its own schedule. It is not part of this question.

## Decision drivers

1. A pull request that changes behaviour can change the specification it implements in the same
   review.
2. The layout is the one an Elixir developer expects, so tools, CI and editors work without
   configuration.
3. The specification stays readable as a set of documents, including in Obsidian.

## Considered options

1. A new, separate repository for the code.
2. This repository, with the code in a subdirectory and the documents left at the root.
3. This repository, with the Mix project at the root and the specification under `docs/`.

## Decision outcome

Chosen option: **"Mix project at the root, specification under `docs/`"**, because it keeps
specification and code in one review without making every tool work from a subdirectory.

- `docs/` holds every specification document and `docs/adr/` the decision records from `D-24` on.
  The documents moved together, so the relative links between them are unchanged.
- The README image moved to `.github/assets/`, which frees `assets/` for the Phoenix asset pipeline.
- The root `README.md` describes the product and, once it exists, how to run it.

### Consequences

- Good, because a decision, the code that follows it and the test that confirms it can land in one
  pull request.
- Good, because `mix`, CI, Docker and editors see a standard project.
- Bad, because documentation-only changes now run through the same CI as code. Acceptable; CI can
  skip code jobs for changes under `docs/` alone.
- Bad, because links from outside the repository to the old root paths break. There were no known
  external links.
- Neutral: the Enterprise edition is a fork of Community ([D-20](../ADR.md#d-20)), so it forks the
  specification with the code. That is intended: the fork's decisions extend this record.

### Confirmation

The root builds and tests as a Mix project, and every relative link under `docs/` resolves. A link
check in CI makes the second part permanent.

## Pros and cons of the options

### A separate repository

- Good, because documentation and code have independent histories.
- Bad, because every behavioural change becomes two pull requests that have to be kept in step,
  which is how a specification drifts from what it describes, the problem EHOS exists to catch.

### Code in a subdirectory

- Good, because no document moves.
- Bad, because CI, Docker builds, release tooling and editors all have to be pointed at the
  subdirectory, and the root `assets/` directory collides with Phoenix's.

### Mix project at the root, specification under `docs/`

- Good, because it is the conventional layout.
- Bad, because the documents move once.
