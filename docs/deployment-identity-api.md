# The deployment identity API

An application's CI deploys its candidates to its ephemeral environments with no stored secret.
Its administrator trusts a GitHub repository once. A job there then exchanges the token GitHub
Actions gives it for a ten-minute credential that reaches only that application's ephemeral
environments, on behalf of the person whose GitHub account started the run
([D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)).
These calls set, list and remove the trusts, through the same functions as the application's
console page, with the same capabilities and the same audit record. `ehosctl trusts`,
`ehosctl github` and `ehosctl people github` call them, and in a GitHub Actions job `ehosctl`
makes the exchange at the installation `EHOSCTL_URL` names
([T-18](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0018-in-a-github-actions-job-ehosctl-talks-to-the-installation-ehosctl-url-names-and-exchanges-the-job-s-token-for-each-credential-keeping-nothing.md)).
Set by Stage 8's step 5 ([#530](https://github.com/EmpoweredHouse/eh-os/issues/530)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal. A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md) and the page's own sentence.

## A trust

A trust names:

- **the repository** by GitHub's two ids, `repository_owner_id` and `repository_id`, with
  `repository` (`owner/name`) kept for display. A transfer to another owner, or a repository deleted
  and made again under the same name, does not keep the ids, so it is a stranger to the trust; a
  rename keeps them, and the trust. EHOS
  makes no call to GitHub; `gh api repos/OWNER/NAME --jq '.owner.id, .id'` prints the ids;
- **`refs`**, one to twenty refs it accepts, each exact (`refs/heads/main`) or with `*` for one
  whole path segment (`refs/heads/release/*`, `refs/pull/*/merge`). The segment after `refs/` is
  always named (`heads`, `tags`, `pull`), so the warnings below see what a trust accepts;
- **`environments`**, at most twenty GitHub environments, each named once whatever its case, as
  GitHub compares them. When there are any, a token must also name one of them. GitHub makes an environment a workflow names if none exists, with no protection
  rules, so an environment only narrows the refs;
- **`ref_protected`**, `true` to accept only a ref GitHub reports protected;
- **`workflow`**, optionally the one workflow it accepts, as `.github/workflows/<file>.yml`. It
  narrows only on a protected ref: on another, anyone who can push can change the file.

A trust is never edited: a change is a removal and a new trust. It is never deleted either: a
removed trust keeps its row, which the audit record names, and its repository may be trusted again.
One trust in force per application and repository, and at most 50 in force per application.

An answer carries `warnings`:

- `pull_requests`, when it accepts `refs/pull/…`: the repository's "Send write tokens to workflows
  from fork pull requests" must stay off, since with it on a fork's pull request gets a token whose
  claims do not say it is a fork's;
- `tags`, when it accepts `refs/tags/…` without `ref_protected`: anyone who can write to the
  repository can push a tag no ruleset protects;
- `branches`, when it accepts `refs/pull/…` and also `refs/heads/…` or `refs/tags/…` without
  `ref_protected`: a pull request's run reaches its own preview alone (D-121), but a branch's or a
  tag's run reaches every preview of the application, and anyone who can push one it accepts can
  run there.

## Who may do what

| Call | Needs |
| --- | --- |
| Setting and removing a trust | `ehos.role_binding.manage` and `ehos.application.deploy`, both on the application |
| Listing | either of them on the application |

`ehos.administrator` and `ehos.application_administrator` hold both; the platform's operator holds
only the second. A trust grants no capability, since each exchange checks the person a run acts
for. It decides which code acts for everyone who pushes to the repository, which is why setting it
needs what binding a role needs. Setting and removing are recorded as `deployment_identity.trust`
and `deployment_identity.untrust`, allowed or refused, with what the trust accepts; a refused list
is recorded as `deployment_identity.read`. An application that does not exist is told only to
someone who holds either capability somewhere; anyone else is answered 403.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/deployment-trusts` | 200 `{"application", "trusts": [trust]}`, those in force, newest first; with `?removed=true`, then the 100 newest removed ones |
| `POST /api/v1/applications/:name/deployment-trusts` with `{"repository", "repository_owner_id", "repository_id", "refs", "environments", "ref_protected", "workflow"}` | 201 `{"trust": trust}`. 422 `invalid` with `fields` for a field that does not fit, `repository_id` among them when the repository is already trusted for the application. 409 `too_many_trusts` when the application already has 50 in force |
| `DELETE /api/v1/applications/:name/deployment-trusts/:id` | 200 `{"trust": trust}`, with `removed_at` and `removed_by_id` set. 404 `not_found` for a trust not in force |

A trust is `{"id", "repository", "repository_owner_id", "repository_id", "refs", "environments",
"ref_protected", "workflow", "warnings", "created_by_id", "created_at", "removed_by_id",
"removed_at"}`. Its `id` is its deployment identity's principal, which the audit record names when
it acts.

## The exchange

A job with `permissions: id-token: write` asks GitHub for a token whose audience is EHOS's issuer
URL, then sends it to `POST /oauth/token` as a form (RFC 8693):

| Parameter | Value |
| --- | --- |
| `grant_type` | `urn:ietf:params:oauth:grant-type:token-exchange` |
| `client_id` | `github-actions`, a name EHOS reserves; no client authentication is sent |
| `subject_token` | GitHub's token |
| `subject_token_type` | `urn:ietf:params:oauth:token-type:id_token` |
| `audience` | `ehos` |
| `resource` | `<EHOS>/api/v1/applications/<name>`, which of the repository's trusts is meant; it may be left out when one application trusts the repository |

It answers 200 `{"access_token", "issued_token_type": "urn:ietf:params:oauth:token-type:access_token",
"token_type": "Bearer", "expires_in": 600}`, with no refresh token: a job that runs longer asks
GitHub for a new token. The credential is EHOS's own for the audience `ehos`
([D-33](adr/0033-credential-format-and-keys.md)); its `sub` is the trust's deployment identity,
`client_id` is `github-actions`, and `ehos_on_behalf_of` names the person it acts for. No
application accepts it.

**What is checked, in order.**

1. GitHub's token verifies:
   - its issuer is `https://token.actions.githubusercontent.com`;
   - its audience is EHOS's issuer URL, never GitHub's default;
   - `RS256`, against GitHub's published keys, which each node fetches and keeps;
   - its expiry, with a minute's leeway.
2. A trust in force names its repository's id and its owner's id. A repository transferred to
   another owner keeps its id, and is a stranger to the trust.
3. That trust is the one `resource` names, or the repository's only one.
4. The trust accepts its ref, and its environment, protection and workflow where the trust names
   them.
5. Its event is `pull_request`, `push` or `workflow_dispatch`.
6. It has not been exchanged before. Its `jti` is kept until two minutes past its expiry.
7. Its actor is a GitHub account linked to a person who is not disabled.
8. That person holds `ehos.application.deploy` on the application.

Every refusal answers 400 `invalid_grant` with no detail, so a caller learns nothing a reader of
the audit record does not. Every request of a trusted repository counts toward its limit, 60 a
minute, refused or not. Past it the answer is 429 `slow_down`, as for the token endpoint's other
grants, and at most one refusal a minute per repository on each node is a row; the rest are
counted. So is a run of a GitHub account linked to nobody: one a repository and account each ten
minutes is a row, which a person claims the account from, and the rest are counted. A request that is not such an exchange answers `invalid_client`, `invalid_request` or
`invalid_target`.

**What is recorded.**

- **Exchanges of a trusted repository**, from step 3 on: each is a `deployment_identity.exchange`
  row, accepted or refused, in the application's scope with the trust as its subject. A request
  that names no application, for a repository several applications trust, is a row in each. The row
  keeps the repository, ref, event, environment, workflow, commit, run and its attempt, and the
  GitHub account, each cut to 255 bytes. When accepted, it also keeps the person and the
  credential's `jti`.
- **Refusals before that**, which anyone can send, are counted on each node. They are written once
  a minute as one `deployment_identity.exchange_refused` row per reason, with the count and a
  sample of key and repository ids
  ([D-39](adr/0039-audit-record-of-platform-decisions.md), as D-110 amends it).

## GitHub accounts

A run is attributed to the person its GitHub account is linked to. Linking takes two people, and
nobody types an id or a login: the person claims the account from one of their own refused runs,
whose id and login GitHub signed, and a people manager who is not them confirms it. Where nobody
else holds `ehos.people.manage`, the only people manager confirms their own claim, recorded as a
self-confirmation ([D-152](adr/0152-a-people-manager-confirms-their-own-github-account-only-when-nobody-else-may-and-it-is-recorded-as-a-self-confirmation.md)). A login is
whatever its owner chose, so the people manager is shown the run itself, and whether someone else
claims the same account, and checks with the person outside EHOS. A bot's account, a login ending
in `[bot]`, is never offered or linked. Only a confirmed link holds the account, so a claim cannot
block a colleague's. Each step is recorded as `github_account.claim`, `.confirm` or `.remove`,
and a confirmation with `self_confirmed`.

The runs one may claim from are those of the applications one may deploy anywhere in them: a
refused run names only its application, since its environment is decided later.

| Call | Needs | Answer |
| --- | --- | --- |
| `GET /api/v1/me/github-accounts` | a person | 200 `{"accounts": [account], "claimable": [run]}`: one's accounts, and the exchanges of the last week refused as `actor_unknown` in the applications one may deploy, one per account, at most 20 |
| `POST /api/v1/me/github-accounts` with `{"exchange": id}` | a person, and a claimable exchange | 201 `{"account": account}`; 422 `not_claimable` |
| `DELETE /api/v1/me/github-accounts/:id` | the account's person, or a people manager | 200 `{"account": account}` with `removed_at` |
| `GET /api/v1/github-accounts` | `ehos.people.manage` | 200 `{"accounts": [account with "person": {"id", "email"}, "run", "contested" and "confirmable"]}`, the claims waiting, the oldest first: `run` is what GitHub signed of the run it was claimed from (repository, ref, event, commit and the run's page on GitHub), `contested` says another person claims the same account, and `confirmable` whether the caller may confirm it |
| `POST /api/v1/github-accounts/:id/confirm` with `{"github_id": id}` | `ehos.people.manage`, not the account's person unless no other person, not disabled, holds it | 200 `{"account": account}`; 409 `changed` when the claim is no longer the one shown, `self` for one's own while another people manager may confirm it, `already_linked` when another person has the account |
| `DELETE /api/v1/github-accounts/:id` | the account's person, or `ehos.people.manage` | 200 `{"account": account}` |

A run is `{"exchange", "github_id", "login", "repository", "ref", "event_name", "sha", "run_url",
"at"}`, what GitHub signed of it, `run_url` its page on GitHub.

An account is `{"id", "person_id", "github_id", "login", "claimed_at", "confirmed_at",
"confirmed_by_id", "removed_at"}`. Once an account is removed, its next run is refused.

## What the credential may call

A pipeline's credential is admitted only on these routes, each also open to a person's credential
as before:

| Route | What the pipeline does with it |
| --- | --- |
| `POST /api/v1/environments` with `"type": "ephemeral"` | makes an ephemeral environment of its application from a template |
| `POST /api/v1/environments/:name/extend` | extends one |
| `DELETE /api/v1/environments/:name` | removes one, with its name as `confirm` |
| `GET /api/v1/environments/:name` | reads one |
| `POST /api/v1/deployments`, `POST /api/v1/deployments/preview` | deploys a candidate there, or previews it |
| `GET /api/v1/applications/:name/environments/:environment/deployments` | follows its deployments there |
| `POST /api/v1/applications/:name/builds` | registers a build of its application, from any ref its trust accepts ([builds-api.md](builds-api.md), D-146); it reaches no environment |
| `GET /api/v1` | what this EHOS offers |

On every one of them, an environment that is not an ephemeral one of its application is no
environment to it: its name answers `not_found`, the same as a name that is no environment's, so
it learns no other's. It may read them from its first run, before any exists. The deprecated `/api/…`
paths of the same routes admit it too, until 0.6 removes them.

A path that `/api/v1` does not have answers 404 `no_route`, as it does for each credential. Every
other route of `/api/v1` answers 403 `deployment_identity`, and the refusal is an `api.call`
row naming the identity and the person it acts for, at most 60 a minute of one credential and 60
of all its identity's; past them it is refused all the same, unrecorded. At `/oauth` it is no
person's.

**The names it makes.** Environment names are the installation's, one each, so a pipeline makes
only names that start with its application's name and a dash, `ledger-pr-12` for `ledger`
(`name_not_its_own` otherwise): whether a name is taken then tells it only of its own
application's.

**A pull request's run reaches its own preview alone**
([D-121](adr/0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)). When the token's `ref` is `refs/pull/<n>/merge`, the credential names one
environment, `ehos_environment`: `<application>-pr-<n>`, `ledger-pr-12` for pull request 12. On
every route above it reaches that environment alone. Any other is no environment to it
(`not_found`), and it makes no environment of another name (`name_not_its_own`). A run of any
other ref, a push to `main` or a run started by hand, names none and reaches the application's
ephemeral environments, to clean them up, for example. The exchange's record says which one a
credential reaches, as `reaches`. A `refs/pull/…` ref that names no pull request's number reaches
no environment at all.

This holds as far as the trust's refs let it: a trust that also accepts an unprotected branch
lets a pull request's author push that branch and run there, unpinned (the `branches` warning).
Two repositories trusting one application share its pull requests' numbers, so the pull requests
numbered alike in each reach the same preview.

**Two locks.** The router admits it on those routes alone. On them, `Ehos.Authority` allows a
deployment identity only `ehos.application.deploy`, and `ehos.application.register` for a first
deployment's authority (D-52), only on its application and in its application's ephemeral
environments, and only while the person it acts for holds the same there. Its scopes are those
environments alone, so none contains production or another application.

**Checked on each call.** The identity, its trust, its person and the GitHub account the credential
names are read together, then the person's `ehos.application.deploy` on the application. It is
refused at once, 401 `revoked` and recorded, when:

- its trust is removed;
- its person is disabled;
- the GitHub account is unlinked;
- the person no longer holds `ehos.application.deploy` there.

It is limited to 600 calls a minute per credential, since every job of a repository acts as one
identity, and to 2400 a minute per identity, so fresh credentials do not multiply it without end.
Every job of a repository shares those, and the 60 exchanges a minute: one job that loops can make
its siblings wait a minute, which is the cost of counting per repository.

A trust removed, or a person unlinked, while a call is already deciding does not stop that call:
the check is the call's first step, and the next call is refused.

**What it leaves.**

- A deployment it makes has `deployed_by` = the person and `deployed_through` = the identity.
- An ephemeral environment it makes is the person's.
- Every row it causes names the identity as its actor and the person as `on_behalf_of`.
- Where an installation turns four eyes on, they keep that person from approving the candidate's
  promotion (D-105, D-128).
