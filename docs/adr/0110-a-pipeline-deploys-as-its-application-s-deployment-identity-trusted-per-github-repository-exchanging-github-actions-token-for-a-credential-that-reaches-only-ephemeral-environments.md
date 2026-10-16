---
status: proposed
date: 2026-10-16
decision-makers: []
consulted: [D-24, D-31, D-33, D-39, D-81, D-89, D-98, D-100, D-103, D-105, "#530"]
---

# D-110 · A pipeline deploys as its application's deployment identity, trusted per GitHub repository, exchanging GitHub Actions' token for a credential that reaches only that application's ephemeral environments, on behalf of the person who pushed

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
  the CI identity does not hold `ehos.secret.manage`;
- [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md):
  production is reached only by promotion, and "when step 5's deployment identity deployed the
  candidate, its record names the person a deployment by it is attributed to, and four eyes
  excludes that person".

[FM-17](../TESTING.md#authority) asks that "a deployment credential used as a runtime credential,
and the reverse" be refused, so an application that is compromised cannot deploy a new version of
itself ([ARCHITECTURE.md](../ARCHITECTURE.md#41-who-can-act)).

GitHub Actions gives a job that asks for it (`permissions: id-token: write`) an OpenID Connect token
signed by `https://token.actions.githubusercontent.com`. The token names the repository and its
owner by name and by immutable id, the ref, the event, the workflow, the run and the GitHub account
that started it, with an audience the job chooses. A workflow run by a pull request from a fork gets
no such token, unless a private repository's administrator turns on "Send write tokens to workflows
from fork pull requests". On 14 October 2026 the user decided that a pull request from a fork gets
no environment.

What EHOS has today:

- its token endpoint, `/oauth/token` (`Ehos.SignIn.Token`), with `authorization_code`,
  `refresh_token` and `client_credentials`, built on Attesto 2.1.0, which offers no token-exchange
  grant on the server's side;
- principals of three kinds, `person`, `agent` and `workload` (`Ehos.Accounts.Principal`), and a
  scope with a `person`, a `workload` or neither (`Ehos.Accounts.Scope`);
- `deployments.deployed_by_id` and `promotions.requested_by_id`, which reference `principals`,
  not `people`;
- `Ehos.Deployments.deploy/5`, which reaches `Applications.record_version/2`, which needs
  `scope.person`;
- `Ehos.Promotions`, whose four eyes compares the approver with the candidate's `deployed_by_id` and
  the promotion's `requested_by_id`.

## Decision drivers

1. **No stored secret.** Nothing in the repository, the runner or EHOS outlives one job. A secret
   that lives in a repository's settings can be copied by anyone who can change a workflow.
2. **No more reach than a developer.** A pipeline does what the person whose change it builds could
   do in ephemeral environments of that one application, and never more. It never reaches
   production, a promotion, an approval or a secret's value.
3. **Four eyes holds through CI.** The person whose change a candidate is cannot approve its
   promotion, whether they deployed it by hand or through a pipeline (D-105).
4. **Deployment and runtime credentials stay apart** (FM-17), in both directions.
5. **Standards, and community-proven verification.** A grant an engineer can look up, and tokens
   verified with the JOSE library EHOS already uses ([D-33](0033-credential-format-and-keys.md)).
6. **Every exchange is recorded**, accepted or refused, with enough to find the run that asked
   ([D-39](0039-audit-record-of-platform-decisions.md), [FM-21](../TESTING.md#authority)).

## Considered options

The shape of the decision is how a pipeline proves itself:

1. **Trust GitHub Actions' OIDC token per application**, and exchange it at EHOS's token endpoint
   for a credential of a deployment identity (RFC 8693 token exchange).
2. **A long-lived token** made in the console and stored in the repository's secrets.
3. **A GitHub App** that EHOS registers, which verifies the repository through GitHub's API.

The questions inside option 1, each with the options weighed, are under "Pros and cons": the grant,
who a deployment is attributed to, the principal's kind, and who sets a trust.

## Decision outcome

Chosen option: **1, trust GitHub Actions' OIDC token per application**. It needs nothing stored
anywhere (driver 1), and it is how PyPI's and npm's trusted publishing and the clouds' workload
identity federation let GitHub Actions in.

### A trust

A **trust** says that GitHub Actions in one repository may deploy one application. It holds:

- the application;
- the repository, by its immutable `repository_owner_id` and `repository_id`, with its
  `owner/name` kept for display. A repository renamed, transferred, or deleted and made again under
  the same name is then a different repository;
- **the refs it accepts**, each an exact ref (`refs/heads/main`) or a pattern whose `*` matches one
  path segment (`refs/heads/release/*`, `refs/pull/*/merge`);
- **the GitHub environments it accepts**, by name, with GitHub's own protection rules for them;
- who set it, and when.

A token is accepted when its ref matches one of the refs, or its `environment` is one of the
environments. A trust with neither accepts nothing. An application may have several trusts, a
monorepo's or a second repository's.

**Who sets it.** Someone holding `ehos.role_binding.manage` on the application, who also holds
`ehos.application.deploy` there, since a trust hands on what that capability allows. That is
[D-31](0031-roles-and-the-union-credential.md)'s escalation rule, applied to a machine. In practice
this is the application's administrator. A developer who holds only `ehos.application.deploy`
cannot trust their own fork. The console's application page, `/api/v1` and `ehosctl` set, list
and remove trusts. Each change is recorded as `deployment_identity.trust` or
`deployment_identity.untrust`. Removing a trust refuses the next exchange. A credential already
issued lives out its ten minutes ([D-33](0033-credential-format-and-keys.md)'s bound).

### Verifying GitHub's token

- **Issuer** `https://token.actions.githubusercontent.com`, exactly. GitHub Enterprise Server,
  whose issuer differs, waits until an installation needs it.
- **Keys** from `https://token.actions.githubusercontent.com/.well-known/jwks`. The URL is fixed in
  EHOS and not discovered, so a changed discovery document cannot point elsewhere. The keys are
  fetched with Req and cached by the governance plane. An unknown `kid` refetches them, at most
  once a minute. Cached keys are used for up to a day while GitHub cannot be reached. Past that,
  an exchange is refused as `keys_unavailable`.
- **Verified with JOSE**, as EHOS's own credentials are. Only `RS256` is accepted, the algorithm
  GitHub signs with. `joken_jwks`, which would fetch the keys, depends on Tesla and hackney, which
  this repository does not use (`AGENTS.md`). Fetching one fixed URL with Req and caching it is a
  few dozen lines, tested here.
- **Audience**: EHOS's issuer URL (`Credentials.issuer/0`). The workflow asks GitHub for a token
  for that audience. GitHub's default audience, the repository owner's URL, is refused, so a token
  minted for another service is never accepted here.
- **Time**: `exp`, `nbf` and `iat`, with sixty seconds' leeway.
- **Once only**: a token's `jti` is kept until its `exp`, and a second exchange of it is refused as
  `replayed`. A token copied from a job's log is then worth nothing once the job has used it.
- **Events refused whatever the trust says**: `pull_request_target` and `workflow_run`. Both run
  with the base repository's token, and a fork's pull request can start either. GitHub gives a
  fork's `pull_request` no token.

### The exchange

**RFC 8693 token exchange at `/oauth/token`:**

- `grant_type=urn:ietf:params:oauth:grant-type:token-exchange`;
- `subject_token`, GitHub's token, and
  `subject_token_type=urn:ietf:params:oauth:token-type:id_token`;
- `audience=ehos`, the only audience it issues for;
- no client authentication: GitHub's token is the proof, as at Google's and AWS's federation
  endpoints.

The response is `access_token`, `issued_token_type=urn:ietf:params:oauth:token-type:access_token`,
`token_type=Bearer` and `expires_in=600`, with no refresh token. A job that runs longer exchanges a
new token from GitHub. Discovery lists the grant in `grant_types_supported`. The exchange is rate
limited per repository id and per address, as the token endpoint is.

Before issuing, the exchange checks, in order:

1. the token verifies;
2. a trust names its repository's ids, and accepts its ref or environment;
3. its event is not one of those refused;
4. the GitHub account that started the run (`actor_id`) is linked to an EHOS person who is not
   disabled (see *Who a deployment is attributed to*);
5. that person holds `ehos.application.deploy` on the trust's application.

Each failure is refused with its own reason, and recorded. The token endpoint answers
`invalid_grant` with no detail, so a caller learns nothing from a refusal that a reader of the
record does not.

### The deployment identity

A principal of a fourth kind, **`deployment_identity`**: one per trust, made with it, its id shared
with the trust's row ([D-37](0037-principals-share-one-key.md)).

- **Its credential** is D-33's for the audience `ehos`: ten minutes, `sub` the identity's id, `cap`
  empty, and `client_id` `github-actions`. No application accepts the audience `ehos`, so an
  application refuses it before anything else. That is FM-17's first direction.
- **No role is bound to it.** A binding naming it is refused. What it may do is fixed by its kind,
  so no administrator can widen it.
- **Its scope** carries the identity and the person it acts for (`Ehos.Accounts.Scope` gains a
  `deployment_identity` field beside `person`). A check it passes needs both:
  - **the kind allows the action**: on its own application only, it may create, extend and remove
    an ephemeral environment (D-98, [D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)),
    preview and deploy a candidate there, and read those environments and deployments;
  - **the person holds the capability** the action needs, as if they asked themselves.

  Everything else is refused as `forbidden`, recorded with the identity: a production environment,
  another application, a promotion and its approval, secrets, role bindings, trusts, and a
  credential for an application.
- **FM-17's other direction.** A workload's credential ([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md))
  is refused at every route the identity uses, as it is today, since its scope holds no capability.
  A deployment credential is refused at the routes that take a person's or a workload's credential
  for something else: renewal, userinfo, revocation and sign-in.

### Who a deployment is attributed to

**The person whose GitHub account started the run.**

- **A person's GitHub account** is a numeric id, with the login kept for display. It is linked to
  at most one person, and set on the person's page by someone holding `ehos.people.manage`, not by
  the person. Each change is recorded. A person cannot then attach their own pushes to someone else.
- **An exchange whose actor is not linked**, or whose person is disabled or does not hold
  `ehos.application.deploy` on the application, is refused, as `actor_unknown` or
  `actor_not_permitted`. A bot's run (Dependabot, `github-actions[bot]`) is then refused. Its pull
  request gets no environment, as a fork's does not.
- **A deployment by the identity** has `deployed_by_id` = that person, and a new column,
  `deployed_through_id`, = the identity. An ephemeral environment it creates is the person's, made
  through it. The audit record names both.
- **Four eyes needs no change.** `Ehos.Promotions` already compares the approver with
  `deployed_by_id`, which is now the person who pushed. `Applications.record_version/2` and
  `decided/5` get a scope with a person, as they do today.
- **Leaving the team ends it.** A person disabled, or whose role is removed, stops their pushes from
  deploying at the next exchange.

### What is recorded

Every exchange is a row, `deployment_identity.exchange`, accepted or refused.

- **Its details:**
  - the repository by name and ids;
  - `ref`, `event_name`, `environment`, `job_workflow_ref`, `sha`, `run_id` and `run_attempt`;
  - the actor's id and login;
  - GitHub's `jti`, and the issued credential's `jti`.
- **Its scope:** the application and the trust when one matched; the installation when none did.
- **Its reason, when refused:** `malformed`, `unknown_key`, `bad_signature`, `wrong_issuer`,
  `wrong_audience`, `expired`, `replayed`, `keys_unavailable`, `no_trust`, `ref_not_accepted`,
  `event_refused`, `actor_unknown` or `actor_not_permitted`.
- **A token that does not verify** is recorded with its reason and its `kid` alone. Claims nobody
  signed are not written into the record.

### Consequences

- Good, because nothing secret is stored in the repository, its settings or EHOS. What leaks from a
  job is a GitHub token that one exchange already used, and a credential that expires in ten
  minutes (driver 1).
- Good, because a pipeline does at most what the person who pushed could do. It does that only in
  ephemeral environments of one application, and no administrator can widen it (driver 2).
- Good, because four eyes holds through CI without a second rule. The candidate's deployer is a
  person, as D-105 assumed (driver 3).
- Good, because a repository is matched by ids, so a name freed and taken again is a stranger.
- Bad, because every developer whose pushes should deploy needs their GitHub account linked by a
  people manager first, and a run by someone unlinked is refused. Mitigated: the refusal is recorded
  with the GitHub login, and the console's person page sets it in one field. `ehosctl` gets the same
  action.
- Bad, because a private repository whose administrator turns on "Send write tokens to workflows
  from fork pull requests" gives a fork's `pull_request` a token, and its claims do not say it is
  from a fork. Mitigated:
  - the actor must still be a linked person who may deploy the application;
  - the credential reaches only that application's ephemeral environments, with their templates'
  sandbox secrets.

  The console warns, on a trust that accepts `refs/pull/*/merge`, that this setting must stay off.
- Bad, because EHOS now depends on GitHub's keys being reachable to deploy a candidate. Mitigated:
  a day's cache, and production does not depend on it (promotion is a person's).
- Bad, because a compromised GitHub signing key, or GitHub itself, could deploy candidates as any
  linked developer of a trusted repository. It still reaches only ephemeral environments. The record
  of each exchange shows what it did.
- Neutral: an application's CI on another provider has no identity until a record adds that
  provider. The plan's "Not in this stage" says so.

### Confirmation

Tests of the exchange, `Ehos.Deployments`, `Ehos.Environments`, `Ehos.Promotions` and the trust's
context, in the step's pull requests (#530), with tokens signed by a test key served as GitHub's
keys:

- [FM-17](../TESTING.md#authority), tagged `evidence: "FM-17"`:
  - the deployment credential refused by an application's verifier;
  - refused at renewal, userinfo and revocation;
  - a workload's credential refused at each route the identity uses;
- refused, each recorded with its reason:
  - a token from another repository, or another repository under the same name;
  - another ref, not in the trust;
  - a forged signature, an expired token, a token for another audience, a token exchanged twice;
  - a `pull_request_target` or `workflow_run` token;
  - an actor not linked, or linked to a person without `ehos.application.deploy`;
- the credential refused, each recorded:
  - a production environment, another application's environment;
  - a promotion's request and its approval;
  - `ehos.secret.manage`, a role binding, a trust;
- an accepted exchange creates an ephemeral environment, deploys a candidate there and removes it,
  each recorded with the person and the identity;
- the person a candidate deployed through the identity is attributed to is refused as
  `self_approval` when approving its promotion;
- a trust removed refuses the next exchange; a person disabled refuses theirs.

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
  can change a workflow can copy it. It would need its own expiry, rotation and revocation, and it
  cannot tell `main` from a branch.

### A GitHub App

- Good, because EHOS could ask GitHub whether a pull request comes from a fork.
- Bad, because every installation registers an App, keeps its private key and calls GitHub's API
  on each deployment, to learn what the OIDC token already says.

### The grant

- **RFC 8693 token exchange at `/oauth/token` (proposed).** The standard for trading one token for
  another, used by Google's security token service. Its parameters say what is exchanged for what.
- **The JWT bearer grant (RFC 7523 §2.1).** Lost: also standard and a little shorter, but it is a
  client's assertion grant. It would make GitHub's token a client authentication, which it is not.
- **An endpoint of EHOS's own** (`/api/v1/ci/sign-in`, as PyPI's trusted publishing has). Lost: it
  works, but it is one more shape a reader has to learn, beside a token endpoint EHOS already runs.

### Who a deployment is attributed to

- **The GitHub account that started the run, linked to a person by a people manager (proposed).**
  Four eyes excludes the person whose change it is. A person who leaves stops deploying. Costs a
  link per developer.
- **The same, linked by the person themselves.** Lost: no administrator needed, but a person could
  claim another's GitHub account first, and so have that person's pushes attributed to the claimant.
- **The person who set the trust.** Lost: four eyes would then exclude the administrator, who did
  not write the change. The person who pushed, a process owner included, could approve their own
  candidate.
- **No person: the identity alone**, four eyes excluding the promotion's requester only. Lost: a
  process owner who pushes could approve their own change whenever someone else requests its
  promotion. That is what D-105's four eyes exists to stop.

### The principal's kind

- **A kind of its own, one per trust, with a fixed set of actions (proposed).** Nobody can bind it
  a role, and the audit record says "through this trust" without reading the token.
- **A workload of the application.** Lost: the runtime and the deployment credential would share a
  principal, against FM-17.
- **An agent of the person** ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
  Lost: an agent holds what its owner holds, production included. Narrowing it would be a second
  rule on agents.

### Who sets a trust

- **`ehos.role_binding.manage` together with `ehos.application.deploy` on the application
  (proposed).** A trust hands on deploying, as a binding does, under D-31's escalation rule. No new
  capability.
- **A capability of its own**, as D-103 made one for secrets. Lost for now: nobody holds one
  without the other today. If someone should, a later record adds it.
- **`ehos.application.deploy` alone.** Lost: a developer could trust a repository of their own, and
  deploy from it.

## More information

Decided under [#530](https://github.com/EmpoweredHouse/eh-os/issues/530), Stage 8's step 5. The
user's decisions on it are recorded there.

- GitHub's description of the token and its claims:
  <https://docs.github.com/en/actions/reference/security/oidc>.
- RFC 8693, OAuth 2.0 Token Exchange: <https://www.rfc-editor.org/rfc/rfc8693>.
- `ehosctl`'s non-interactive sign-in in CI, and its commands for trusts and GitHub accounts, are
  ehos-tools' issue, with their rows in [docs/ehosctl.md](../ehosctl.md).

Revisit:

- when an application's CI runs on another provider (GitLab, Buildkite), whose tokens the same
  trust could name;
- when a preview for a fork's pull request is wanted, approved by a maintainer;
- if linking every developer's GitHub account costs more than it protects. Revisit with the
  record of who approved without one.
