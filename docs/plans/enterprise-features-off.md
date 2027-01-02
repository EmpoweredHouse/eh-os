# Enterprise features that are off

Status: planned · 2026-12-18 · target branch `main`

## In short

EHOS can turn on paid features from a license, but no paid feature exists yet, and nothing is
ready for the first one. Today, the developer of a paid feature must design its look when it is
off. The developer must also design how EHOS refuses it and how people learn that the license
ends. This work builds those parts one time, for every paid feature, with an example feature.
Then a feature that is off shows why. Each surface refuses it with the same words. People get a
warning 30 days before the license ends. A generated list shows each place that checks the
license. The work also decides if an installation tells EmpoweredHouse which build it runs.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the phase it is on.

A phase's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the phase's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Licensing milestone](https://github.com/EmpoweredHouse/eh-os/milestone/37), as
[D-247](../adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)
asks. The plan runs beside the stages and beside [licensing.md](licensing.md), which built the
license and left the first Enterprise feature out of scope. It builds D-247, accepted on
17 December 2026 in [#2661](https://github.com/EmpoweredHouse/eh-os/pull/2661), and settles
[#2662](https://github.com/EmpoweredHouse/eh-os/issues/2662) and
[#2669](https://github.com/EmpoweredHouse/eh-os/issues/2669). A phase with no issue yet gets one
from the "Stage step" template when it starts; phases 0, 6 and 7 use the existing follow-ups as
their issues.

| Phase | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The MCP listener's test waits for each close | ☑ | [#2669](https://github.com/EmpoweredHouse/eh-os/issues/2669), [#2671](https://github.com/EmpoweredHouse/eh-os/pull/2671) |
| 1 · The list of features and the one way to check one | ☑ | [#2700](https://github.com/EmpoweredHouse/eh-os/issues/2700), [#2704](https://github.com/EmpoweredHouse/eh-os/pull/2704) |
| 2 · The state of a feature, `require/1` and the refusal | ☑ | [#2907](https://github.com/EmpoweredHouse/eh-os/issues/2907), [#2908](https://github.com/EmpoweredHouse/eh-os/pull/2908), [#2912](https://github.com/EmpoweredHouse/eh-os/pull/2912), [ehos-tools#1801](https://github.com/EmpoweredHouse/ehos-tools/pull/1801) |
| 3 · The off state in the console | ☑ | [#2923](https://github.com/EmpoweredHouse/eh-os/issues/2923), [#2934](https://github.com/EmpoweredHouse/eh-os/pull/2934) |
| 4 · The warnings before an EE license ends | ☑ | [#2924](https://github.com/EmpoweredHouse/eh-os/issues/2924), [#2935](https://github.com/EmpoweredHouse/eh-os/pull/2935), [ehos-tools#1809](https://github.com/EmpoweredHouse/ehos-tools/pull/1809) |
| 5 · `ehos_license` reads the list of features | ☑ | [#3059](https://github.com/EmpoweredHouse/eh-os/issues/3059), [#3063](https://github.com/EmpoweredHouse/eh-os/pull/3063) (D-269, accepted), [ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138), [ehos_license#141](https://github.com/EmpoweredHouse/ehos_license/pull/141) |
| 6 · The record on the image's digest in the report | ☑ | [#2662](https://github.com/EmpoweredHouse/eh-os/issues/2662), [#2672](https://github.com/EmpoweredHouse/eh-os/pull/2672) (D-249, accepted) |
| 7 · The digest in the report, if phase 6's record says so | ◐ | [#2662](https://github.com/EmpoweredHouse/eh-os/issues/2662), [#2701](https://github.com/EmpoweredHouse/eh-os/pull/2701), [ehos-tools#1711](https://github.com/EmpoweredHouse/ehos-tools/pull/1711); the license server's part is [ehos_license#55](https://github.com/EmpoweredHouse/ehos_license/issues/55) |
| 8 · The judge, and the architecture | ☐ | |

**Current:** phases 0, 1, 2, 3, 4, 5 and 6 are done: the release holds the list of Enterprise features (empty then, `required_second_factor` now), the one way to check one, and the generated list of places that check one. A feature has a state with its dates, a widening action asks `Ehos.Licensing.require/2`, and the API refuses with `enterprise_required`, which `ehosctl` explains. A card of a feature that is off says why with `<.enterprise_off>`, and stops the controls that add something; no page uses it yet. From 30 days before an Enterprise license ends until 30 days after, the console shows a banner, administrators get mail, and EHOS's API and `ehosctl` say the day. Phase 7's report carries the digest and the commit, also in its minimum, while the license server does not yet read them (25 December 2026). An Enterprise license names every feature of the list by default, and the license server signs each new feature into a license in force at its next answer; an issuer can widen a license that names chosen features (31 December 2026).

**Next:** phase 8 waits for phase 7, which closes once the license server flags a build that no release has, in ehos_license#55. The license server's part of phase 5 reaches companies once a person deploys it.

Phase 0 blocks nothing and runs at any time. Phase 2 needs phase 1. Phases 3 and 4 need phase 2,
touch different files and run beside each other; phase 4 owns the License page's sentence for a
lapse. Phase 5 needs phase 1 and the license server of [licensing.md](licensing.md), phase 4.
Phase 6 touches only the record and its pages, and runs beside every other phase. Phase 7 needs
phase 6's record accepted, and does not run if the record decides against the digest. Phase 8
needs all the others.

## Outcome

The first Enterprise feature, and each after it, adds one entry to the list of features, one
`require(Features.x())` call where it widens access, and `<.enterprise_off>` on its card. With
that alone it gets, as D-247 decides: the off state in the console, the refusal
`enterprise_required` in the API and `ehosctl`, the banner, the mail, the API's headers and
`ehosctl`'s line before and after an EE license ends, and its places in the generated list in
`docs/licensing.md`. Each part runs and is tested before any real feature exists, with an example
feature. A build that trusts the test keys does not build. A record decides whether an
installation's report carries the digest of the image it runs, and, if it does,
`get-license.empowered.house` flags a build that no release of that version has. The MCP listener's test no longer
fails at random.

## Judge

1. **eh-os's CI on every phase's pull request**: `mix test` with D-247's Confirmation tests (the
   features, the queue, `require/1`, the API route, the component, the layout and the mail loop),
   `mix credo`, `mix compile --warnings-as-errors` with Boundary, the check that `features.json`
   only grows against `main`, the generating task with `--check`, and the check that
   `MIX_ENV=prod mix compile` fails with a release other than `Ehos.Licensing.ReleaseImpl`.
2. **ehos-tools' CI** on `ehosctl`'s pull requests: the tests D-247's Confirmation names for
   `ehosctl`.
3. **`ehos_license`'s CI**: the features staff can choose for an EE license are exactly the
   entries of `features.json` at the commit of the protocol's examples.
4. **Phase 6's record**, accepted by the user, and, if phase 7 runs, its Confirmation tests in
   eh-os and `ehos_license` and the protocol's examples.
5. **`mix test test/ehos/mcp/listener_test.exs --repeat-until-failure 200`**, run by the
   assistant.
6. **A check by hand on the dev server** (`mix phx.server`, not the shared local cluster), run by
   the assistant in phase 8: the License page and `ehosctl license show` against it.

No row of `docs/TESTING.md`, "What closes each stage", fits: this plan is beside the stages, and
the licensing plan has no row either.

## Expected

- The CI of eh-os, ehos-tools and `ehos_license` is green on each phase's last pull request.
- The listener's test passes 200 runs in a row.
- On the dev server, the License page and `ehosctl license show` list the features the release
  knows (none yet), the end of the EE license in force with the days left, and, with an EE
  license that ends within 30 days, the warning in the banner's words; the banner shows on a
  console page and not on a person's account page.
- Phase 6's record is accepted or rejected by the user, and phase 7's row says which.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | Where the plan lives | A plan of its own, with its issues under the Licensing milestone, as D-247 says | Phases 7 and after in `licensing.md`: its outcome and judge are about the license, it is in its last phase, and its retro would wait for D-247. A milestone of its own: against D-247's text, and #2662 is under Licensing already |
| 2 | How #2662 enters the plan | A record first, in a phase that runs beside the others; a phase that builds it only if the record says so | The record here and the building in `licensing.md`: widens that plan again. Both after `licensing.md`'s phase 6: #2662 waits for nothing the record needs |
| 3 | How D-247 is split | Vertical slices: the list and the one way to check, then the state and the refusal, then the console and the warnings beside each other; each with the part of `ehosctl` its API change brings, as `AGENTS.md` asks | One pull request in each repository: thousands of lines, and the review would not see the edge of the license check. By layer, domain then web then `ehosctl`: the first phase is huge, and `ehosctl` would lag its API |
| 4 | #2669 | Fixed first, in a pull request of its own: one line, and it makes other pull requests fail at random | Left to the Hardening milestone: it costs every phase reruns |

## Red team

Skipped: D-247 was red-teamed before the user accepted it (its report is in
[#2661](https://github.com/EmpoweredHouse/eh-os/pull/2661)), and this plan's own decisions, where
it lives, the order of its phases and that #2662 gets a record first, are each undone in one
commit. Phase 6's record is red-teamed on its own, as `ehos-dev:write-adr` says.

## Current state

- `lib/ehos/licensing.ex` exports `Keys`, `Node`, `Caller`, `Queue`, `Store` and `Release` among
  others (its `use Boundary`, line 32). `Ehos.Licensing.enabled?/1` has no caller.
- `lib/ehos/licensing/release.ex`: `features/0` answers names; `ReleaseImpl` answers `[]`.
  `config/config.exs` sets `ReleaseImpl`, `config/test.exs` sets `ReleaseMock`.
- `lib/ehos/licensing/queue.ex`: `state/3` takes `ee_exp`, the latest `exp` of any EE license
  stored, from `lib/ehos/licensing/store.ex` (`ee_exp/0`, raised with `GREATEST` on each insert),
  a column of `licensing_version` from `priv/repo/migrations/20261216093512_create_licensing.exs`.
- `lib/ehos/licensing/node.ex` holds the licenses in memory and reads the stored version at most
  once every 5 seconds when memory says off; `lib/ehos/licensing/caller.ex` bounds the wait.
- `lib/ehos_web/live/license_live.ex` says that the features "are off" after a lapse, which D-212
  contradicts; `lib/ehos_web/controllers/license_controller.ex` serves `GET /api/v1/license` with
  `known_features`.
- `priv/licensing/keys.json` exists; `priv/licensing/features.json` does not.
- `lib/ehos_web/components/` has no `license_components.ex`; `<.notice>` is in
  `core_components.ex`.
- eh-os's own Credo checks are in `tools/ehos_dev/credo/`, and its `mix ehos.*` tasks in
  `tools/ehos_dev/lib/mix/tasks/`, a Mix project a production build does not contain (D-159).
- `docs/refusals.md` has no `enterprise_required`. `docs/licensing.md` has no generated region.
- `docs/architecture/cross-cutting/threat-model.md`, the row "An administrator of the platform to
  the governance plane, a license", says that no Enterprise feature exists yet.
- `test/ehos/mcp/listener_test.exs:28` reads 8 idle connections with a timeout of 0.
- In ehos-tools, `packages/ehosctl/lib/ehosctl/license.ex` prints `license show` from
  `known_features`.
- `ehos_license` is being built by [licensing.md](licensing.md), phase 4.

## Out of scope

- The first real Enterprise feature: its own record adds its entry and its checks.
- A component in `ehos_design`: D-247 keeps the notice in the console.
- Hiding or obscuring the license check: D-247 makes its edge exact, not hard to remove.
- Refusing an installation that runs an unknown build: #2662 asks only whether to flag it for
  staff.

## Phase 0: the MCP listener's test waits for each close

The test reads each idle connection with a short timeout, so it waits for a close that is about to
happen and still fails if a connection stays open.

Done when: the listener's test passes 200 runs in a row and `mix precommit` is green. Stop after:
yes.

- `test/ehos/mcp/listener_test.exs` (modified): `:gen_tcp.recv(&1, 0, 500)` in place of `0`.
- [ ] `mix test test/ehos/mcp/listener_test.exs --repeat-until-failure 200`
- [ ] `mix precommit`

## Phase 1: the list of features and the one way to check one

D-247's "The list of features" and "One way to check a feature": the edge of the license check, in
a pull request of its own so that its review sees only that edge.

Done when: the Confirmation's checks of the list, Boundary, the release build, Credo and the
generating task pass in CI, and `mix precommit` is green. Stop after: yes.

- `priv/licensing/features.json` (new): an empty list.
- `lib/ehos/licensing/features.ex` (new), `lib/ehos/licensing/feature.ex` (new): a function for
  each entry that is not retired, read at compile time with `@external_resource`; the opaque
  struct.
- `lib/ehos/licensing.ex` (modified): exports `Features` and no longer `Feature`, `Keys`, `Node`,
  `Caller`, `Queue`, `Store` or `Release`; child specifications for `lib/ehos/application.ex`,
  which passes no start options. `enabled?/1` takes the struct.
- `lib/ehos/licensing/release.ex` (modified): `features/0` answers structs; `Node` takes its names
  from them.
- `test/support/` (new module): the example feature, with `use Boundary, check: [out: false]`;
  `Ehos.LicensingFixtures` takes that setting too.
- `tools/ehos_dev/credo/` (new check): `require/1`, `enabled?/1` and `<.enterprise_off>`'s
  `feature` take only a direct `Features.<name>()` call, and no `Ehos.Licensing.Feature` is built
  outside `Ehos.Licensing`, `struct/2` included.
- A compiler tracer and a `mix ehos.*` task in `tools/ehos_dev/` (new): compiles with `--force`,
  records each call to a `Features.<name>/0` function by module and function, writes the list into
  a generated region of `docs/licensing.md`, and with `--check` fails when it differs or when an
  entry that is not retired has no place. Where the tracer lives so that it sees eh-os's
  compilation is the phase's to decide, on its issue.
- A check that `features.json` only grows against `main`, in CI.
- The release build: `MIX_ENV=prod mix compile` fails unless `Ehos.Licensing.Release`'s `impl` is
  `ReleaseImpl`; a test fails when a name of `features.json` is in `config/` or the chart's values;
  the Dockerfile's image holds `features.json`.
- `docs/licensing.md` (modified): the generated region, and `features.json` and this check among
  the parts of the license check. `docs/licensing-protocol.md` (modified): names `features.json`.
- `docs/architecture/cross-cutting/threat-model.md` (modified): the license row, with the
  `ehos-dev:architecture` skill.
- Tests first: `test/ehos/licensing/features_test.exs` (new), and the Credo check's and the
  task's tests in `tools/ehos_dev/test/`.
- [ ] `mix test test/ehos/licensing`
- [ ] the generating task with `--check`
- [ ] `mix precommit`

## Phase 2: the state of a feature, `require/1` and the refusal

D-247's "What each node knows of Enterprise", "The check" and "The refusal", with `ehosctl`'s part.

Done when: D-247's Confirmation tests of the queue, `require/1` and the API route pass, `mix
precommit` is green, and `ehosctl`'s pull request in ehos-tools is merged. Stop after: yes.

- A migration (new): one row for each feature name, when an EE license in force that named it last
  ended; `ee_exp` goes.
- `lib/ehos/licensing/store.ex` (modified): a revocation, or a license dropped, writes the rows of
  the licenses it ends in the same transaction, with the version raised.
- `lib/ehos/licensing/queue.ex` (modified): the three states `not_licensed`, `starts_later` and
  `lapsed`, with their dates; the end of cover of each feature, which phase 4 reads.
- `lib/ehos/licensing/node.ex` (modified): loads the rows with the licenses; memory that says on
  counts for at most an hour after the last read of the stored version.
- `lib/ehos/licensing.ex` (modified): `require/1`, inside `Audit.decide` after the capability, with
  `bounded: true`; `manages?/1`.
- `docs/refusals.md` (modified): `enterprise_required`, Conflict, and its sentences.
- `lib/ehos_web/controllers/license_controller.ex` and the fallback for refusals (modified): 409
  with `error`, `feature`, `state` and `message`; `GET /api/v1/license` adds `features`.
- `docs/ehosctl.md` and `docs/installation-api.md` (modified).
- ehos-tools: `ehosctl license show` lists the features; a refusal prints its sentence on standard
  error and exits with 1, `--json` prints the body; a body without `features` is still read.
- Tests first: `test/ehos/licensing/queue_test.exs`, `test/ehos/licensing_test.exs` (modified);
  a test of an API route that requires the example feature (new).
- [ ] `mix test test/ehos/licensing test/ehos/licensing_test.exs`
- [ ] `mix precommit`
- [ ] a changelog fragment, here and in ehos-tools

## Phase 3: the off state in the console

D-247's "The off state in the console".

Done when: `test/ehos_web/components/license_components_test.exs` passes and `mix precommit` is
green. Stop after: yes.

- `lib/ehos_web/components/license_components.ex` (new): `<.enterprise_off>` draws `<.notice>`
  with a lock icon and an `id`, and the sentence of each state, with the link only for a person who
  holds `ehos.license.manage`.
- `assets/css/` (modified): a control with `aria-disabled="true"` is drawn as disabled.
- A test LiveView in `test/support/` (new) that uses the example feature: a stopped button, a
  control that narrows, and a page that refuses in `mount`.
- Tests first: `test/ehos_web/components/license_components_test.exs` (new): each state's sentence
  equals `docs/refusals.md` and the API's body; `aria-disabled` and `aria-describedby`; a click and
  Enter are refused and change nothing; after a lapse a control that narrows stays enabled.
- [ ] `mix test test/ehos_web/components/license_components_test.exs`
- [ ] `mix precommit`

## Phase 4: the warnings before an EE license ends

D-247's "The warnings before an EE license ends" and `ehosctl`'s line.

Done when: D-247's Confirmation tests of the layout and the mail loop pass, `mix precommit` is
green, and `ehosctl`'s pull request in ehos-tools is merged. Stop after: yes.

- A migration (new): the threshold each person last closed; each recipient's message, with its
  claim, its tries and when it was sent.
- `lib/ehos/licensing/` (new): the warnings loop on each node, each minute, under a lock of its
  own: writes the rows of a license that ended by time, claims each message, sends after the
  commit through `Ehos.Mailer`, claims again after 10 minutes, gives up after 6 tries.
- `lib/ehos_web/` (modified): an `on_mount` hook of the `live_session` that requires a person signed
  in to the console, the banner in the layout, closing it on the server's own reading; the
  License page's end with the days left, its warning, and its sentence for a lapse, one for each
  end date.
- EHOS's API (modified): `ehos-enterprise-ends` and `ehos-enterprise-ended` on each answer to a
  person's credential, from the node's memory.
- ehos-tools: the line on standard error, at most once a day for each installation, only to a
  terminal; `license show` prints the end, the days left and the warning.
- Tests first: the layout's LiveView test and the mail loop's test (new), as D-247's Confirmation
  lists them; the headers in the API route's test.
- [ ] `mix test test/ehos/licensing test/ehos_web`
- [ ] `mix precommit`
- [ ] a changelog fragment, here and in ehos-tools

## Phase 5: `ehos_license` reads the list of features

Staff choose an EE license's features from `features.json`, with its labels.

*Widened on 30 December 2026 by [D-269](../adr/0269-an-enterprise-license-turns-on-all-enterprise-features-by-default-and-the-license-server-signs-each-new-one-into-it-at-the-next-answer.md):* an EE license is for "All Enterprise
features" by default, and "Only chosen features" offers the entries of `features.json` with their
labels. The license server signs every entry into a license for all features at each answer, and
an issuer widens a license in force in one step
([ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138)). eh-os's part, under
[#3059](https://github.com/EmpoweredHouse/eh-os/issues/3059), is the protocol's example and its
test, a stored license that takes every claim of a token signed again, and an answer's token that
names fewer features than the stored license refused.

Done when: `ehos_license`'s CI is green with the tests below. Stop after: yes.

- `ehos_license` (modified): `features.json` copied with the protocol's examples, at the same
  commit of eh-os; the form for an EE license offers its entries that are not retired.
- Tests first: the features staff can choose are the names of `features.json` that are not retired;
  and, as
  D-269's Confirmation says, an EE license is for all features by default, a license for all
  features names every entry, retired ones included, the next answer after the list gains an entry
  carries it under the same `jti`, `iat`, `nbf` and `exp`, and an issuer widens a license in force
  in one step with no revocation.
- [ ] `ehos_license`'s CI

## Phase 6: the record on the image's digest in the report

A record, with `ehos-dev:write-adr`, on #2662's three questions: whether the full report, or also
the minimal one, carries the digest of the image that runs; what the license server does with a
digest no release of that version has (flags it for staff, never refuses); and what an installation
with no internet access, or with a license whose `report` is `none`, gives up.

Done when: `mix ehos.docs.check` passes and the user accepts or rejects the record. Stop after:
yes.

- `docs/adr/NNNN-…md` (new; the next free number when the phase starts), red-teamed on its own.
- `docs/adr/README.md`, and D-212 and D-236 if the record amends them (modified).
- [ ] `mix ehos.docs.check`
- [ ] `mix ehos.gen.diagrams --check`
- [ ] the user's decision

## Phase 7: the digest in the report, if phase 6's record says so

Done when: the record's Confirmation tests pass in eh-os and `ehos_license`, and both repositories'
CI is green on the same commit of the examples. Stop after: yes.

- `test/support/fixtures/licensing/protocol/` and `docs/licensing-protocol.md` (modified): the
  fields, in every report example, signed again.
- `lib/ehos/licensing/report.ex` (modified): the digest of the image that runs and the commit, as
  the record says where they come from.
- `lib/ehos/version.ex` and its settings, `config/runtime.exs`, and the chart's
  `_governance_env.tpl` with its tests (modified): the digest, from the image the pod runs.
- `test/ehos/licensing/report_test.exs` and `test/ehos/licensing/protocol_examples_test.exs`
  (modified): the claims, and the minimal set of claims.
- `docs/architecture/platform/editions-and-licenses.md`,
  `docs/architecture/cross-cutting/threat-model.md` (the license server's row) and
  `docs/architecture/cross-cutting/governance-plane-trust.md` (modified), with the
  `ehos-dev:architecture` skill: the report's minimum and the server's flags.
- `ehos_license` (modified): a reader of eh-os's releases with a read-only token, a secret of its
  production environment; the digest and the commit kept with the report, in shape or as `null`;
  the flags for staff after the answer, "a version that was never released" among them, and the
  digests marked as known, both kept apart from the last report's row; bounded reads of GitHub; and
  its notice under the GDPR. It ships before the eh-os release that
  sends the fields.
- [ ] `mix test test/ehos/licensing`
- [ ] `ehos_license`'s CI
- [ ] a changelog fragment

## Phase 8: the judge, and the architecture

Done when: each item of "Expected" holds, recorded on this phase's issue. Stop after: yes.

- The check by hand on the dev server, with an EE license from the test keys that ends within 30
  days: the License page, the banner on a console page and not on an account page, and
  `ehosctl license show` against it.
- `docs/architecture/platform/editions-and-licenses.md` (modified), with the
  `ehos-dev:architecture` skill: what runs now, and no longer that D-247's parts are not built.
- D-212's line "Amended by D-247 (accepted, 17 December 2026, not built yet)" loses "not built yet".
- [ ] `mix ehos.docs.check`
- [ ] `mix ehos.gen.diagrams --check`

## Docs

- `docs/licensing.md`: the generated list of places (phase 1).
- `docs/refusals.md`: `enterprise_required` (phase 2).
- `docs/ehosctl.md` and `docs/installation-api.md`: `features` and the headers (phases 2 and 4).
- `docs/licensing-protocol.md`: `features.json` (phase 1) and the digest and the commit, if any (phase 7).
- `docs/architecture/`: the threat model (phases 1 and 7), the governance plane's trust boundary
  (phase 7), and editions and licenses (phase 7 for the report and its flags, phase 8 for the rest).
- When the plan ships, what outlives it is in those pages and in D-247, and the status line here
  says `shipped`.
