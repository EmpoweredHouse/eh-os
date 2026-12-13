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
`warnings` names what to check before a run deploys. `pull_requests`, `tags` and `branches` are
about the refs that the trust accepts. `no_github_app` says that the installation has no GitHub
App, so no person can link the account that starts a run.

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

Every refusal answers 400 `invalid_grant`. Only `actor_unknown` has a description: it says how to
link the GitHub account that started the run. EHOS gives it only to a token that passed every
other check. Every other refusal has no detail, so a caller learns nothing that a reader of the
audit record does not. Every request of a trusted repository counts toward its limit, 60 a
minute, refused or not. Past it the answer is 429 `slow_down`, as for the token endpoint's other
grants, and at most one refusal a minute per repository on each node is a row; the rest are
counted. So is a run of a GitHub account linked to nobody: one a repository and account each ten
minutes is a row, and the rest are counted. A request that is not such an exchange answers `invalid_client`, `invalid_request` or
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

EHOS attributes a run to the person who has the run's GitHub account linked. A person links their
own account when they sign in with GitHub through the installation's GitHub App. Nobody confirms
the link, and nobody types an id or a login: GitHub names the account. Each link is recorded as
`github_account.link`, and each removal as `github_account.remove`
([D-222](adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)).

| Call | Needs | Answer |
| --- | --- | --- |
| `GET /api/v1/me/github-accounts` | a person | 200 `{"accounts": [account]}`: one's own links, the newest first, 50 a page. 422 `invalid` when `after` is not a cursor this API gave |
| `DELETE /api/v1/me/github-accounts/:id` | the account's person, or a people manager | 200 `{"account": account}` with `removed_at` |
| `GET /api/v1/github-accounts` | `ehos.people.manage` | 200 `{"accounts": [account]}`: every person's links, the newest first |
| `DELETE /api/v1/github-accounts/:id` | the account's person, or `ehos.people.manage` | 200 `{"account": account}` |
| `POST /api/v1/me/github-accounts/attempts` | a person who may open the console | 201 `{"attempt": attempt, "url"}`: an attempt to link an account, and the console's page to open |
| `GET /api/v1/me/github-accounts/attempts/:id` | the attempt's person | 200 `{"attempt": attempt}`. 404 `not_found` to anyone else |

A full page of one's own links names the next page in a `Link` header,
`<…?after=<cursor>>; rel="next"`, as the audit record's pages do. The cursor is opaque: give it
back as it is. A page that is not full is the last, and has no `Link`. When the last page is full,
the page after it is empty.

An account is `{"id", "person_id", "github_id", "login", "linked_at", "proof", "removed_at"}`.
`proof` is `github_sign_in`, or `run_claim` for a link that a people manager confirmed before
D-222. When the installation's GitHub App first names a GitHub user, EHOS removes each `run_claim`
link. After EHOS removes an account, it refuses the next run of that account.

### Link an account from a terminal

`ehosctl github link` links an account in four steps:

1. `ehosctl` starts an attempt with `POST /api/v1/me/github-accounts/attempts`.
2. `ehosctl` opens the answer's `url` in the browser. The console's page names the person who is
   signed in there, and asks for a sign-in within the last 10 minutes.
3. The person selects **Link a GitHub account** and authorizes the GitHub App on GitHub. GitHub
   sends the browser back to the console, which links the account.
4. `ehosctl` reads `GET /api/v1/me/github-accounts/attempts/:id` until its `outcome` is not
   `waiting`.

An attempt is `{"id", "outcome", "revoke_failed", "expires_at"}`:

- `outcome` is `waiting`, `linked`, or the refusal that ended the attempt, as
  [refusals.md](refusals.md#linking-a-github-account) names it.
- `revoke_failed` is `true` when GitHub may still hold the person's authorization of the app.
  Then the person revokes it on GitHub, under *Settings*, *Applications*, *Authorized GitHub Apps*.
- `expires_at` is 10 minutes after the start. An attempt still `waiting` then ends.

If the browser is signed in to the console as another person, the page refuses the attempt as
`not_yours` and ends it. A new start ends the person's earlier attempt that did not reach GitHub.
The start is refused as `no_github_app` (409) when the installation has no GitHub App, and as
`too_many_attempts` (429) past 10 starts a minute.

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
