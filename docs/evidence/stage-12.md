# Evidence · Stage 12 · Servers on AWS and GCP

The record that closes Stage 12, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build.

**Status: closed** on the merge of this record, without a release, and **with its real runs
open**. As the user chose on 8 October 2026, both modules were built before any account existed.
They are validated in CI and driven by `mix ehos.server` in unit tests, but neither has made a
server. Issue #273 holds those runs and stays open under the
[milestone](https://github.com/EmpoweredHouse/eh-os/milestone/4). Each step's record is its issue:
the plan and D-83 under #264, then #267, #269, #270 and #276.

## Build identity

| Item | Value |
| --- | --- |
| Commit | `4395bd7`, the merge of PR #272 into `main`, the last code of the stage; `3244278` merged the guide (PR #277) |
| CI | `main`'s [run 37778758732](https://github.com/EmpoweredHouse/eh-os/actions/runs/37778758732) on `4395bd7`: Docs, Workflows, Check, Conformance and both images pass, and the index is published |
| Toolchain | OpenTofu 1.13.1; `hashicorp/aws` 6.66.0 and `hashicorp/google` 8.4.0, each with a lock file for macOS and Linux on both architectures; `oracle/oci` 9.8.0 as before |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 12, and the
roadmap's "done when" for
[Stage 12](../ROADMAP.md#stage-12--servers-on-aws-and-gcp).

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| `mix ehos.tofu.check` validates `deploy/tofu/aws` and `deploy/tofu/gcp` in CI | pass | `4395bd7`, Check in run 37778758732 | The modules are formatted and valid, as `deploy/tofu/oci` is. `test/ehos/dev/tofu_test.exs` names the three modules, and holds every module's k3s version and install checksum to `deploy/k3d/ehos.yaml` |
| Unit tests of `Ehos.Dev.Server` per provider | pass | `4395bd7` | `test/ehos/dev/server_test.exs` and `test/ehos/dev/server/provider_test.exs` cover each provider's module, variables, credentials and instance address; a replacing plan refused on each; the place recorded and another region or account refused on every command; the AWS account pinned by its ID after an apply, a failed one included; a failed first `up` binding nothing; an unreadable `installation.json` refused; and the cleaned environment. 1653 tests pass in `mix precommit` |
| The guide covers each provider, marked untested | pass | `3244278` | `docs/INSTALLING.md`: what each needs and costs, `up` for each, where to compare the host key, the place an installation keeps, each provider's capacity error and GCP's OS Login policy, under a warning that neither has made a server |
| D-83's confirmation, as far as CI reaches | pass | `4395bd7` | Its first two items, validation and unit tests, hold. Its third, a run on each provider by Stage 10's checks, is #273 |

## Found by the stage's reviews and fixed in it

- **An installation moved silently to another account or region made a second server.** A later
  `AWS_PROFILE`, another `--region` or `--gcp-project`, or a profile naming another account made
  OpenTofu refresh against an empty place. The state lost every resource, the plan only created,
  and the guard against removing the server saw no delete. A second server was made, and the
  first kept billing where no command reached it. Now `installation.json` records the place once,
  every command refuses another, the AWS provider is pinned to the account's ID
  (`allowed_account_ids`), and OpenTofu sees no credential exported for something else (PR #268).
- **AWS:**
  - a Local Zone, or a zone's health that day, moved the server;
  - the first boot had no address to the internet until the Elastic IP came;
  - a new SSH key never reached the server;
  - unlimited CPU credits billed a runaway pod silently;
  - a zone that does not offer the instance type could be chosen.

  All are fixed in PR #272.
- **GCP:** the zones' health moved the index, which is fixed. The firewall admits every ICMP type,
  which is all it can do, and D-83 says so.

## Left open

- #273: the real runs on AWS and GCP, with what to check, the second `up`'s plan on AWS included.
- #278: the Docs job, which failed on `main` and on every pull request after a red merge.
- The ideas the stage's guide names: #248 to #258.

## Deviations

- **No run against either cloud.** The roadmap's "done when" for this stage says so, by the user's
  choice. This is the stage's one real gap, and #273 carries it.
- **Cluster.** The pull requests merged before their Cluster jobs finished. The stage changed
  nothing the local cluster runs: `mix ehos.server` is not used by `mix ehos.cluster up`.
