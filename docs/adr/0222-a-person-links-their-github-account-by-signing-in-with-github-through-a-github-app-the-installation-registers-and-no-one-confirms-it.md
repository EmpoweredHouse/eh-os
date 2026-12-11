---
status: accepted
date: 2026-12-11
decision-makers: [Emil]
consulted: [D-39, D-47, D-89, D-99, D-104, D-109, D-110, D-114, D-125, D-152]
---

# D-222 · A person links their GitHub account by signing in with GitHub, through a GitHub App the installation registers from a manifest, and no one confirms it

Amends [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
which is accepted and is not rewritten: its section *How a GitHub account is linked to a person*,
and its option *Proved through a sign-in with GitHub*, which it left to a later record. Who a
deployment is attributed to, the exchange and its refusals stand.

Amends [D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md):
the proxy admits `github.com` and `api.github.com` as well, in an installation that has a GitHub
App.

Supersedes
[D-152](0152-a-people-manager-confirms-their-own-github-account-only-when-nobody-else-may-and-it-is-recorded-as-a-self-confirmation.md),
whose question, who confirms a claim when only its own person could, no longer arises.

Accepted by the user on 11 December 2026; not built yet.

## Context and problem statement

A pipeline deploys on behalf of the EHOS person linked to the GitHub account that started its run
(D-110). Linking takes two people today. The person claims the account from one of their own
refused runs, which their page lists. A people manager, someone holding `ehos.people.manage` who is
not that person, confirms the claim. A people manager who is the only one confirms their own
(D-152).

The console's review of November and December 2026 found that nobody understood the page. A
developer does not know why they must first let a run fail, and a people manager does not know
what they are confirming or how they would check it. The refusals around it send people the wrong
way: [#1144](https://github.com/EmpoweredHouse/eh-os/issues/1144), point 1, is a user who could not
find who must confirm their claim. The rule also needs its own exceptions: D-152 for a people
manager who is the only one, and a claim on [#638](https://github.com/EmpoweredHouse/eh-os/issues/638)'s list of decisions
that do not yet wait for a role binding being removed.

D-110 weighed a sign-in with GitHub and called it "the strongest proof that the account is the
person's". It left it for later because every installation would register an application with
GitHub and keep its secret. This record takes that cost, and makes it as small as GitHub allows.

## Decision drivers

1. **The proof is the account's owner, not a colleague's judgement.** A link is made only by
   someone who holds the GitHub account at that moment.
2. **One person can do it alone**, in an installation of one or of many, with nothing to wait for
   and no exception for a people manager who is the only one.
3. **No GitHub credential is kept.** EHOS keeps nothing that acts on a person's GitHub account.
4. **Little for the installation administrator to do, and nothing they must do at once.** An
   installation without CI does not need it; one that adds CI later can turn it on then.
5. **No reach beyond what is proved.** The registration asks GitHub for no permission over any
   repository, organization or user data.
6. **Every step is accounted for** in the audit record ([D-39](0039-audit-record-of-platform-decisions.md)),
   and a link a person did not make is never made in their name.

## Considered options

The shape of the decision is how an installation proves a person holds a GitHub account:

1. **A sign-in with GitHub through a GitHub App** that the installation registers from a manifest.
2. **A sign-in with GitHub through an OAuth App** that the installation administrator registers by
   hand.
3. **GitHub's device flow through one OAuth App** that EmpoweredHouse registers and every
   installation shares.
4. **No application**: a workflow the person runs proves the actor with GitHub Actions' token, and
   a one-time code from EHOS proves the person.
5. **D-110 as it is**: a claim from a refused run, confirmed by a people manager.

The questions inside option 1 are under "Pros and cons", each with the options weighed:

- what is kept, and what is done with GitHub's token;
- who registers the GitHub App, and where its secret is kept;
- what an installation without a GitHub App does;
- what becomes of the links and claims made under D-110;
- what `ehosctl` gets.

## Decision outcome

Chosen option: **1, a sign-in with GitHub through a GitHub App registered from a manifest**. The
user chose it on 11 December 2026. It is the strongest proof of the five. The manifest turns
registering into one confirmation on GitHub's own page, and returns the client id and secret to
`ehosctl` without anyone copying them.

### The GitHub App

- **Registered from a manifest by `ehosctl`.** `ehosctl install --github-app`, or `ehosctl upgrade
  --github-app` on an installation made without it, opens the browser at GitHub's page that
  registers an app from a manifest: under the installation administrator's own account, or under an
  organization with `--github-app-owner <organization>`. The administrator confirms it there.
  GitHub returns a code to `ehosctl` on a loopback address, as D-89's sign-in does, and `ehosctl`
  exchanges it within the hour GitHub allows (`POST /app-manifests/{code}/conversions`). `ehosctl`
  sends a random `state` with the manifest and refuses a code whose `state` is not the one it sent, so a page
  that finds the loopback port cannot hand it a code for an app someone else owns.
- **What the manifest says.**
  - Its name is `EHOS <installation>`, which `ehosctl` makes unique if GitHub refuses it, since the
    names of GitHub Apps are unique across GitHub.
  - Its URL is the console's, and its one callback URL is the console's
    `/github-accounts/callback`.
  - It asks for no permission and subscribes to no event. Its webhook is inactive.
  - It is **public**. GitHub lets only the owning account, or members of the owning organization,
    authorize a private app, and a developer from outside it would be refused. Anyone may install a public app with no
    permissions on their own account; it gives EHOS nothing, and EHOS ignores installations.
- **What is kept, and where.** The client id is the chart's `governance.github.app.clientId`. The
  client secret is kept in the Secret `ehos-github-app` in `ehos-system`, as the SMTP password is
  kept in `ehos-smtp`. It is given as `GITHUB_APP_CLIENT_SECRET` when set by hand, never as an
  option.
- **What is thrown away.** The manifest's conversion also returns the app's private key and a
  webhook secret. `ehosctl` keeps neither: EHOS never acts as the app, and the app sends no
  webhooks.
- **Kept across upgrades.** `upgrade` keeps the app it finds, as it keeps the SMTP settings.
  `--github-app` on an installation that has one asks before it registers another. A rotated client
  secret is given to `upgrade` through `GITHUB_APP_CLIENT_SECRET`.
- **The proxy.** With a GitHub App, D-125's proxy also admits `github.com` (the token endpoint) and
  `api.github.com` (the user, and revoking the authorization). Without one it admits neither, as
  before. This reopens, in an installation with a GitHub App, the way out that D-135 closed: see
  *Consequences*.

### Linking an account

**Who may link.** Any person who may open the console
([D-131](0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md)),
for themselves only. A people manager links their own account as anyone does, and cannot link one
to anyone else.

1. **The person starts it**, signed in to the console within the last ten minutes, as the console's
   settings ask: *Link a GitHub account* on their page, a form sent with the console's CSRF token,
   or `ehosctl github link`, which starts an attempt and opens its page in the browser. Either way,
   before it sends the browser to GitHub, the page checks the recent sign-in and names the person
   who is signed in. A session someone else took over cannot start a link without signing in
   again, unless its last sign-in was within those ten minutes (see *Consequences*).
2. **EHOS sends the browser to GitHub's authorization page** with a `state` and a PKCE challenge.
   The state is single-use, expires after ten minutes, and is bound to the person and to the
   browser's console session. A person holds at most one live state: a new start replaces it, and
   expired states are pruned. A marked attempt whose revocation did not succeed (step 5) is kept as
   a notice, no longer a live state, until the person has seen its advice.
3. **The person authorizes the app on GitHub** as the account they are signed in to there.
4. **The callback** looks the state up before anything else, a sign-in included. It checks the
   state, the PKCE verifier, and that the console session is still the person's who started it.
   Any refusal ends the state at once, and the code is never exchanged. A callback with no console
   session ends the state it names too, records nothing, since it names nobody
   ([D-46](0046-audit-records-own-account-links-and-api-refusals.md)), and only then sends the
   browser to sign in. A link begun by one person and finished in
   another person's browser is refused, and the code it carried cannot be finished later in the
   first person's browser either. So nobody can send a colleague a link that ties the colleague's
   account to themselves.
5. **EHOS calls GitHub, outside any transaction.** It exchanges the code for a user access token,
   reads `GET /user` once for the numeric `id` and the `login`, and revokes the whole authorization
   (`DELETE /applications/{client_id}/grant`), which ends the access token and the refresh token
   GitHub returns with it. Neither token is written to a column, a log line or an audit detail.
   Since the grant is revoked, GitHub asks again the next time, and does not link an account
   silently. If revoking fails, the link is still made and the failure is logged. EHOS holds
   neither token, but the grant stays on GitHub, and its refresh token lasts six months. So the
   console tells the person to revoke the app under *Authorized GitHub Apps* in their GitHub
   settings, and until they do, GitHub may not ask again. The attempt is marked before the code
   is exchanged. An attempt so marked whose revocation did not succeed, for any reason after the
   exchange was sent (EHOS stopped, the exchange timed out, or its answer was refused), shows on the
   person's page, and in the outcome `ehosctl` reads, with the same advice. A refusal reached after
   GitHub's redirect carried a code gives that advice too, since the person's authorization stays
   on GitHub when EHOS never exchanges the code.
   Each call goes through the proxy, follows no redirect, is not retried, connects within 5 seconds
   and ends within 10, and reads at most 64 KiB. The answer is input: `id` must be a positive
   integer and `login` a GitHub login, or the link is refused as `github_unavailable`.
6. **D-110's links go first**, while the installation has any (*The links and claims made under
   D-110*), in a transaction of their own, which stands whatever happens to the link.
7. **The link is made** in one transaction. It takes the bindings' lock shared
   ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), checks that the person
   is not disabled and that no other person has the account linked, writes the link, confirmed, and
   records it. A person disabled while GitHub answered is refused. A person who links an account
   they already have linked keeps that link, and its login is brought up to date. No one else
   confirms it.
8. **The person is told.** Where the installation sends mail, EHOS mails the person once the link
   is committed, so a link they did not make does not go unseen.

**What is kept.** The GitHub account's numeric id, which GitHub keeps when a login changes, and the
login for display only, as D-110 keeps them. A link also records how it was proved:
`github_sign_in` for this record's links, `run_claim` for D-110's. Nothing else is read or kept.

**What is refused.**

- `already_linked` when another person has that GitHub account linked. The conflict is shown, as
  D-110 shows it, and only a people manager or that person can remove their link.
- `no_github_app` when the installation has no GitHub App. The refusal names the installation
  administrator's command, `ehosctl upgrade --github-app`.
- `not_yours` when the state is unknown, used, ended by an earlier refusal or expired, or the
  console session is not the person's who began.
- `denied` when the person declines on GitHub, and `github_unavailable` when GitHub does not
  answer in time or answers with what is not a GitHub user.
- `not_permitted` when the person was disabled meanwhile.

**Removing a link** stays as D-110 has it: the person, or a people manager, removes it, and the next
exchange is refused.

**What is recorded.** `github_account.link`, with the GitHub id, the login and how it was proved,
accepted or refused with its reason; `github_account.remove`, as now. A person's refused links are
recorded up to 60 a minute for each person, as
[D-169](0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md)
bounds a person's refusals elsewhere, and past that refused unrecorded. `github_account.claim` and `github_account.confirm` are no
longer written. Rows already written keep their actions. The audit table of
[ehosctl.md](../ehosctl.md) gets its rows with the step that builds this.

### An installation without a GitHub App

- **Deploying by hand needs no GitHub account** and works as before.
- **No one can link an account.** The console's GitHub accounts page and `ehosctl github link` say
  that the installation has no GitHub App and who turns it on.
- **A pipeline's exchange is refused as `actor_unknown`**, as for any account not linked. Its
  message adds what to do: in an installation without a GitHub App, ask the installation
  administrator to turn it on; in one with it, link the account from the console or with
  `ehosctl github link`.
- **Where CI is set up, it is said first.** Trusting a repository in the console or with
  `ehosctl trust` warns when the installation has no GitHub App, since no run will deploy until it
  has one. `ehosctl install` offers `--github-app`; it is not required, so an installation for a
  trial or without CI registers nothing.

### The links and claims made under D-110

- **Claims waiting for a confirmation are withdrawn** by the migration that removes the claim. Each
  withdrawal is recorded as `github_account.withdraw`, under no principal, as what EHOS does on its
  own is recorded. No route confirms them any more.
- **Confirmed links stay in force until the installation's GitHub App is shown to work**, since
  without it no one could link again, and CI would stop for nothing.
- **The first answer GitHub gives through the GitHub App** shows that it works: a client secret
  mistyped or a callback URL wrong would have refused it. Once GitHub has named a valid user, and
  before that link's own checks, EHOS removes every link whose proof is `run_claim`, in a
  transaction of its own that stands even if the link is then refused. So an unproven link never
  blocks the account's holder, nor a person linking again the account they held. Each
  removal is recorded as `github_account.remove`, under no principal, with the reason `not_proven_by_github`. Each removal is a conditional update of a link not yet
  removed, so it is made and recorded once. Each person then links again by signing in with GitHub.
  Until they do, their runs are refused as `actor_unknown` with the message above. One kind of
  proof then holds for every link.

### What `ehosctl` gets

| Command | Route |
| --- | --- |
| `ehosctl github link` (new) | `POST /api/v1/me/github-accounts/attempts` starts an attempt and gives its id and its page; `GET /api/v1/me/github-accounts/attempts/:id` gives its outcome, to its own person only. Opens that page in the browser, where the console session takes the attempt as its state only if the session's person started it; otherwise the page refuses as `not_yours`, records it, and ends the attempt. The attempt is the person's one live state, and starting one replaces the last; the start is under the rate limit of the `/me` routes, 600 a minute for each caller. Reads that attempt's outcome every few seconds: waiting, linked, or refused with its reason. A linked outcome says when revoking the grant failed, so `ehosctl` prints the same advice the console gives. Gives up after the state's ten minutes. A link the person already had never counts as this attempt's outcome |
| `ehosctl github list`, `ehosctl github remove` | As now |
| `ehosctl people github list`, `ehosctl people github remove` | `GET /api/v1/github-accounts` lists the links, not the claims waiting, to a holder of `ehos.people.manage`, as now; remove as now |
| `ehosctl install --github-app`, `ehosctl upgrade --github-app [--github-app-owner <organization>]` (new) | The platform plane, outside EHOS's API ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)) |
| `ehosctl github claim`, `ehosctl people github confirm` (removed) | `POST /api/v1/me/github-accounts` and `POST /api/v1/github-accounts/:id/confirm` are removed |

Their issue in ehos-tools, and their rows in [ehosctl.md](../ehosctl.md), come with the step that
builds them.

### Consequences

- Good, because a developer links their account in one visit, alone, before their first run fails
  rather than after.
- Good, because the people manager's confirmation, D-152's exception and #1144's refusal all go,
  and with them a page nobody understood.
- Good, because the proof is GitHub's own: whoever links the account holds it at that moment.
- Bad, because each installation registers a GitHub App, under a person's or an organization's
  account, and keeps its client secret. Mitigation: the manifest makes it one confirmation, the
  secret is kept as the SMTP password is, and the app can do nothing but name the person who
  authorizes it.
- Bad, because the app is public. Anyone can see its name and page on GitHub. Mitigation: it holds
  no permission, so seeing or installing it gives nothing.
- Bad, because a compromised governance plane can again write out what it holds. Today the proxy
  checks the name in the TLS handshake, so GitHub's API behind the same front end stays out
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md),
  [#692](https://github.com/EmpoweredHouse/eh-os/issues/692)). With a GitHub App, the proxy admits
  `api.github.com` and `github.com` by name. Code running in the governance plane could then push
  to a repository or write a gist with a token of its own, and a proxy that checks names cannot
  limit paths. Mitigation: only in an installation with a GitHub App. No other way was found: the
  token GitHub returns does not say whose it is, so the governance plane must ask `GET /user`.
- Bad, because a session someone else holds, unlocked and recently signed in, can still link the
  holder's own GitHub account to the person, and that link outlives the session. Mitigation: a
  start asks for a sign-in within ten minutes, the person is mailed where mail is set up, and the
  person or a people manager removes the link.
- Bad, because a GitHub account several people use, such as a bot that starts runs for others, can
  now be linked by one of them alone, and every run it starts then deploys with that person's
  authority. Under D-110, a people manager saw it first. Mitigation: a people manager sees every
  link with `ehosctl people github list` and removes one.
- Bad, because when an installation's app first works, every developer's CI stops until they link
  again. Mitigation: the refusal says what to do, and the installation administrator turns the app
  on when the team is ready.
- Bad, because the app belongs to a GitHub account that may leave the company. Mitigation: register
  it under an organization with `--github-app-owner`; a lost app is replaced with `upgrade
  --github-app`, and links made through it stay, since they hold GitHub ids, not tokens.
- Neutral: attribution, four eyes, the exchange and its other refusals do not change.

### Confirmation

Tests the step that builds it must write; none exists yet:

- A link is made only by the callback of a flow the same person began in the same console session.
  Another person's session, a reused or expired state, or a wrong PKCE verifier is refused and
  recorded (`not_yours`), and makes no link ([FM-21](../TESTING.md#authority)). A callback refused
  in one session, then opened in the session that began the flow, is refused too, and its code is
  never exchanged. A callback with no console session ends its state the same way. An attempt that `ehosctl` started, opened in another person's
  console session, is refused there and ended.
- The grant GitHub returns is revoked before the callback answers, and no column, log line or
  audit detail holds its access or refresh token. GitHub is a Hammox mock behind a behaviour
  (D-160), and its answers outside the limits, or naming no valid id or login, are refused.
- When revoking the grant fails, the link is still made, the log line holds neither token, and the
  console and the attempt's outcome tell the person to revoke the app on GitHub.
- A GitHub id linked to another person is refused as `already_linked`. A person disabled while
  GitHub answered is refused, and `test/ehos/binding_lock_test.exs` races linking against disabling.
- A person's refused links past 60 a minute are refused unrecorded, as D-169 has it.
- An installation without a GitHub App refuses linking as `no_github_app`, keeps D-110's confirmed
  links in force, and refuses an unlinked actor with the message that names the administrator's
  command.
- The first valid answer through the GitHub App removes every `run_claim` link once, each
  recorded, even when that link is then refused, and a second removes nothing. A person whose
  account was linked to someone else by a claim links it, and a person relinking their own claimed
  account keeps one link.
- The chart adds `github.com` and `api.github.com` to the proxy only with a GitHub App.
- The step updates what this record changes in the architecture: the threat model's rows for
  GitHub's redirect into the console and for the governance plane's way out to GitHub, the sentence
  of `docs/architecture/cross-cutting/governance-plane-trust.md` that says GitHub's API stays out,
  and the Secret `ehos-github-app` among what the governance plane's pods are given.
- The manifest flow is tried once against GitHub before the step closes: that GitHub accepts a
  loopback `redirect_url` for the manifest, a manifest with no permissions and an inactive webhook,
  and that a no-permission app's user token reads `GET /user`. GitHub's documentation implies the
  last but does not say it outright.

## Pros and cons of the options

### A sign-in with GitHub through a GitHub App registered from a manifest

- Good, because registering is one confirmation on GitHub; the client id and secret reach the
  installation without being copied by hand.
- Good, because a GitHub App's access token expires after eight hours even if revoking it failed,
  while the app's token expiry stays on, as the manifest leaves it. The grant itself stays until
  revoked.
- Bad, because it must be public for people outside the owning organization, and its conversion
  returns a private key and webhook secret that `ehosctl` must take care to throw away.

### A sign-in with GitHub through an OAuth App registered by hand

- Good, because any GitHub user can authorize an OAuth App, with no public or private setting, and
  it has no key or webhook to discard.
- Bad, because the administrator fills GitHub's form and copies the client id and secret by hand,
  where a mistyped callback URL is found only when the first person tries.
- Bad, because its token does not expire if EHOS fails to revoke it.

### GitHub's device flow through one shared OAuth App

- Good, because no installation registers anything or keeps a secret; the device flow needs no
  callback URL and no client secret.
- Bad, because every installation depends on an app EmpoweredHouse owns, whose name each person
  sees on GitHub's consent page.
- Bad, because a code can be phished: one person can give a colleague a code to enter on GitHub,
  and link the colleague's account to themselves. The callback check of option 1 has no equivalent
  when no browser comes back to EHOS.

### No application: a workflow and a one-time code

- Good, because it registers nothing and reuses the GitHub Actions token EHOS already verifies.
- Bad, because the person needs a repository with a workflow, and a few minutes, to link.
- Bad, because the code can be handed to someone else, as in the device flow.

### D-110 as it is

- Good, because it needs no integration with GitHub beyond its tokens.
- Bad, because nobody understood it, it needs a second person and an exception for an installation
  of one, and a people manager confirms what they cannot check.

### What is kept, and what is done with GitHub's token

- **The id and the login, the token revoked at once (chosen).** Nothing kept can act on GitHub.
- **The id and the login, the token left to expire.** Lost: nothing is gained by leaving it valid.
- **The token as well**, to check later, for example, membership of an organization. Lost: EHOS
  would keep a credential of every developer's, and nothing asks for that check.

### Who registers the GitHub App, and where its secret is kept

- **`ehosctl`, the secret in a Secret as SMTP's (chosen).** The path an installation administrator
  already knows, and the console gains no new power.
- **The console, the secret in OpenBao.** Lost: the governance plane would read a secret from
  OpenBao, where [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
  and [D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)
  have it only write.

### What an installation without a GitHub App does

- **Its CI waits, and each refusal says how to turn it on (chosen).** One way to link.
- **D-110's claim stays as a fallback.** Lost: two ways to maintain, test and explain, one of them
  the way nobody understood.
- **The GitHub App is required.** Lost: an installation for a trial, or without CI, would register
  an app it never uses.

### What becomes of the links and claims made under D-110

- **Claims withdrawn; links removed by the first answer through the GitHub App (chosen).** One
  kind of proof for every link, and no CI stops before people can link again, nor for an app that
  does not work.
- **Links kept for good.** Lost: two kinds of proof would stay side by side.
- **Links and claims removed by the upgrade itself.** Lost: CI would stop in every installation
  until its administrator turned the app on.

### What `ehosctl` gets

- **`github link`, which opens the console (chosen).** The link always ends in the browser, where
  the console session is checked.
- **Linking in the console only.** Lost: a person working in the terminal would have to find the
  page.

## More information

Decided under [#2310](https://github.com/EmpoweredHouse/eh-os/issues/2310), with the user, on 11
December 2026.

When it is accepted and built, [#1144](https://github.com/EmpoweredHouse/eh-os/issues/1144)'s point
1, the `github_account.claim` row of [#638](https://github.com/EmpoweredHouse/eh-os/issues/638),
and the count of claims waiting ([#1094](https://github.com/EmpoweredHouse/eh-os/issues/1094)) no
longer apply.

GitHub's documentation it relies on:
[registering a GitHub App from a manifest](https://docs.github.com/en/apps/sharing-github-apps/registering-a-github-app-from-a-manifest),
[making a GitHub App public or private](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/making-a-github-app-public-or-private),
[generating a user access token](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app),
and [revoking a token](https://docs.github.com/en/rest/apps/oauth-applications).

Revisit when EHOS needs more from GitHub than who a person is, such as reading a pull request's
review, or when GitHub changes what a no-permission app's user token may read.
