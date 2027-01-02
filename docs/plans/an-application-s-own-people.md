# An application's own people

Status: in progress · 2026-12-24 · target branch `main`

## In short

An application can read all the people of the company, or nobody. A sales application that gives
Anna's task to Ben needs only the people who work in it, and must know that Ben may do tasks. Today
it gets every name in the company, and still cannot tell. After this work, an application asks for
the whole company or only for its own people. Apart from that, it can ask whether a person may do a
certain thing in it. A people manager agrees to each part, for each environment. The application can
then offer a task only to people who may do it, and check again on save. Applications that read the
people today do not change.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). The plan runs
beside the stages, under [its milestone](https://github.com/EmpoweredHouse/eh-os/milestone/41). It builds
[D-259](../adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md),
accepted on 23 December 2026, for [#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | [#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689), [#2882](https://github.com/EmpoweredHouse/eh-os/pull/2882) |
| 1 · `ehos.yaml/v9` asks for a list and the check | ☑ | [#2883](https://github.com/EmpoweredHouse/eh-os/issues/2883), [#2888](https://github.com/EmpoweredHouse/eh-os/pull/2888) |
| 2 · A people agreement has two parts | ☑ | [#2892](https://github.com/EmpoweredHouse/eh-os/issues/2892), [#2899](https://github.com/EmpoweredHouse/eh-os/pull/2899) |
| 3 · The list names whose people it holds | ☑ | [#2914](https://github.com/EmpoweredHouse/eh-os/issues/2914), [#2919](https://github.com/EmpoweredHouse/eh-os/pull/2919) |
| 4 · An application asks what people may do | ☑ | [#2926](https://github.com/EmpoweredHouse/eh-os/issues/2926), [#2932](https://github.com/EmpoweredHouse/eh-os/pull/2932) |
| 5 · The release, the client and `ehosctl` | ☑ | [#2949](https://github.com/EmpoweredHouse/eh-os/issues/2949), [#2971](https://github.com/EmpoweredHouse/eh-os/pull/2971), [#3025](https://github.com/EmpoweredHouse/eh-os/pull/3025), [#3097](https://github.com/EmpoweredHouse/eh-os/pull/3097), [ehos_contract#849](https://github.com/EmpoweredHouse/ehos_contract/pull/849), [ehos_contract#855](https://github.com/EmpoweredHouse/ehos_contract/pull/855), [ehos-tools#1920](https://github.com/EmpoweredHouse/ehos-tools/pull/1920), [ehos-tools#1992](https://github.com/EmpoweredHouse/ehos-tools/pull/1992) |
| 6 · The judge | ◐ | [#3098](https://github.com/EmpoweredHouse/eh-os/issues/3098) |

**Current:** step 6, started on 31 December 2026
([#3098](https://github.com/EmpoweredHouse/eh-os/issues/3098)). Step 5 ended on that day, with EHOS
0.51.0, `ehos_contract_auth` 0.25.0 and `ehosctl` 0.79.0 released.

**Next:** the plan's retro, on the user's go. CRM's developer had not answered in
[#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689#issuecomment-8001576816) when step 6
started. An answer that changes the form of `needs.people` needs a new record and a new version
of `ehos.yaml`: EHOS 0.49.0 carries `ehos.yaml/v9`, and a released version does not change.

Steps 1 to 4 run in order: they change the same files. In step 5, ehos_contract and ehos-tools can
run at the same time, after the release of EHOS. Each step ends in a stop: the user gives a go
before the next one. A step with no issue yet gets one from the "Stage step" template when it
starts.

EHOS can be released at any time, also between two steps. So a deployment that asks in the new form
reads nobody, by list or by id, until step 3 is merged, whatever is agreed. Until step 2, nobody can
agree to it: an agreement with no parts would become one to the whole company. The check is refused
until step 4. A deployment in the old form reads as today, but only while the agreement is for
`company`: from step 2 an agreement can be narrowed, and until step 3 EHOS cannot give it the
narrower list.

An older EHOS can also run beside a new one during an upgrade, or be put back. It reads the new
form, or a narrowed agreement, as the whole company. It issues no credential once the database holds
a migration that it does not ship (`Ehos.Audit.NewerDatabase`), so steps 1 and 2 each ship one. What
is left, D-259 names: while both serve, the new one issues credentials that the old one accepts;
once only the old one serves, the ten minutes of the last one issued.

## Outcome

- An application reads the whole company, or only the people with a role in it in that environment,
  as far as a people manager agreed there. It never gets another list than the one it named.
- With an agreement to the check, it learns whether a person holds the capabilities it names, in
  itself and in that environment only.
- Every application, agreement and `ehosctl` in use today works as before.

## Judge

1. The tests that D-259's *Confirmation* lists, tagged `D-259`, in `mix precommit` and in CI. The
   assistant runs them. The one that shows the outcome is
   `mix test test/ehos_web/workload_own_people_api_test.exs`: a workload takes its own credential and
   calls EHOS through the endpoints.
2. `test/cluster/people_directory_test.exs`, extended, in CI's Cluster job: the same through the
   operator and the ingress. It is not run on the shared local cluster.
3. The tests of `ehos_contract_auth` and `ehosctl` in their own repositories' CI.

No row of [TESTING.md](../TESTING.md), "What closes each stage", fits: this is no stage. The nearest,
stage 11's, stays true, and steps 2 to 4 show its items again for the new form: FM-20, FM-21, P-4,
P-6 and P-7 with D-81's exception, which step 4 widens by one call.

## Expected

- With `list: application` agreed, `in=application` gives the people with a role there, on page 2
  too, and `in=company` is 403 `not_agreed`.
- A person whose role is taken away is off the next list, and `false` in the next check. By id, the
  application still reads their name.
- A withdrawn agreement refuses the next call.
- An application with `people: read` and an agreement made before this gives the same answers as
  before, and an `ehosctl` of today changes neither part of an agreement that stands.

## Decisions

D-259 holds the design, with what lost and why. These were settled for the plan on 23 December 2026:

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | Which proposal takes `ehos.yaml/v9` | D-259 (the user). D-256, proposed in [#2796](https://github.com/EmpoweredHouse/eh-os/pull/2796), takes v10; its author [was told](https://github.com/EmpoweredHouse/eh-os/pull/2796#issuecomment-8011291979) | One v9 for both: each would wait for the other |
| 2 | Whom an application agreed only to its own people reads by id | Anyone whose id it has (the user) | Only people who have or had a role: it needs a history of roles, and old records lose names. Only people with a role now: applications would copy names |
| 3 | What a new-form deployment reads before step 3 | Nobody, and nobody agrees to it before step 2 | Treated as `read`: a request for its own people would open the company |
| 4 | What stops an older EHOS from reading the new form as `read` | A migration in step 1 and one in step 2 | One migration, in step 2: a release after step 1 could be put back with nothing to stop it |

## Red team

Skipped for the plan: each decision that costs more than a day to undo is in D-259, which was
red-teamed twice on 23 December 2026 (its "More information"). The plan decides only the order.

## Current state

- `needs.people` has one value, `read` (`lib/ehos/applications/ehos_yaml/v3.ex`), and the newest
  file is v8 (`lib/ehos/applications/ehos_yaml/v8.ex`). The newest manifest is `ehos.manifest/v10`
  (`lib/ehos/applications/manifest/v2.ex`).
- The deployment's spec carries `people: "read"` (`lib/ehos/deployments/cluster.ex`). Matched on it:
  `lib/ehos/sign_in/clients.ex`, `lib/ehos/deployments.ex`, `lib/ehos/deployments/preview.ex`,
  `lib/ehos/people/agreements.ex`, `lib/ehos/template_entries/given_agreement.ex` and
  `lib/ehos/operator/workload.ex`.
- An agreement is given or not, with no level (`lib/ehos/people/agreement.ex`,
  `lib/ehos/environments/template_people_agreement.ex`). `lib/ehos/mail/agreements.ex` is the
  pattern for one with a level.
- `lib/ehos/people.ex` decides and reads. `lib/ehos/role_bindings.ex` works out what roles grant.
- `ehos_contract_auth` lists and gets people (`lib/ehos_contract/auth/people.ex`), and `ehosctl`
  agrees (`lib/ehosctl/agreements.ex`, `lib/ehosctl/template_entries.ex`).

## Out of scope

- CRM's own change: its `ehos.yaml`, its evidence source and its checks on API and workflow callers.
- Capabilities with a scope ([D-40](../adr/0040-queries-in-the-contract-with-scope.md),
  [#94](https://github.com/EmpoweredHouse/eh-os/issues/94)).
- Moving applications from `people: read` to the narrower list. Each application's owner decides.
- An index for the search by prefix ([#235](https://github.com/EmpoweredHouse/eh-os/issues/235)).

## Step 0: The decision

D-259 is accepted by the user.

Done when: its status is `accepted`, the pages that `ehos-dev:architecture` names show the design as
the target, and the pull request with the record and this plan is merged. Stop after: yes.

## Step 1: `ehos.yaml/v9` asks for a list and the check

A file can ask in the new form and be deployed. Nothing reads through it yet.

Done when: a v9 file is accepted, converted, shown and deployed, its workload gets a client key and
a credential, each reading of the people is refused, and so is an agreement to it. Stop after: yes.

- `priv/schemas/ehos.yaml/v9.json` (new) and `lib/ehos/applications/ehos_yaml/v9.ex` (new): v8 with
  `needs.people` a mapping, `list` required, `capabilities` optional. A v8 `read` converts to
  `list: company`. A utility service still may not ask.
- `lib/ehos/applications/ehos_yaml.ex` (modified): the model, `@latest`, `converted/1`, `to_map/1`.
- `lib/ehos/applications/manifest/v2.ex` (modified): `ehos.manifest/v11`, which takes v9. What it
  asks of people stays outside the authority digest.
- A migration (new, in `priv/repo/migrations/`): both parts as `NOT NULL` columns on
  `people_agreements` and on the template's agreements, `company` and no check by default. No code
  reads them until step 2. It also stops an older EHOS (decision 4).
- `lib/ehos/deployments/cluster.ex`, `lib/ehos/cluster/v1alpha1/ehos_deployment.ex` and
  `deploy/charts/ehos/files/crds/ehosdeployments.yaml` (modified): `people: "read"` stays, and a key
  beside it holds the two parts. The key is absent for v3 to v8.
- `lib/ehos/people/agreements.ex` and `lib/ehos/template_entries/given_agreement.ex` (modified): a
  spec with that key reads nobody, is not listed as asking, and is given no agreement, by hand or
  from a template (decision 3).
- `lib/ehos/deployments/preview.ex` (modified): it matches the model's `people` on `read` or
  nothing, and must take a file in the new form.
- `lib/ehos_web/live/ehos_yaml_live.ex` (modified): the page shows both parts.
- Tests first: `test/ehos/applications/ehos_yaml_test.exs`, `ehos_yaml_properties_test.exs` and
  `manifest_v2_test.exs` there: the accepted, refused and converted files.
  `test/ehos_web/workload_own_people_api_test.exs` (new): a new-form workload gets a credential and
  is refused every reading, and an agreement to it is refused.
  `test/ehos/template_entries_test.exs`: a template's agreement gives nothing to a new-form
  deployment.
- Docs: [ehos-yaml.md](../ehos-yaml.md), [manifest.md](../manifest.md). A changelog fragment.
- [ ] `mix test test/ehos/applications test/ehos/template_entries_test.exs test/ehos_web/workload_own_people_api_test.exs`
- [ ] `mix precommit`
- [ ] CI's Cluster job, since the custom resource changes

## Step 2: A people agreement has two parts

A people manager agrees to a list and, apart from it, to the check: for an environment, and in
advance on an environment template.

Done when: both parts are given, lowered and withdrawn through the console and the API with the same
record, a wider one than asked is refused, a request with no part changes neither part, a new-form
workload with an agreement still reads nobody, and so does an old-form one whose agreement was
narrowed to `application`. Stop after: yes.

- A migration (new, in `priv/repo/migrations/`): the two columns lose their defaults, so each new
  agreement names both parts. Each row that exists is `company` with no check, from step 1. It also
  stops the release of step 1, which does not read the columns (decision 4). Its rollback is
  refused while an agreement that stands, or a template's, is narrowed to `application`: step 1's
  rollback drops the column, and an older EHOS would then read it as the whole company.
- `lib/ehos/people/agreement.ex`, `lib/ehos/environments/template_people_agreement.ex` (modified).
- `lib/ehos/people/agreements.ex` (modified): `agree` takes the parts. What may be agreed is what
  any deployment in force there asks. What holds is, for each part, the lower of the active
  deployment's and the agreed one, and is ready for step 3. `reading?/2`, which `lib/ehos/people.ex`
  asks before it lists everyone, stays false for the new form, and is true for the old form only
  where the agreed list is `company`.
- `lib/ehos/template_entries.ex`, `lib/ehos/template_entries/given_agreement.ex` (modified): setting
  again changes both parts and the setter; an environment gets the template's parts.
- `lib/ehos/deployments/preview.ex`, `lib/ehos/review.ex`, `lib/ehos/deployments.ex`,
  `lib/ehos_web/controllers/deployment_controller.ex` and `lib/ehos_web/live/deploy_live.ex`
  (modified): the preview names both parts, and a wider list, and the check, show as additions.
- `lib/ehos_web/controllers/agreement_controller.ex`, `template_entry_controller.ex` there,
  `lib/ehos_web/live/people_live.ex`, `application_environment_live.ex` and
  `application_live/template_entries.ex` there (modified): the parts, and what each lets the
  application learn.
- Tests first: `test/ehos/people/agreements_test.exs`, `test/ehos/template_entries_test.exs`,
  `test/ehos_web/controllers/agreement_controller_test.exs`, `template_entry_controller_test.exs`
  there, `test/ehos_web/live/people_agreement_live_test.exs` and
  `application_template_entries_live_test.exs` there. They cover each part up and down, a deployment
  still rolling out, an agreement made before the migration, and today's `ehosctl`, which names no
  part: over a standing agreement, over a template's, and on a template.
  `test/ehos_web/workload_own_people_api_test.exs`: with `list: application` agreed, the list,
  `?in=application` and one person by id are still 403. The same for an old-form workload whose
  agreement was narrowed, by hand or on its template.
- An issue in ehos-tools for the two parts in `ehosctl`, which step 5 builds, and the agree routes'
  rows in [ehosctl.md](../ehosctl.md) naming it.
- Docs: [agreements-api.md](../agreements-api.md), [refusals.md](../refusals.md). A changelog
  fragment, which says to finish the upgrade before anyone narrows an agreement.
- [ ] `mix test test/ehos/people test/ehos/template_entries_test.exs test/ehos_web`
- [ ] `mix precommit`
- [ ] CI's Cluster job, since it ships a migration
- [ ] The people page and the template's page, looked at in the browser

## Step 3: The list names whose people it holds

`GET /api/v1/people` takes `in=company` or `in=application`.

Done when: each list is given only under an agreement that covers it, and following `Link` to the
last page gives that list and nobody else. Stop after: yes.

- `lib/ehos/role_bindings.ex` (modified): the people with a role in an application and environment
  that the version in force declares, as a query that `Ehos.People` narrows and pages. It shares the
  condition of `application_roles/3`, and leaves out agents.
- `lib/ehos/people.ex` (modified): decides by the list named; a new-form workload names it always.
  From here on, the new form reads.
- An index on `role_bindings` by application and environment, only if the query's plan on a table of
  a realistic size shows that it reads other applications' rows.
- `lib/ehos_web/controllers/people_controller.ex` (modified): `in`, `Link` with every parameter, 422
  for an unknown one from a new-form workload, `not_agreed`, and a person with no second factor in
  the answer under `in=application`, and by id under `list: application`.
- Tests first: `test/ehos_web/workload_own_people_api_test.exs`: D-259's *Confirmation* for the
  lists, with a list longer than a page. `test/ehos_web/workload_people_api_test.exs` passes
  unchanged: it is the old form.
- Docs: [people-api.md](../people-api.md), [refusals.md](../refusals.md),
  [the people directory](../architecture/authority/people-directory.md), and the row "An application
  to the people directory and mail" of
  [the threat model](../architecture/cross-cutting/threat-model.md), with reading by a known id as
  what stays open. A changelog fragment.
- [ ] `mix test test/ehos_web/workload_own_people_api_test.exs test/ehos_web/workload_people_api_test.exs`
- [ ] `mix precommit`

## Step 4: An application asks what people may do

The list takes `capability`, and `POST /api/v1/people/capability-checks` answers for named people.

Done when: both agree with the capabilities in a credential issued at the same moment, and what
cannot be answered is refused with a code, never answered `false`. Stop after: yes.

- `lib/ehos/role_bindings.ex` (modified): who of these people holds every one of these capabilities,
  in one query for the roles and one reading of the version in force.
- `lib/ehos/people.ex` (modified): the filter, applied before the page is cut, and the check, with
  its refusals counted apart from the reads'.
- `lib/ehos_web/router.ex`, `lib/ehos_web/controllers/people_controller.ex` (modified): the route,
  under `/api/v1` only, for a workload; a repeated `capability` is 422.
- Tests first: `test/ehos_web/workload_own_people_api_test.exs`: the rest of the *Confirmation*,
  with a person who holds only the first capability, only the last, and both through two roles, and
  a comparison with the `cap` of an issued credential.
- Docs: [people-api.md](../people-api.md), with its warning about a scope before the first example;
  [refusals.md](../refusals.md); the route's row in [ehosctl.md](../ehosctl.md), which says why it
  has no command; P-7's exception in [TESTING.md](../TESTING.md); what a workload may do, in
  [Authority](../architecture/authority.md), [who can act](../architecture/authority/principals.md),
  [the people directory](../architecture/authority/people-directory.md) and the threat model's same
  row, with answers that no row records. A changelog fragment.
- [ ] `mix test test/ehos_web/workload_own_people_api_test.exs`
- [ ] `mix precommit`

## Step 5: The release, the client and `ehosctl`

An application and a people manager use the new form without a call written by hand.

Done when: EHOS, `ehos_contract_auth` and `ehosctl` are released with it, in that order. Stop after:
yes.

- eh-os: a release, as [releases.md](../releases.md) says.
- ehos_contract, `packages/ehos_contract_auth`: the v9 schema and `ehos.manifest/v11` in the
  generator; `lib/ehos_contract/auth/people.ex` names the list, filters by capability and checks
  people, with "no" and "could not tell" as different results; the double in
  `lib/ehos_contract/auth/testing/people.ex`; `docs/people.md`. Its text names no record or issue of
  eh-os.
- ehos-tools, `packages/ehosctl`: the v9 schema; the two parts on `people agree` and
  `env template people agree`, and in `people agreements`; `docs/commands/people.md`. An `ehosctl`
  that meets an EHOS older than the release says so.
- ehos-tools, `packages/ehos_app`: the comments of the generated `ehos.yaml` show `list: application`
  first. A generated application asks for no people.
- Tests first: in each repository, beside the tests of today's `people` commands and client.
- [x] Each repository's own gate and CI

## Step 6: The judge

The whole path, from an application's own code to EHOS on a cluster.

Done when: the judge shows what is expected. Stop after: yes, and then the plan's retro.

- ehos_contract: an example application in `sandbox/` gives a task to a person. It checks first that
  the person who assigns may do so, and checks the chosen person again on save. Its tests cover
  permitted, denied, unavailable and restored, and a capability with a scope.
- `test/cluster/people_directory_test.exs` and `test/support/cluster/people_directory.exs`
  (modified): the application asks in the new form; an agreement, each list, the check, a role taken
  away and a withdrawal, through the ingress.
- `test/cluster/governance_stopped_test.exs` (modified): with the governance plane stopped, the
  check fails and the application serves.
- [ ] CI's Cluster job, green
- [ ] A comment on #2689 with the versions to use and the example, for CRM

## Docs

Each step changes the pages that describe what it adds, in the same pull request. The architecture's
pages, badges and glossary ("People agreement") change with the step that makes them true, as
`ehos-dev:architecture` says.
