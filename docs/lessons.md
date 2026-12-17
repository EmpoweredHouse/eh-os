# Lessons sent to their owners

This page lists the lessons that eh-os sent to the repository that can fix them, and what changes
in eh-os when each is fixed. The `ehos-core:retro` skill writes it when a stage or a plan closes
(`CONTRIBUTING.md`, "From a step to `main`"). The next retro reads it first.

A row says no more than its issue says. An issue in ehos-tools or ehos_contract, which are public,
holds the class of the defect and the step of the method that missed it. It holds nothing of
eh-os (`CONTRIBUTING.md`, "What leaves eh-os"). A draft that was not sent has a row too, with "not filed" and the reason in place of the issue.

## Open

| Issue | What is wrong | What changes here when it is fixed |
| --- | --- | --- |
| [ehos-tools#1309](https://github.com/EmpoweredHouse/ehos-tools/issues/1309) | `ehos-core:plan` names what a person must keep, but not what makes it stale, replaces it or removes it | Nothing in eh-os's files. The next plan here that asks a person to keep something gets the question from `plan` |
| [ehos-tools#1310](https://github.com/EmpoweredHouse/ehos-tools/issues/1310) | `ehosctl server admin list` shows the certificate requests of removed installation administrators as issued | Nothing in eh-os's files |
| [ehos-tools#1432](https://github.com/EmpoweredHouse/ehos-tools/issues/1432) | `ehos-core:plan` does not send a plan's Expected to the repository's own closing criteria | `CONTRIBUTING.md`, "From a step to `main`", asks a stage's plan for its row of `docs/TESTING.md` until `plan` asks for it. Then that sentence can point to the skill |
| [ehos-tools#1433](https://github.com/EmpoweredHouse/ehos-tools/issues/1433) | `ehos-dev:pre-pr-review` has no class for rollout order, upstream statuses, empty permission lists, mounts or framing | Nothing in eh-os's files. The next change here that touches credentials, a rollout or a wire protocol gets the classes from the review |
| [ehos-tools#1595](https://github.com/EmpoweredHouse/ehos-tools/issues/1595) | When `main` gains a fragment of its component after a release pull request of `ehos_release` opens, no check of the pull request fails and nothing refreshes it by itself; the workflow refuses only the merge commit, so the version gets no tag, as for ehosctl 0.65.0. [ehos-tools#1484](https://github.com/EmpoweredHouse/ehos-tools/issues/1484) added the action `refresh`, which a person must start | `docs/releases.md`, step 3, asks the administrator to compare the fragments before the merge, and to close and open the release again. When eh-os moves its pin to an `ehos_release` with `refresh`, that step says to refresh the pull request. Once a check fails, or the pull request refreshes by itself, the comparison can go |
| [ehos-tools#1594](https://github.com/EmpoweredHouse/ehos-tools/issues/1594) | `ehos-dev:pre-pr-review`'s correctness review has no class for a text whose length grows with the data, or for a link whose target page reads its parameter on one path only | Nothing in eh-os's files: `.claude/review.md`, "The console", holds both classes here meanwhile. Once the review has them, those two items can point to it |
| [ehos-tools#1596](https://github.com/EmpoweredHouse/ehos-tools/issues/1596) | `ehos-dev:pre-pr-review` has no class for a command that makes something outside (an app on GitHub) before it checks what it can check alone, nor for a page a command serves on its own, which the review did not open | Nothing in eh-os's files. The next change here to an installer gets the classes from the review |
| [ehos-tools#1597](https://github.com/EmpoweredHouse/ehos-tools/issues/1597) | `ehos-dev:release` lists the open issues of the release's fragments, but not an open defect that breaks an upgrade to it, so a release went out that every upgrade fails until a person patches the cluster | `docs/releases.md` could ask the administrator to read the open follow-ups that touch the chart before the merge, until the skill or the workflow asks |
| [ehos-tools#1556](https://github.com/EmpoweredHouse/ehos-tools/issues/1556) | `ehos-dev:pre-pr-review` has no lens for two `ehosctl` processes at once; the channel binding plan added the case of two `add-database` runs for one database | Nothing in eh-os's files. The next change here to `ehosctl`'s part of a command gets the lens from the review |
| [ehos-tools#1691](https://github.com/EmpoweredHouse/ehos-tools/issues/1691) | `ehos-core:plan` and `ehos-core:red-team` check that a judge can be started, not that its setup can exist in the system or that it can fail | Nothing in eh-os's files. The next plan here gets the question from `plan` |
| [ehos-tools#1692](https://github.com/EmpoweredHouse/ehos-tools/issues/1692) | `ehos-dev:pre-pr-review` does not read a change against the decision record it builds, so a departure from the record passes both reviews | Nothing in eh-os's files. Its case here waits on [#2650](https://github.com/EmpoweredHouse/eh-os/issues/2650) |
| Not filed: not verified | A local build of `ehosctl` with Burrito found no ERTS for the OTP version that ehos-tools pins (HTTP 404), while CI's build passes | Nothing in eh-os's files. File it in ehos-tools once a build on a clean machine shows it |

## Done

| Issue | What changed here |
| --- | --- |
| None yet | — |

## Next steps

- What a retro reads and where it sends each lesson: `CONTRIBUTING.md`, "From a step to `main`".
- What may leave eh-os for a public repository: `CONTRIBUTING.md`, "What leaves eh-os".
