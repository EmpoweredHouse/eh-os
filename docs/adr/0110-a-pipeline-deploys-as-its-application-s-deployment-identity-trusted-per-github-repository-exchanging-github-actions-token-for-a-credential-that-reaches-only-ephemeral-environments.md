---
status: proposed
date: 2026-10-16
decision-makers: []
consulted: [D-31, D-33, D-37, D-39, D-47, D-81, D-89, D-98, D-100, D-103, D-105, "#530"]
---

# D-110 · A pipeline deploys as its application's deployment identity, trusted per GitHub repository, exchanging GitHub Actions' token for a credential that reaches only that application's ephemeral environments, on behalf of the person whose GitHub account started the run

## Context and problem statement

Only a person deploys to EHOS today. The template's CI builds the image and pushes it by digest,
and then a person runs `ehosctl deploy` by hand. [D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)
signs a person in from a terminal, says that "machines still never sign in", and leaves pipelines
to "Stage 8's deployment identity". [ARCHITECTURE.md](../ARCHITECTURE.md#25-how-it-is-reached) says
CI "authenticates as its own deployment identity" and that it "has no record". This is that record.

Stage 8 needs it for step 6: a pull request opens an ephemeral environment, a candidate is deployed
there, and the environment is removed when the pull request closes, all from the application's CI
with no secret stored in the repository. Three earlier records constrain what the identity may do:

- [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md):
  an ephemeral environment belongs to one application and is made by whoever holds
  `ehos.application.deploy` on it;
- [D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md):
  the CI identity "will hold `ehos.application.deploy`" and not `ehos.secret.manage`. This record
  keeps the second half. On the first it differs in form: the identity holds no role and deploys
  through a person's `ehos.application.deploy` (see *The deployment identity*);
- [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md):
  production is reached only by promotion, and "when step 5's deployment identity deployed the
  candidate, its record names the person a deployment by it is attributed to, and four eyes
  excludes that person".

[FM-17](../TESTING.md#authority) asks that "a deployment credential used as a runtime credential,
and the reverse" be refused, so an application that is compromised cannot deploy a new version of
itself ([ARCHITECTURE.md](../ARCHITECTURE.md#41-who-can-act)).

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
  on `scope.person`;
- `EhosWeb.Plugs.APIAuth`, which admits a person's credential on every route of `/api/v1`, and a
  workload's only where a pipeline says `workloads: true` (D-81);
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
5. **What the pipeline may do is stated once, where a call enters.** It must not depend on every
   context remembering a new kind of scope.
6. **Standards, and community-proven verification.** A grant an engineer can look up, and tokens
   verified with the JOSE library EHOS already uses ([D-33](0033-credential-format-and-keys.md)).
7. **Every exchange is accounted for**, accepted or refused, with enough to find the run that asked
   ([D-39](0039-audit-record-of-platform-decisions.md), [FM-21](../TESTING.md#authority)). The
   record must not grow without bound from requests anyone can send.

## Considered options

The shape of the decision is how a pipeline proves itself:

1. **Trust GitHub Actions' OIDC token per application**, and exchange it at EHOS's token endpoint
   for a credential of a deployment identity (RFC 8693 token exchange).
2. **A long-lived token** made in the console and stored in the repository's secrets.
3. **A GitHub App** that EHOS registers, which verifies the repository through GitHub's API.

The questions inside option 1 are under "Pros and cons", each with the options weighed:

- the grant;
- who a deployment is attributed to, and how a GitHub account is linked to a person;
- the principal's kind, and how the credential names the person;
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
  the same name is then a different repository. One trust per application and repository, held by a
  unique index;
- **the refs it accepts**, each an exact ref (`refs/heads/main`) or a pattern whose `*` matches one
  path segment (`refs/heads/release/*`, `refs/pull/*/merge`);
- **the GitHub environments it accepts**, by name, possibly none;
- **whether it requires a protected ref** (the token's `ref_protected`);
- **optionally, the workflow** it accepts, by its path in the repository (from `job_workflow_ref`);
- who set it and when, and who removed it and when.

**A token is accepted when** all of these hold:

- its ref matches one of the refs;
- if the trust names environments, its `environment` is one of them;
- if the trust requires a protected ref, `ref_protected` is true;
- if the trust names a workflow, the token's workflow is that one.

A trust with no ref accepts nothing. An environment never widens the refs. A workflow names its
environment itself, and GitHub creates one with no protection rules if it does not exist. EHOS
cannot see those rules, so an environment only narrows a trust. A pinned workflow narrows `push`
and `workflow_dispatch`. It narrows little on `pull_request`, whose workflow file comes from the
pull request's own merge commit.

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
    says so. A token whose `kid` is unknown makes the node fetch again, at most once a minute.
  - **Replacing.** A successful fetch replaces the set, so a key GitHub withdrew stops being
    accepted within the hour.
  - **When GitHub cannot be reached**, the last set is kept for up to six hours. Past that, an
    exchange is refused as `keys_unavailable`.
  - Restarting the governance plane clears the cache.
- **Verified with JOSE**, as EHOS's own credentials are. `joken_jwks`, which would fetch the keys,
  depends on Tesla and hackney, which this repository does not use (`AGENTS.md`). Fetching one
  fixed URL with Req and caching it is a few dozen lines, tested here.
- **Audience**: EHOS's issuer URL (`Credentials.issuer/0`). The workflow asks GitHub for a token for
  that audience. GitHub's default audience, the repository owner's URL, is refused, so a token minted
  for another service is never accepted here.
- **Time**: `exp`, `nbf` and `iat`, with sixty seconds' leeway.
- **Once only**: a token's `jti` is kept in PostgreSQL until sixty seconds past its `exp`. The insert
  is atomic and refuses a `jti` already there, so a second exchange of the same token, on any node,
  is refused as `replayed`. This is how `sign_in_client_assertions` already works. It makes a token
  copied from a log worth nothing once used. It does not stop code running in the job from asking
  GitHub for a fresh one (see *Consequences*).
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
- `client_id=github-actions` and no client authentication. GitHub's token is the proof, as at
  Google's and AWS's federation endpoints. `Ehos.SignIn.Token` changes for this: `none` is accepted
  for the terminal and for this grant, and for nothing else. `github-actions` is a name reserved by
  EHOS, as `ehosctl` is, never a registered client.

The response is `access_token`, `issued_token_type=urn:ietf:params:oauth:token-type:access_token`,
`token_type=Bearer` and `expires_in=600`, with no refresh token. A job that runs longer exchanges a
new token from GitHub. Discovery lists the grant in `grant_types_supported`.

Before issuing, the exchange checks, in order:

1. the token verifies;
2. a trust that is not removed names its repository's ids and accepts it (*A trust*);
3. its event is on the allow-list;
4. the GitHub account that started the run (`actor_id`) is linked to an EHOS person who is not
   disabled (see *Who a deployment is attributed to*);
5. that person holds `ehos.application.deploy` on the trust's application.

Each failure is refused with its own reason. The token endpoint answers `invalid_grant` with no
detail, so a caller learns nothing from a refusal that a reader of the record does not.

**Rate limits.**

- A loose limit for the whole installation is counted before verification. GitHub's hosted runners
  share addresses, so a limit per address would let anyone's jobs use up everyone's.
- A limit per repository id is counted only after the signature verifies, so a forged token naming a
  repository cannot use up that repository's allowance. This is how the endpoint already counts
  per client, after the client's key is proved.

### The deployment identity

A principal of a fourth kind, **`deployment_identity`**: one per trust, made with it, its id shared
with the trust's row ([D-37](0037-principals-share-one-key.md)).

- **Its credential** is D-33's for the audience `ehos`: ten minutes, `sub` the identity's id, `cap`
  empty, `client_id` `github-actions`. It also carries **`ehos_on_behalf_of`**, the id of the
  person it acts for.
  - **Why not RFC 8693's own shape** (`sub` the person, `act.sub` the identity). Every check in EHOS
    reads `sub` as the caller. A check that never learned about `act` would then take the pipeline
    for the person, with all of the person's authority, production included. With `sub` the
    identity, such a check finds no person and refuses (driver 5).
  - **Recorded at issuance.** The person is in the exchange's audit row too, keyed by the
    credential's `jti`.
- **No application accepts it.** Its audience is `ehos`, so an application refuses it before
  anything else. That is FM-17's first direction.
- **No role is bound to it.** A binding naming it is refused. What it may do is fixed by its kind,
  so no administrator can widen it.

### What the credential may do

**At the plug, by an allow-list** (driver 5). `EhosWeb.Plugs.APIAuth` admits a deployment
identity's credential only where its pipeline says `deployment_identities: true`, as it admits a
workload's only where it says `workloads: true` (D-81). Those routes are:

- `POST /api/v1/environments` for an ephemeral environment of the identity's application, its
  extension, and `DELETE /api/v1/environments/:name` for such an environment
  (D-98, [D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md));
- `POST /api/v1/deployments` and `POST /api/v1/deployments/preview` to such an environment;
- reading those environments and their deployments, which `ehosctl deploy` follows.

Every other route of `/api/v1` answers 401, before any context runs. That covers:

- production and every other application;
- promotions and their approval, and secrets;
- role bindings, trusts and people;
- the routes that admit workloads.

At `/oauth`, it is refused at renewal, userinfo, revocation and sign-in.

**Checked on each call.** The plug loads the identity and refuses the credential as `revoked`
when:

- its trust is removed;
- the person it acts for is disabled;
- the person no longer holds `ehos.application.deploy` on the application.

Removing a trust or disabling a person then takes effect at once, not ten minutes later.

**The scope.** `Ehos.Accounts.Scope` gains `deployment_identity`, beside `person`, which is the
person it acts for. A context then decides as for that person: the person must hold what the action
needs. On the routes above it also refuses an environment that is not an ephemeral one of the
identity's application. So the plug's list and the contexts' checks are two locks, and either one
alone keeps the pipeline out of production.

**FM-17's other direction.** A workload's credential
([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md))
is refused on every route the identity uses, since those routes do not admit workloads. A deployment
credential is refused on the routes that admit workloads, since those do not admit deployment
identities.

### Who a deployment is attributed to

**The EHOS person linked to the GitHub account that started the run** (`actor_id`).

**What that person is.**

- On `pull_request`, the account whose push or action caused the event, usually the pull request's
  author.
- On `push`, the account that pushed. For a merge, that is whoever merged.
- On `workflow_dispatch`, whoever dispatched it.
- On a re-run, still the first run's actor. GitHub's token does not name who re-ran it. The record
  keeps `run_attempt`, so a re-run is visible.

**What four eyes then covers.** It excludes that person from approving, as it excludes the person
who deploys by hand. It does not prove who wrote the code. A process owner whose pull request
someone else merges is not excluded from approving a candidate built from that merge. The review of
the code itself is the repository's: GitHub's branch protection, which EHOS cannot see. EHOS's four
eyes keeps the person who put a version on trial from also approving it.

Step 6's template deploys a candidate on `pull_request` only, so its candidate is attributed to the
account that pushed to the pull request.

**How a GitHub account is linked to a person.** By a numeric id, with the login kept for display.

- The person enters their GitHub account on their own page, and someone holding
  `ehos.people.manage` confirms it. Either may remove it.
- Until both have acted, there is no link. Neither a people manager nor the person can link an
  account alone. A people manager cannot attach their own GitHub account to a developer to deploy as
  them, and a person cannot claim someone else's.
- An account is linked to at most one person, held by a unique index.
- Each step is recorded with both principals.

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

**What needs no change.**

- `Ehos.Promotions` already compares the approver with `deployed_by_id`.
- `Applications.record_version/2`, and `Ehos.Deployments`' own decision, get a scope with a person,
  as they do today.

### What is recorded

**An exchange that matched a trust** is a row, `deployment_identity.exchange`, accepted or refused,
in the application's scope with the trust as subject. Its details:

- the repository by name and ids;
- `ref`, `ref_protected`, `event_name`, `environment`, `job_workflow_ref`, `sha`, `run_id` and
  `run_attempt`;
- the actor's id and login;
- the person, when linked;
- GitHub's `jti`, and the issued credential's `jti`;
- the reason, when refused: `event_refused`, `replayed`, `actor_unknown` or `actor_not_permitted`.

**An exchange that matched no trust** is refused before a trust is known, as `malformed`,
`unknown_key`, `bad_signature`, `wrong_issuer`, `wrong_audience`, `expired`, `keys_unavailable`,
`no_trust` or `ref_not_accepted`.

- **Counted, not written per request.** Anyone can send one, and any GitHub user can mint a valid
  token for this installation's public issuer URL. So these are counted, and written as one row a
  minute per reason and repository id (or `unverified`), with the count.
- **Unsigned claims are not written.** A token that does not verify is recorded with its reason and
  its `kid` alone.

**Every claim written is bounded and checked.** A signed claim is still a string an outsider chose:
the ref, the environment, the workflow, the login. Each is cut to 255 characters, and refused as
`malformed` if it holds a character outside what GitHub allows there. HEEx escapes it when shown.

### Consequences

- Good, because nothing secret is stored in the repository, its settings or EHOS. A GitHub token
  copied from a log was already used once. A credential expires in ten minutes, or as soon as its
  trust is removed or its person disabled (driver 1).
- Good, because a pipeline does at most what the person it acts for could do. It does that only in
  ephemeral environments of one application. No administrator can widen it, and two locks hold it
  there (drivers 2 and 5).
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
- Bad, because four eyes covers who triggered the run, not who wrote the code. Mitigated: the
  template deploys on `pull_request`, whose actor is usually the author. The code's own review stays
  with the repository's branch protection, and this record says so where the approver reads it.
- Bad, because every developer whose pushes should deploy needs a GitHub account linked, by
  themselves and a people manager, and a run by someone unlinked is refused. Mitigated: the refusal
  is recorded with the GitHub login, and `ehosctl` gets both halves of the link.
- Bad, because a re-run is attributed to the first run's actor, whoever clicked it. Mitigated:
  `run_attempt` is recorded, and the first actor must still be linked and permitted.
- Bad, because a private repository with "Send write tokens to workflows from fork pull requests"
  turned on gives a fork's `pull_request` a token, and its claims do not say it is from a fork.
  Mitigated:
  - the actor must still be a linked person who may deploy the application;
  - the credential reaches only that application's ephemeral environments;
  - the console warns on a trust that accepts pull requests.
- Bad, because EHOS now depends on GitHub's keys being reachable to deploy a candidate. Mitigated:
  six hours of the last keys, and production does not depend on it (a promotion is a person's).
- Bad, because a compromised GitHub signing key, or GitHub itself, could deploy candidates as any
  linked developer of a trusted repository. It still reaches only ephemeral environments, and the
  record of each exchange shows what it did.
- Neutral: an application's CI on another provider has no identity until a record adds that
  provider. The plan's "Not in this stage" says so.
- Neutral: D-89's "machines still never sign in" holds. `ehosctl` in CI signs nobody in: it
  exchanges the job's token and uses the credential.

### Confirmation

Tests of the exchange, `EhosWeb.Plugs.APIAuth`, `Ehos.Deployments`, `Ehos.Environments`,
`Ehos.Promotions` and the trust's context, in the step's pull requests
([#530](https://github.com/EmpoweredHouse/eh-os/issues/530)). They use tokens signed by a test key
served as GitHub's keys.

- [FM-17](../TESTING.md#authority), tagged `evidence: "FM-17"`:
  - the deployment credential is refused by an application's verifier;
  - it is refused on the routes that admit workloads, and at renewal, userinfo and revocation;
  - a workload's credential is refused on each route the identity uses.
- **Refused, each recorded with its reason:**
  - a token from another repository, or another repository under the same name;
  - a ref the trust does not accept, an environment it does not name, a ref not protected where
    one is required;
  - a forged signature, an expired token, a token for another audience, a token exchanged twice
    (also on two nodes at once);
  - an event off the allow-list, `issue_comment` and `pull_request_target` among them;
  - an actor not linked, or linked to a person without `ehos.application.deploy`;
  - a GitHub account linked by a people manager alone, or by the person alone.
- **The credential refused, each with 401 at the plug:**
  - a production environment, another application's environment;
  - a promotion's request and its approval;
  - secrets, role bindings, trusts.
- **The credential refused at once, not after ten minutes:**
  - after its trust is removed;
  - after its person is disabled;
  - after its person loses `ehos.application.deploy`.
- **Accepted:** an exchange creates an ephemeral environment, deploys a candidate there and removes
  it, each recorded with the person and the identity.
- **Four eyes:** the person a candidate deployed through the identity is attributed to is refused as
  `self_approval` when approving its promotion.
- **Keys:** a key GitHub withdraws stops being accepted after the next fetch; unknown `kid`s
  arriving in a stream fetch at most once a minute.
- **Bounded record:** a stream of refusals that match no trust writes one row a minute per reason
  and repository, with its count.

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
  another, used by Google's security token service. Its parameters say what is exchanged for what.
- **The JWT bearer grant (RFC 7523 §2.1).** Lost: also standard and a little shorter, but it is a
  client's assertion grant. It would make GitHub's token a client authentication, which it is not.
- **An endpoint of EHOS's own** (`/api/v1/ci/sign-in`, as PyPI's trusted publishing has). Lost: it
  works, but it is one more shape a reader has to learn, beside a token endpoint EHOS already runs.

### Who a deployment is attributed to

- **The GitHub account that started the run, linked to a person (proposed).** Four eyes excludes the
  person whose push or action put the candidate on trial, as by hand. A person who leaves stops
  deploying. Costs a link per developer.
- **The person who set the trust.** Lost: four eyes would then exclude the administrator, who did
  not push. The person who pushed, a process owner included, could approve their own candidate.
- **No person: the identity alone**, four eyes excluding the promotion's requester only. Lost: a
  process owner who pushes could approve their own candidate whenever someone else requests its
  promotion. That is what D-105's four eyes exists to stop.

### How a GitHub account is linked to a person

- **The person enters it and a people manager confirms it (proposed).** Neither can link an account
  alone, so neither can deploy as someone else. No integration with GitHub beyond its tokens.
- **A people manager alone.** Lost: a people manager with write access to a trusted repository
  could link their own GitHub account to a developer and deploy as them.
- **The person alone.** Lost: a person could claim someone else's GitHub account first, and have
  that person's pushes attributed to the claimant.
- **Proved through a sign-in with GitHub.** The strongest proof that the account is the person's.
  Lost for now: every installation would register an OAuth application with GitHub and keep its
  secret, for a link that two people confirming already makes hard to forge. A later record may add
  it.

### The principal's kind, and how the credential names the person

- **A kind of its own, one per trust, `sub` the identity and the person in a claim of EHOS's own
  (proposed).** Nobody can bind it a role. A check that knows nothing of it refuses it.
- **RFC 8693's `sub` the person and `act` the identity.** Lost: the standard shape, but every
  existing check would take the pipeline for the person.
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
questions this record answers, who answered each, and the review that changed it are comments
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
