---
status: accepted
date: 2026-10-19
decision-makers: [Emil]
consulted: [D-110, D-114, "#597", "EmpoweredHouse/ehos-tools#266"]
---

# D-121 · A pipeline credential exchanged for a pull request reaches only that pull request's ephemeral environment

Amends [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)
in "What the credential may call", and builds on
[D-114](0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)'s
rule that a pipeline names its environments after its application. Both are accepted and are not
rewritten.

## Context and problem statement

D-110's pipeline credential reaches every ephemeral environment of its application
(`docs/deployment-identity-api.md`, "What the credential may call"). The generated CI
(EmpoweredHouse/ehos-tools#266) gives each pull request its own environment,
`<application>-pr-<number>`, made, deployed to and removed by that pull request's run.

A same-repository pull request runs its own `ci.yml`. Its job can therefore call
`ehosctl env remove <app>-pr-<m>` or deploy to it: a colleague's preview of another pull request.
It acts for its author, who already holds `ehos.application.deploy` on the application, and the
record names them. So this is a question of least privilege, not an escalation (#597, found in the
review of the template's CI).

GitHub's OIDC token says which pull request ran a job: on a `pull_request` event, `ref` is
`refs/pull/<number>/merge`. EHOS checks `ref` against the trust (D-110) and records it, but did
not use it to narrow what the credential reaches.

## Decision drivers

1. A preview belongs to its pull request: another pull request's run cannot change or remove it.
2. Runs that are not a pull request's, such as a push to `main` or a run started by hand, keep
   what D-110 gives them: they may manage any of the application's previews, as a clean-up does.
3. Nothing new for a repository or its CI to configure: the template already names the
   environment as the pull request does.
4. A pipeline learns no environment's name it may not act on (D-110's "no environment to it").

## Considered options

1. **A credential exchanged from `refs/pull/<n>/merge` reaches `<application>-pr-<n>` alone**,
   which it may make, extend, remove, deploy to and read. Any other ref keeps the application's
   ephemeral environments.
2. **Record that write access to a trusted repository means all the application's previews**,
   and say so in D-110 and in the template's documentation.

## Decision outcome

Chosen option: **"`refs/pull/<n>/merge` reaches `<application>-pr-<n>` alone"**, because the name
is already the pull request's (D-114, the template), so the narrowing costs a pipeline nothing.
The user chose it on 18 October 2026.

- **At the exchange.** When the token's `ref` is `refs/pull/<n>/merge`, the credential carries the
  environment's name, `ehos_environment`: `<application>-pr-<n>`. The exchange's record says so.
- **On each call.** A credential that carries a name reaches only the ephemeral environment of its
  application with that name, both where an environment is found by its name and where extending
  or removing one decides. Any other environment is no environment to it: `not_found`, as one
  of another application is. It may make only an environment of that name (`name_not_its_own`
  otherwise), and it lists or reads no other.
- **Any other ref** (`refs/heads/…`, `refs/tags/…`) carries no name and reaches the application's
  ephemeral environments as D-110 says.

### Consequences

- Good, because a pull request's run cannot remove or deploy over another pull request's preview,
  whoever wrote it.
- Good, because nothing changes for a repository: the template already makes `<app>-pr-<n>`.
- Bad, because a pull request's run that names its environment otherwise (a CI that is not the
  template's) is refused, as `name_not_its_own`. Mitigation: the refusal says what the name must
  be, in the API's documentation.
- Bad, because cleaning up another pull request's leftover preview needs a run of another ref, or a
  person. That is what the template's `preview-remove` on close, and expiry (D-98), already do.
- Bad, because it holds only as far as the trust's refs let it. A trust that also accepts an
  unprotected branch lets a pull request's author push that branch and run there, unpinned.
  Mitigation: the trust shows a `branches` warning for that combination; the template's trust
  accepts `refs/pull/*/merge` alone.
- Bad, because two repositories trusting one application share its pull requests' numbers, and
  so the pull requests numbered alike reach the same preview. Mitigation: most applications have
  one repository; a pin per trust is #660.
- Bad, because `<application>-pr-<n>` is the only name a pull request may make, so an environment
  of that name made otherwise (by a person, or by an application whose own name ends in `-pr`)
  blocks it until removed or expired. An application whose name and the pull request's number
  make more than 54 characters (`Environment.max_name_length/0`) gets a name too long to make.
- Neutral: a `refs/pull/…` ref that names no number reaches no environment, rather than all of
  them.
- Neutral: a re-run started by someone else keeps the original pusher as `actor` (#597's note).
  Who is recorded is unchanged by this record.

### Confirmation

- `test/ehos/deployment_identities/exchange_test.exs`, "for a pull request's run, names the one
  environment it reaches" and "for a run of a branch, names none": `ehos_environment` is
  `<app>-pr-7` for `refs/pull/7/merge`, and absent for `refs/heads/main`.
- `test/ehos_web/deployment_identity_api_test.exs`, "a pull request's credential reaches its own
  preview alone": it is answered `not_found` for a colleague's `<app>-pr-8` on every route, makes
  no `<app>-pr-9`, and makes, deploys to and removes its own `<app>-pr-7`; and "a pull request's
  credential extends and removes no other preview, however it is given one", in the domain.
- `test/ehos/deployment_identities/exchange_test.exs`, "for a pull request's ref that names no
  number, reaches no environment at all".
- `test/ehos/deployment_identities_test.exs`: a trust that accepts pull requests beside an
  unprotected branch or tag is warned of (`branches`).

## Pros and cons of the options

### `refs/pull/<n>/merge` reaches `<application>-pr-<n>` alone

- Good, because a preview's reach follows the pull request that owns it.
- Bad, because the rule binds EHOS to the template's name for a preview.

### Record that write access means all previews

- Good, because nothing changes.
- Bad, because any pull request in a repository can remove its colleagues' previews, which the
  template's own per-pull-request design does not mean.

## More information

Decided under #597, found in the review of EmpoweredHouse/ehos-tools#266's template.

Revisit if previews are named otherwise than `<application>-pr-<n>`, or if a pull request from a
fork is ever given an environment (D-110 gives it none).
