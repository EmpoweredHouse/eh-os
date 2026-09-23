# Evidence · Stage 3 · EHOS skeleton

The record that closes Stage 3, per [TESTING.md](../TESTING.md#evidence). It is filled in while the
stage runs, not at the end. Every result cites a build, never a date.

**Status: open.**

## Build identity

| Item | Value |
| --- | --- |
| Commit | — |
| Image digest | — |
| Toolchain | See `.tool-versions` at that commit |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage).

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| CI green from a clean checkout, building the image by digest | unrun | — | |
| D-26: each role starts alone from the real image | unrun | — | |
| D-26: the governance plane's service account is refused a pod, a secret and a network policy | unrun | — | |
| One command brings up a local cluster with EHOS reachable in a browser | unrun | — | |

## Gates seen to fail

Every quality gate has to have been seen to fail once on a deliberate violation
([TESTING.md A.3](../TESTING.md#a3-testing-the-checkers)).

| Gate | Violation used | Failing run | Result |
| --- | --- | --- | --- |
| `mix ehos.doctor` | Docker stopped | by hand | unrun |

## Deviations

None yet. Any threshold changed, any check skipped, and who decided, goes here.
