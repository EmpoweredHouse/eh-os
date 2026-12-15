---
status: accepted
date: 2026-10-16
decision-makers: [Emil]
consulted: [D-31, D-33, D-37, D-39, D-47, D-52, D-81, D-89, D-98, D-100, D-103, D-105, "#530"]
---

# D-110 · A pipeline deploys as its application's deployment identity, trusted per GitHub repository, exchanging GitHub Actions' token for a credential that reaches only that application's ephemeral environments, on behalf of the person whose GitHub account started the run

*Amended by [D-114](0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md) (accepted, 16 October 2026):* a disabled person's run is refused as
`actor_not_permitted`, the plug refuses the credential as `deployment_identity`, and a pipeline
names the environments it makes `<application>-…`.

*Amended by [D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md) (26 October 2026):* the plug admits a pipeline's credential on
`POST /api/v1/applications/:name/builds` as well, to register a build, which deploys nothing.

*Amended by [D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md) (4 November 2026):* step 6's template previews a pull request only
when its repository sets the variable `EHOS_PREVIEWS` to `true`; otherwise a person deploys a build from the console or
with `ehosctl`.

*Amended by [D-222](0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md) (accepted, 11 December 2026, not built yet):* a person links their GitHub
account by signing in with GitHub through a GitHub App the installation registers, and no one
confirms it; *How a GitHub account is linked to a person* no longer holds once it is built.

Amends [D-39](0039-audit-record-of-platform-decisions.md) for one kind of refusal: exchanges
anyone can send that match no trust are counted into one row a minute (see *What is recorded*).

## Context and problem statement

Only a person deploys to EHOS today. The template's CI builds the image and pushes it by digest,
and then a person runs `ehosctl deploy` by hand. [D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)
signs a person in from a terminal, says that "machines still never sign in", and leaves pipelines
to "Stage 8's deployment identity". The architecture's
[old document](https://github.com/EmpoweredHouse/eh-os/blob/04d7e78a/docs/ARCHITECTURE.md#who-is-calling) says that CI
"authenticates as its own deployment identity", which "has no record". This is that record.

Stage 8 needs it for step 6: a pull request opens an ephemeral environment, a candidate is deployed
there, and the environment is removed when the pull request closes, all from the application's CI
with no secret stored in the repository. Four earlier records constrain what the identity may do:

- [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md):
  an ephemeral environment belongs to one application and is made by whoever holds
  `ehos.application.deploy` on it;
- [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md): a deployment that puts another
  authority in force, a first one in an environment included, also needs
  `ehos.application.register` there;
- [D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md):
  the CI identity "will hold `ehos.application.deploy`" and not `ehos.secret.manage`. This record
  keeps the second half. On the first it differs in form: the identity holds no role, and is allowed
  deploying only while the person it acts for holds it (see *The deployment identity*);
- [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md):
  production is reached only by promotion, and "when step 5's deployment identity deployed the
  candidate, its record names the person a deployment by it is attributed to, and four eyes
  excludes that person".

[FM-17](../TESTING.md#authority) asks that "a deployment credential used as a runtime credential,
and the reverse" be refused, so an application that is compromised cannot deploy a new version of
itself ([the old document, §4.1](../architecture/authority/principals.md)).

GitHub Actions gives a job that asks for it (`permissions: id-token: write`) an OpenID Connect token
signed by `https://token.actions.githubusercontent.com`. The token names:

- the repository and its owner, by name and by immutable id;
- the ref, the event, the workflow and the run;
- the GitHub account that started the run, with an audience the job chooses.

Any step of that job can ask for more such tokens until the job ends. A workflow run by a pull
request from a fork gets no token. The exception is a private repository whose administrator turns
on "Send write tokens to workflows from fork pull requests". On 14 October 2026 the user decided
that a pull request from a fork gets no environment.

What EHOS has today:

- its token endpoint, `/oauth/token` (`Ehos.SignIn.Token`), with `authorization_code`,
  `refresh_token` and `client_credentials`.
  - Every grant authenticates a client first, with `private_key_jwt`, or `none` for the terminal
    alone (D-89).
  - Each client assertion's `jti` is kept in `sign_in_client_assertions` until 60 seconds past its
    expiry, on every replica.
  - It is built on Attesto 2.1.0, which offers no token-exchange grant on the server's side.
- principals of three kinds, `person`, `agent` and `workload` (`Ehos.Accounts.Principal`), and a
  scope with a `person`, a `workload` or neither (`Ehos.Accounts.Scope`). Every context authorizes
  `scope.person` through `Ehos.Authority.allowed?/3`. An agent is allowed only what its owner also
  holds (D-47);
- `EhosWeb.Plugs.APIAuth`, which admits a person's credential on every route of `/api/v1`. It admits
  a workload's only where a pipeline says `workloads: true` (D-81), and elsewhere answers 403,
  recorded;
- `deployments.deployed_by_id` and `promotions.requested_by_id`, which reference `principals`,
  not `people`;
- `Ehos.Deployments.deploy/5`, which reaches `Applications.record_version/2`, which needs
  `scope.person`;
- `Ehos.Promotions`, whose four eyes compares the approver with the candidate's `deployed_by_id` and
  the promotion's `requested_by_id`.

## Decision drivers

1. **No stored secret.** Nothing in the repository, the runner or EHOS outlives one job. A secret
   that lives in a repository's settings can be copied by anyone who can change a workflow.
2. **No more reach than a developer.** A pipeline does what the person on whose behalf it runs could
   do in ephemeral environments of that one application, and never more. It never reaches
   production, a promotion, an approval or a secret's value.
3. **Four eyes holds through CI as it holds by hand.** The person a CI deployment is attributed to
   cannot approve its promotion, exactly as the person who deploys by hand cannot (D-105).
4. **Deployment and runtime credentials stay apart** (FM-17), in both directions.
5. **Fail closed.** A check written before this record, or one that forgets it, must refuse the
   pipeline, never take it for a person.
6. **Standards, and community-proven verification.** A grant an engineer can look up, and tokens
   verified with the JOSE library EHOS already uses ([D-33](0033-credential-format-and-keys.md)).
7. **Every exchange is accounted for**, accepted or refused, with enough to find the run that asked
   ([D-39](0039-audit-record-of-platform-decisions.md), [FM-21](../TESTING.md#authority)). Neither
   the record nor a rate limit can be used up by requests anyone can send.

## Considered options

The shape of the decision is how a pipeline proves itself:

1. **Trust GitHub Actions' OIDC token per application**, and exchange it at EHOS's token endpoint
   for a credential of a deployment identity (RFC 8693 token exchange).
2. **A long-lived token** made in the console and stored in the repository's secrets.
3. **A GitHub App** that EHOS registers, which verifies the repository through GitHub's API.

The questions inside option 1 are under "Pros and cons", each with the options weighed:

- the grant;
- who a deployment is attributed to, and how a GitHub account is linked to a person;
- the principal's kind, and where the person it acts for is kept;
- who sets a trust.

## Decision outcome

Chosen option: **1, trust GitHub Actions' OIDC token per application**. It needs nothing stored
anywhere (driver 1). It is how PyPI's and npm's trusted publishing and the clouds' workload
identity federation let GitHub Actions in.

### A trust

A **trust** says that GitHub Actions in one repository may deploy one application on behalf of the
people who start its runs. It holds:

- the application;
- the repository, by its immutable `repository_owner_id` and `repository_id`, with its
  `owner/name` kept for display. A repository renamed, transferred, or deleted and made again under
  the same name is then a different repository;
- **the refs it accepts**, each an exact ref (`refs/heads/main`) or a pattern whose `*` matches one
  path segment (`refs/heads/release/*`, `refs/pull/*/merge`);
- **the GitHub environments it accepts**, by name, possibly none;
- **whether it requires a protected ref** (the token's `ref_protected`);
- **optionally, the workflow** it accepts, by its path in the repository (from `job_workflow_ref`);
- who set it and when, and who removed it and when.

A trust is not edited. A change is a removal and a new trust. At most one trust that is not removed
exists per application and repository, held by a unique index on the rows not removed. An
application may have several, a second repository's. A repository may be trusted by several
applications, a monorepo's.

**A token is accepted when** all of these hold:

- its ref matches one of the refs;
- if the trust names environments, its `environment` is one of them;
- if the trust requires a protected ref, `ref_protected` is true;
- if the trust names a workflow, the token's workflow is that one.

A trust with no ref accepts nothing. An environment never widens the refs. A workflow names its
environment itself, and GitHub creates one with no protection rules if it does not exist. EHOS
cannot see those rules, so an environment only narrows a trust. A pinned workflow narrows only on a
protected ref. On any other ref, someone with write access can change the pinned file on a branch
or call it from a new workflow.

**The console warns** on a trust that accepts `refs/pull/*/merge` that the repository's "Send write
tokens to workflows from fork pull requests" must stay off. It warns on one that accepts
`refs/tags/*` without a protected ref, since anyone with write access can push a tag that no ruleset
protects.

**Who sets it.** Someone holding both `ehos.role_binding.manage` and `ehos.application.deploy` on
the application, in practice its administrator.

- **Why both.** A trust grants no capability, since each exchange checks the person's own. What it
  decides is which code may act with the authority of everyone who pushes to that repository: every
  workflow in it, and every action and dependency those workflows run. That is a decision about who
  acts for whom, so it belongs with the people who decide bindings
  ([D-31](0031-roles-and-the-union-credential.md)). A developer who holds only
  `ehos.application.deploy` cannot trust a repository of their own.
- **Where.** The console's application page, `/api/v1` and `ehosctl` set, list and remove trusts.
- **Recorded** as `deployment_identity.trust` and `deployment_identity.untrust`.
- **A trust is never deleted.** Removing it marks it removed and disables its identity, whose
  principal is kept for the record. The next exchange and every call by a credential already issued
  are refused (see *What the credential may do*).

### Verifying GitHub's token

- **Issuer** `https://token.actions.githubusercontent.com`, exactly. GitHub Enterprise Server,
  whose issuer differs, waits until an installation needs it.
- **Cheap checks first.** Before any key is looked up, the token must parse, its header's `alg` be
  `RS256` and its unverified `iss` and `aud` be the expected ones. Anything else is refused without
  touching the cache.
- **Keys** come from `https://token.actions.githubusercontent.com/.well-known/jwks`. The URL is fixed
  in EHOS and not discovered, so a changed discovery document cannot point elsewhere.
  - **Fetching.** Each governance node fetches them with Req: TLS verified, no redirects, five
    seconds at most, the body at most 64 KiB. It keeps only RSA keys whose `use` is `sig`. One fetch
    runs at a time on a node.
  - **Refreshing.** They are fetched again every hour, or sooner if the response's `Cache-Control`
    says so, but never more than once a minute. A token whose `kid` is unknown makes the node fetch
    again, within the same once a minute.
  - **Replacing.** A successful fetch replaces the set, so a key GitHub withdrew stops being
    accepted within the hour.
  - **When GitHub cannot be reached**, the last set is kept for up to six hours. Past that, an
    exchange is refused as `keys_unavailable`. Restarting the governance plane clears the cache.
- **Verified with JOSE**, as EHOS's own credentials are. `joken_jwks`, which would fetch the keys,
  depends on Tesla and hackney, which this repository does not use (`AGENTS.md`). Fetching one
  fixed URL with Req and caching it is a few dozen lines, tested here.
- **Audience**: EHOS's issuer URL (`Credentials.issuer/0`). The workflow asks GitHub for a token for
  that audience. GitHub's default audience, the repository owner's URL, is refused, so a token minted
  for another service is never accepted here.
- **Time**: `exp`, `nbf` and `iat`, with sixty seconds' leeway.
- **Events: an allow-list.** Only `pull_request`, `push` and `workflow_dispatch` are accepted. Every
  other event is refused as `event_refused`, whatever the trust says:
  - `pull_request_target`, `workflow_run`, `issue_comment` and the other events that run the base
    repository's workflow with its token, which a fork's pull request can start;
  - `schedule`, whose actor is whoever last changed the line;
  - Dependabot's `dynamic`;
  - events GitHub adds later.

### The exchange

**RFC 8693 token exchange at `/oauth/token`:**

- `grant_type=urn:ietf:params:oauth:grant-type:token-exchange`;
- `subject_token`, GitHub's token, and
  `subject_token_type=urn:ietf:params:oauth:token-type:id_token`;
- `audience=ehos`, the only audience it issues for;
- `resource`, the application's address in EHOS's API (`<EHOS>/api/v1/applications/<name>`), which
  says which of a repository's trusts is meant;
- `client_id=github-actions` and no client authentication. GitHub's token is the proof, as at
  Google's and AWS's federation endpoints. `Ehos.SignIn.Token` changes for this: `none` is accepted
  for the terminal and for this grant, and for nothing else. `github-actions` is a name reserved by
  EHOS, as `ehosctl` is, never a registered client.

The response is `access_token`, `issued_token_type=urn:ietf:params:oauth:token-type:access_token`,
`token_type=Bearer` and `expires_in=600`, with no refresh token. A job that runs longer exchanges a
new token from GitHub. Discovery lists the grant in `grant_types_supported`.

**The checks, in order.** Nothing before step 3 touches the database.

1. **The token verifies** (*Verifying GitHub's token*), the cheap checks first.
2. **Its repository is trusted.** Its `repository_id` is in an in-memory set of the repository ids
   that a trust not removed names, refreshed when a trust changes. Otherwise it is refused as
   `no_trust`.
3. **The trust is the one the request names.** The trust for its repository and the `resource`'s
   application exists and is not removed. Otherwise it is refused as `no_trust`, or as
   `ambiguous_application` when `resource` is missing and the repository has several trusts.
4. **The trust accepts it**, or it is refused as one of:
   - `ref_not_accepted`;
   - `environment_not_accepted`;
   - `ref_not_protected`;
   - `workflow_not_accepted`.
5. **Its event is on the allow-list**, or it is refused as `event_refused`.
6. **It is used once.** Its issuer and `jti` are inserted into PostgreSQL, kept until sixty seconds
   past its `exp`. The insert is atomic and refuses a pair already there, so a second exchange of
   the same token, on any node, is refused as `replayed`. This is how `sign_in_client_assertions`
   already works. A token copied from a log is then worth nothing once used. It does not stop code
   running in the job from asking GitHub for a fresh one (see *Consequences*).
7. **Its actor is linked.** The GitHub account that started the run (`actor_id`) is linked to an
   EHOS person who is not disabled, or the exchange is refused as `actor_unknown`.
8. **The person may deploy.** That person holds `ehos.application.deploy` on the trust's application,
   or the exchange is refused as `actor_not_permitted`.

The token endpoint answers `invalid_grant` with no detail, so a caller learns nothing from a refusal
that a reader of the record does not.

**Rate limits.**

- **No limit before the trust is known.** Verifying a token costs a parse, three comparisons and
  one RSA check in memory, so nothing before step 2 is worth protecting with a bucket anyone could
  empty. A limit shared by every caller would let anyone, with junk tokens, stop every
  application's CI.
- **A limit per trusted repository**, counted from step 3, so only that repository's own runs use
  its allowance. Refused as `rate_limited`, recorded.
- **On the API**, the identity's calls are limited per credential (its `jti`), not per principal.
  Every job of a repository shares one identity, and twenty pull requests whose jobs follow their
  deployments would otherwise use up each other's allowance.

### The deployment identity

A principal of a fourth kind, **`deployment_identity`**: one per trust, made with it, its id shared
with the trust's row ([D-37](0037-principals-share-one-key.md)).

**Its credential** is D-33's for the audience `ehos`:

- ten minutes, `sub` the identity's id, `cap` empty, `client_id` `github-actions`;
- **`ehos_on_behalf_of`**, the id of the person it acts for, which EHOS signs, so nobody can change
  it;
- recorded at issuance in the exchange's audit row, with the person and the credential's `jti`.

**No application accepts it.** Its audience is `ehos`, so an application refuses it before anything
else. That is FM-17's first direction.

**No role is bound to it.** A binding naming it is refused. What it may do is fixed by its kind,
so no administrator can widen it.

**The person is never the scope's `person`.** A call by the identity has a scope whose
`deployment_identity` is the identity and its person. Its `person` is empty (driver 5).

- **Every check refuses by default.** A check that reads `scope.person`, which is every check
  written before this record, finds no person and refuses. The pipeline is never taken for the
  person, by RFC 8693's `act` or by any other shape.
- **Where it is allowed, one central rule decides.** `Ehos.Authority.allowed?/3` allows a
  deployment identity, as it allows an agent within its owner's holdings, only all of these at once:
  - `ehos.application.deploy`, and `ehos.application.register` (which D-52 asks of a first
    deployment in an environment);
  - at an ephemeral environment of the identity's application, never anywhere else;
  - only while the person it acts for holds that capability there too.
- **Where the person is needed, it is read by name.** `record_version/2`, `deployed_by_id` and an
  ephemeral environment's creator read the person from `deployment_identity`, explicitly, in the
  functions the identity reaches.

### What the credential may do

**Two locks**, each enough to keep the pipeline out of production on its own:

1. the plug admits the credential only on the routes it may use;
2. `Ehos.Authority` refuses it everywhere except an ephemeral environment of its application.

**The plug.** `EhosWeb.Plugs.APIAuth` admits a deployment identity's credential only in a pipeline
of its own in the router, `:deployment_identity_api`, which lists exactly these routes:

- `POST /api/v1/environments`, its extension, and `DELETE /api/v1/environments/:name`
  (D-98, [D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md));
- `POST /api/v1/deployments` and `POST /api/v1/deployments/preview`;
- reading those environments and their deployments, which `ehosctl deploy` follows;
- `GET /api/v1`, which says what this EHOS offers (D-91), so `ehosctl` explains a route it lacks.

It is not added to a pipeline another route shares.

**Everywhere else**, as a workload's credential is today, the plug answers 403 `forbidden` and
writes a refused `api.call` row with the identity and its person, before any context runs. That
covers:

- promotions and their approval;
- secrets;
- role bindings, trusts and people;
- templates and bindings;
- the routes that admit workloads.

At `/oauth`, it is refused at renewal, userinfo, revocation and sign-in.

**On the routes it may use**, the context decides through `Ehos.Authority`. A production
environment, or another application's environment, is refused there as `forbidden`, recorded as
every refused deployment is.

**Checked on each call.** One query loads the identity with its trust, its person and the person's
bindings. The credential is refused as `revoked`, recorded, when:

- its trust is removed;
- the person it acts for is disabled;
- the person's GitHub account is unlinked;
- the person no longer holds `ehos.application.deploy` on the application.

Each takes effect at once, not ten minutes later.

**FM-17's other direction.** A workload's credential
([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md))
is refused on every route of `:deployment_identity_api`, which admits no workload. A deployment
credential is refused on the routes that admit workloads, which admit no deployment identity.

### Who a deployment is attributed to

**The EHOS person linked to the GitHub account that started the run** (`actor_id`).

**What that person is.**

- On `pull_request`, the account whose push or action caused the event: its author on `opened`,
  whoever pushed on `synchronize`, whoever reopened it on `reopened`, whoever labelled it on
  `labeled`.
- On `push`, the account that pushed. For a merge, that is whoever merged.
- On `workflow_dispatch`, whoever dispatched it.
- On a re-run, still the first run's actor. GitHub's token does not name who re-ran it. The record
  keeps `run_attempt`, so a re-run is visible.

**What four eyes then covers.** Four eyes keeps the person the run is attributed to from approving,
as it keeps the person who deploys by hand. It does not prove who wrote the code. Two cases fall
outside it:

- a process owner whose pull request someone else merged, or re-ran;
- a process owner whose pull request someone else reopened.

The review of the code itself is the repository's: GitHub's branch protection, which EHOS cannot
see.

**Step 6's template** deploys a candidate on `pull_request` with `types: [opened, synchronize,
reopened]` only, so its candidate is attributed to the account that opened or pushed to the pull
request, or reopened it.

**How a GitHub account is linked to a person.** By its numeric id, with the login kept for display.
Linking takes two people, and neither the id nor the login is typed:

1. **The person claims it** from one of their own refused exchanges. Their page lists recent
   `actor_unknown` refusals with the GitHub id and login that GitHub signed, and the person picks
   theirs.
2. **A people manager confirms it**, someone holding `ehos.people.manage` who is not that person.
   - Confirming names the exact person and GitHub id it confirms. It is refused if the claim
     changed or was withdrawn meanwhile.
   - It is refused when another person has that account linked. The conflict is shown.
3. **Either may remove it.** Removing it refuses the next call (*Checked on each call*).

Only a confirmed link holds the unique index on the GitHub id, so a claim cannot block a colleague.
A people manager cannot link an account to anyone alone, themselves included. A person cannot claim
an account GitHub did not sign as having started a run. Each step is recorded with both principals.

**When the exchange is refused.**

- An actor not linked is refused as `actor_unknown`.
- An actor whose person is disabled, or does not hold `ehos.application.deploy` on the application,
  is refused as `actor_not_permitted`.
- A bot's run (Dependabot, `github-actions[bot]`) is refused for that reason. Its pull request gets
  no environment, as a fork's does not.

**What the deployment records.**

- A deployment through the identity has `deployed_by_id` = that person, and a new column,
  `deployed_through_id`, = the identity.
- An ephemeral environment it creates is the person's, made through it.
- The audit record names both.

**What needs no change:** `Ehos.Promotions` already compares the approver with `deployed_by_id`.

### What is recorded

**An exchange whose repository is trusted** (from step 3 on) is a row,
`deployment_identity.exchange`, accepted or refused, in the application's scope with the trust as
subject. These are bounded by that repository's own runs and its rate limit. Its details:

- the repository by name and ids;
- `ref`, `ref_protected`, `event_name`, `environment`, `job_workflow_ref`, `sha`, `run_id` and
  `run_attempt`;
- the actor's id and login;
- the person, when linked;
- GitHub's `jti`, and the issued credential's `jti`;
- the reason, when refused:
  - `ambiguous_application`;
  - `ref_not_accepted`, `environment_not_accepted`, `ref_not_protected`, `workflow_not_accepted`;
  - `event_refused`, `replayed`;
  - `actor_unknown`, `actor_not_permitted`;
  - `rate_limited`.

**An exchange refused before its repository is known to be trusted** is counted, not written row by
row. Its reasons are:

- `malformed`, `unknown_key`, `bad_signature`, `wrong_issuer`, `wrong_audience`, `expired`,
  `keys_unavailable`;
- `no_trust`.

Anyone can send these, and any GitHub user can mint a valid token for this installation's public
issuer URL from as many repositories as they make.

- **How they are counted.** Each governance node keeps a count in memory per reason, and once a
  minute inserts one row per reason: `deployment_identity.exchange_refused`, with the count and a
  sample of at most ten `kid`s and repository ids, each cut to 255 characters.
- **Bounded growth.** Rows grow by at most one per node and reason each minute, whatever arrives.
  The count is never updated in place, since D-39's record is append-only.
- **Lost on restart.** A count a node holds when it stops is lost. That is the cost of not writing a
  row for each request anyone sends.
- **The amendment to D-39.** Its "every platform decision is one row" becomes, for these refusals
  alone, one row per minute and reason. They decide nothing about a principal EHOS knows.

**Every claim written is bounded and checked.** A signed claim is still a string an outsider chose:
the ref, the environment, the workflow, the login. Each is cut to 255 characters, and refused as
`malformed` if it holds a character outside what GitHub allows there. HEEx escapes it when shown.

### Consequences

- Good, because nothing secret is stored in the repository, its settings or EHOS. A GitHub token
  copied from a log was already used once. A credential expires in ten minutes, or at once when its
  trust, its person or the person's link goes (driver 1).
- Good, because a pipeline does at most what the person it acts for could do. It does that only in
  ephemeral environments of one application. Two locks hold it there, either enough alone, and no
  administrator can widen it (drivers 2 and 5).
- Good, because a check that does not know the new kind refuses it. Forgetting the identity
  somewhere costs a refusal, never production.
- Good, because four eyes holds through CI with the rule it already has. The candidate's deployer is
  a person, as D-105 assumed (driver 3).
- Good, because a repository is matched by ids, so a name freed and taken again is a stranger.
- Bad, because the job's code can do what the credential can. With `id-token: write`, any step,
  action or dependency in that job can ask GitHub for a fresh token for EHOS's audience and exchange
  it as the person who started the run. A dependency's `mix.exs` evaluated in the job is enough.
  Mitigated:
  - the template gives `id-token: write` to a short deploy job of its own, with pinned actions,
    never to the job that builds and tests;
  - what that code reaches is one application's ephemeral environments, with their templates'
    sandbox secrets.
- Bad, because four eyes covers who caused the run, not who wrote the code: a merge, a re-run or a
  reopen by someone else falls outside it. Mitigated: the template deploys on `opened`,
  `synchronize` and `reopened`, whose actor is usually the author. The code's own review stays with
  the repository's branch protection, and this record says so where the approver reads it.
- Bad, because every developer whose pushes should deploy needs a GitHub account linked, by
  themselves from a refused run and by a people manager. Their first run is refused, by design.
  Mitigated: the refusal is what they claim from, and `ehosctl` gets both halves of the link.
- Bad, because a first deployment in an ephemeral environment needs `ehos.application.register` as
  well (D-52), through the pipeline as by hand. A developer holding only `ehos.application.deploy`
  cannot deploy a candidate to a new environment either way. This record changes nothing there.
  Step 6 must say so, and whether D-52 should treat an ephemeral environment differently is a
  question for its own record.
- Bad, because a private repository with "Send write tokens to workflows from fork pull requests"
  turned on gives a fork's `pull_request` a token, and its claims do not say it is from a fork.
  Mitigated:
  - the actor must still be a linked person who may deploy the application;
  - the credential reaches only that application's ephemeral environments;
  - the console warns on a trust that accepts pull requests.
- Bad, because EHOS now depends on GitHub's keys being reachable to deploy a candidate. Mitigated:
  six hours of the last keys, and production does not depend on it (a promotion is a person's).
- Bad, because a compromised GitHub signing key, or GitHub itself, could deploy candidates as any
  linked developer of a trusted repository. Someone who also blocks EHOS's way to GitHub keeps a key
  GitHub withdrew usable for up to six hours. It still reaches only ephemeral environments, and the
  record of each exchange shows what it did.
- Bad, because refusals that match no trust are counted, not each recorded, and a node's count is
  lost when it stops (the amendment to D-39).
- Neutral: an application's CI on another provider has no identity until a record adds that
  provider. The plan's "Not in this stage" says so.
- Neutral: D-89's "machines still never sign in" holds. `ehosctl` in CI signs nobody in: it
  exchanges the job's token and uses the credential.

### Confirmation

Tests of the exchange, `EhosWeb.Plugs.APIAuth`, `Ehos.Authority`, `Ehos.Deployments`,
`Ehos.Environments`, `Ehos.Promotions` and the trust's context, in the step's pull requests
([#530](https://github.com/EmpoweredHouse/eh-os/issues/530)). They use tokens signed by a test key
served as GitHub's keys.

- [FM-17](../TESTING.md#authority), tagged `evidence: "FM-17"`:
  - the deployment credential is refused by an application's verifier;
  - it is refused on the routes that admit workloads, and at renewal, userinfo and revocation;
  - a workload's credential is refused on each route of `:deployment_identity_api`.
- **Refused, each recorded with its reason:**
  - a token from another repository, or another repository under the same name;
  - a ref the trust does not accept, an environment it does not name, a ref not protected where
    one is required, another workflow than the pinned one;
  - a forged signature, an expired token, a token for another audience;
  - a token exchanged twice, also on two nodes at once;
  - an event off the allow-list, `issue_comment` and `pull_request_target` among them;
  - an exchange without `resource` for a repository two applications trust;
  - an actor not linked, or linked to a person without `ehos.application.deploy`.
- **Linking refused:**
  - a confirmation by the person themselves;
  - a claim of an account no signed refusal names;
  - a confirmation after the claim changed;
  - a second person's link to an account already linked.
- **The credential refused at the plug, with 403 and a row:**
  - promotions and their approval;
  - secrets, role bindings, trusts, templates;
  - every route that admits workloads.
- **The credential refused by `Ehos.Authority`, recorded:** a production environment, and another
  application's environment, on the routes it may use.
- **Fail closed:** a scope with a `deployment_identity` passed to a function that checks only
  `scope.person` is refused, for every capability `Ehos.Authority` knows.
- **The credential refused at once, not after ten minutes:**
  - after its trust is removed;
  - after its person is disabled;
  - after its person's GitHub account is unlinked;
  - after its person loses `ehos.application.deploy`.
- **Accepted:** an exchange creates an ephemeral environment, deploys a candidate there and removes
  it, each recorded with the person and the identity.
- **Four eyes:** the person a candidate deployed through the identity is attributed to is refused as
  `self_approval` when approving its promotion.
- **Keys:** a key GitHub withdraws stops being accepted after the next fetch. Unknown `kid`s
  arriving in a stream fetch at most once a minute, and so does `Cache-Control: max-age=0`.
- **Bounded:** a stream of tokens that match no trust, from many repositories, writes one row a
  minute per reason on each node, and does not slow a trusted repository's exchange.

Stage 8's closing test deploys a pull request's candidate from a GitHub Actions job with no stored
secret, and sees the same credential refused production.

## Pros and cons of the options

### Trust GitHub Actions' OIDC token per application

- Good, because nothing is stored, and the token says which repository, ref and run asked.
- Good, because the trust is one row an administrator can read, and remove.
- Bad, because EHOS verifies another issuer's tokens for the first time, with the code that fetches
  and caches its keys.

### A long-lived token stored in the repository's secrets

- Good, because it works with any CI.
- Bad, because it is a stored bearer secret, against driver 1 and D-33's ten minutes. Anyone who
  can change a workflow can copy it. It would need its own expiry, rotation and revocation. It
  cannot tell `main` from a branch, nor one person's push from another's.

### A GitHub App

- Good, because EHOS could ask GitHub whether a pull request comes from a fork.
- Bad, because every installation registers an App, keeps its private key and calls GitHub's API
  on each deployment, to learn mostly what the OIDC token already says.

### The grant

- **RFC 8693 token exchange at `/oauth/token` (proposed).** The standard for trading one token for
  another, used by Google's security token service. Its parameters say what is exchanged for what,
  and `resource` which application is meant.
- **The JWT bearer grant (RFC 7523 §2.1).** Lost: also standard and a little shorter, but it is a
  client's assertion grant. It would make GitHub's token a client authentication, which it is not.
- **An endpoint of EHOS's own** (`/api/v1/ci/sign-in`, as PyPI's trusted publishing has). Lost: it
  works, but it is one more shape a reader has to learn, beside a token endpoint EHOS already runs.

### Who a deployment is attributed to

- **The GitHub account that started the run, linked to a person (proposed).** Four eyes excludes the
  person the run is attributed to, as by hand. A person who leaves stops deploying. Costs a link per
  developer.
- **The person who set the trust.** Lost: four eyes would then exclude the administrator, who did
  not push. The person who pushed, a process owner included, could approve their own candidate.
- **No person: the identity alone**, four eyes excluding the promotion's requester only. Lost: a
  process owner who pushes could approve their own candidate whenever someone else requests its
  promotion. That is what D-105's four eyes exists to stop.

### How a GitHub account is linked to a person

- **Claimed by the person from a run GitHub signed, confirmed by a people manager who is not them
  (proposed).** Neither can link an account alone, and the pair confirmed is one GitHub signed. No
  integration with GitHub beyond its tokens.
- **Typed by the person, confirmed by a people manager.** Lost: the confirmer would see a login the
  person typed beside an id it may not belong to.
- **A people manager alone.** Lost: a people manager with write access to a trusted repository
  could link their own GitHub account to a developer and deploy as them.
- **The person alone.** Lost: a person could claim someone else's account from a run of theirs
  that the person saw refused.
- **Proved through a sign-in with GitHub.** The strongest proof that the account is the person's.
  Lost for now: every installation would register an OAuth application with GitHub and keep its
  secret, for a link that two people confirming a signed pair already makes hard to forge. A later
  record may add it.

### The principal's kind, and where the person it acts for is kept

- **A kind of its own, one per trust, `sub` the identity, the person in a claim and in a field of
  the scope that no existing check reads (proposed).** Every check written before it refuses it,
  and one rule in `Ehos.Authority` allows it where it may act (driver 5).
- **RFC 8693's `sub` the person and `act` the identity.** Lost: the standard shape, but every
  existing check reads `sub` as the caller and would take the pipeline for the person.
- **The person in the scope's `person`, with the identity beside it.** Lost: every context that was
  not taught the new field would decide as for the person, with all of the person's authority.
- **A workload of the application.** Lost: the runtime and the deployment credential would share a
  principal, against FM-17.
- **An agent of the person** ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
  Lost: an agent holds what its owner holds, production included. Narrowing it would be a second
  rule on agents.

### Who sets a trust

- **`ehos.role_binding.manage` together with `ehos.application.deploy` on the application
  (proposed).** A trust decides which code acts for the people who push, a decision about who acts
  for whom.
- **A capability of its own**, as D-103 made one for secrets. Lost for now: nobody holds one
  without the other today. If someone should, a later record adds it.
- **`ehos.application.deploy` alone.** Lost: any developer could let a repository of their own, its
  workflows and their dependencies, act for every developer of the application who pushes there.

## More information

Decided under [#530](https://github.com/EmpoweredHouse/eh-os/issues/530), Stage 8's step 5. The
questions this record answers, who answered each, and the reviews that changed it are comments
there.

- GitHub's description of the token and its claims:
  <https://docs.github.com/en/actions/reference/security/oidc>.
- RFC 8693, OAuth 2.0 Token Exchange: <https://www.rfc-editor.org/rfc/rfc8693>.
- `ehosctl`'s exchange in CI, and its commands for trusts and GitHub accounts, are ehos-tools'
  issue, with their rows in [docs/ehosctl.md](../ehosctl.md).

Revisit:

- when an application's CI runs on another provider (GitLab, Buildkite), whose tokens the same
  trust could name;
- when a preview for a fork's pull request is wanted, approved by a maintainer;
- when GitHub's token names who re-ran a job, or whether a pull request comes from a fork;
- if linking every developer's GitHub account costs more than it protects.
