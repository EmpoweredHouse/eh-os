---
status: accepted
date: 2026-10-01
decision-makers: [Emil]
consulted: [issue 95, RFC 6749, RFC 7523, RFC 7636, RFC 8707, RFC 9068, RFC 9207, RFC 9700, OpenID Connect Core 1.0, OpenID Connect RP-Initiated Logout 1.0]
---

# D-64 · A person signs in to an application's pages through EHOS with OpenID Connect, and the pages get the credential EHOS already issues, one for each application they call

*Partly answered by [D-242](0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md) (accepted, 16 December 2026, not built yet):* the first item of "Not decided here" for a person who comes to one application by themselves, who is an account of that application, not a person in EHOS.

*Amended by [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md) (accepted, 30 November 2026, not built yet):* EHOS is also a provider for the AI assistant clients an installation lists by their Client ID Metadata Document, and for the built-in `mcp-inspector`.

*Amended by [D-88](0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md) (accepted, 9 October 2026):* the granted set is the client's own
application and every agreed application, whether or not the authorization request names them.

*Amended by [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md) (accepted, 1 October 2026):* gate 3 runs the Basic
OP modules in the suite's generic plan with `private_key_jwt`, and the Config OP plan, with named
expected failures; PKCE stays required, and only a conformance build lets the suite's clients omit
it; ID tokens carry no `at_hash`; `attesto_phoenix` is not used.

*Amended by [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md) (accepted, 2 October
2026):* the client's key file is a JWK with a thumbprint `kid`; its `post_logout_redirect_uri` is
exactly `https://<host>/`; and an application's one address as `resource` is
`https://<application>.<environment>.<installation domain>`.

*Amended by [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) (accepted, 2 October 2026):* a workload that serves pages, and so a client of sign-in, is one whose `ehos.yaml/v2`
declares `sign_in`, which needs its entry `web` public.

Amends [D-24](0024-identity-issued-by-ehos.md) (EHOS becomes an OpenID Connect provider, for the
workloads it deploys and for nobody else), [D-33](0033-credential-format-and-keys.md) (a
credential is renewed behind a session, not only asked for by hand, and names the client it was
issued to) and [D-56](0056-what-a-workload-is-given-at-start.md) (a workload that serves pages is
given a client key). Bears on
[D-51](0051-ehos-yaml-is-defined-by-ehos.md) (`ehos.yaml` gains a key) and on
[D-44](0044-issuer-publishes-credential-metadata.md), which is proposed and says EHOS "is not an
OAuth authorization server": its issuer document stays, beside the provider's (below,
*Discovery*).

## Context and problem statement

Today a credential reaches an application in one way: a person copies it from `/credentials` and
presents it as a bearer token ([D-33](0033-credential-format-and-keys.md)). That is enough for a
command called from a terminal, and it is what Stage 5 ships
([stage-5 plan](../plans/stage-5-first-deployment.md)). It is not enough for an application with
pages of its own, which is most of them ([D-22](../ADR.md#d-22)). Such an application has a sign-in
page, and today its only choice is to sign people in itself and implement
`EhOsContract.Authorizer` on its own. The roles bound in EHOS then mean nothing to it, and an
installation of ten applications has ten directories of people and ten places to remove someone who
left.

The Stage 5 plan names the missing piece: "Browser sign-in through EHOS is a stage of its own, with
a record amending D-24, before the first link is handed to a client." Issue 95
lists what an application built on `eh-os-contract` needs from it:

1. a way for a browser to sign in to the application with EHOS, ending with the application
   holding a session;
2. a way for the application to get, and keep getting, a credential for that person. A credential
   lives ten minutes and a browser session lives hours;
3. people who are not console people: a patient, a client's own customer, self-registration,
   thousands of users per application.

[D-24](0024-identity-issued-by-ehos.md) excluded "a general OpenID Connect provider for third
parties". This record decides the first two needs and deliberately does not decide the third
(below, *Not decided here*).

The pages come in two shapes, and the record has to serve both:

- **Usually, the pages live in the application's own workload.** A project may hold many OTP
  applications, each implementing a contract of one domain; for EHOS that is one application,
  named after the domain ([D-43](0043-verifier-as-built-authorizes-in-the-engine.md)), with one
  image and one `ehos.yaml` ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)). Its pages call only
  that application.
- **Sometimes, one set of pages calls several applications**: a product whose processes belong to
  more than one domain, with one frontend in front of them ([D-22](../ADR.md#d-22)). A credential
  names exactly one application as its audience ([D-33](0033-credential-format-and-keys.md)), so
  such pages need one credential per application they call, all from one sign-in.

## Decision drivers

1. **The roles bound in EHOS are what the application enforces.** No second model of grants in the
   application, and no second directory of the company's people
   ([D-31](0031-roles-and-the-union-credential.md)).
2. **A request is still decided locally** ([§6.4](../architecture/evidence/when-something-breaks.md),
   [FM-19](../TESTING.md#authority)). Signing in and renewing may need EHOS; serving a request must
   not.
3. **A removed binding or a disabled person stops working within the credential's lifetime**, ten
   minutes, for a session as for a copied credential ([FM-20](../TESTING.md#authority)).
4. **A standard protocol and a community-proven library on both sides**, never our own OAuth
   (CONTRIBUTING.md, and D-24's own mitigation for owning security-sensitive code).
5. **A client's own identity provider can be added upstream later without changing applications**
   (D-24, driver 4).
6. **Nobody gains authority through sign-in.** A client is a workload EHOS deployed, where a
   sign-in may return to is decided by EHOS, not asked for, and pages get a person's credential for
   an application only where someone answerable for that application agreed
   ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
7. **One sign-in for pages that call several applications, without changing the credential.** It
   keeps one audience, so a credential taken from one application is refused by every other.
8. **Footprint on a small server** ([D-23](../ADR.md#d-23)): no second identity system with its
   own database and its own model of users.

## Considered options

For how a browser signs in:

1. **OpenID Connect authorization code flow with PKCE, EHOS the provider.** The workload serving
   the pages is a confidential client; EHOS's token endpoint issues the existing credential as the
   access token, an ID token for the session, and a refresh token that renews both.
2. **A session at EHOS that the application exchanges for credentials** (OAuth 2.0 Token Exchange,
   RFC 8693). The application still has to send the browser to EHOS and get something back, so the
   browser leg of option 1 is rebuilt without its standard.
3. **Authentication at the ingress** (oauth2-proxy, or the ingress controller's forward-auth
   against EHOS). The application has no sign-in code and receives the credential in a header.
4. **Keep the copied bearer credential**, and leave pages to the application's own sign-in with its
   own `Authorizer`.

For what runs the provider, if option 1 (the libraries as found on 1 October 2026, *More
information*):

1. **attesto inside the governance plane**, over EHOS's own tables of people and bindings, through
   its store and keystore behaviours.
2. **boruta inside the governance plane.**
3. **Ory Hydra beside EHOS** in its "bring your own login and consent" mode, EHOS answering its
   login and consent requests.
4. **Our own endpoints over JOSE**, which EHOS already signs credentials with.
5. **Zitadel, Keycloak or Authelia**, which keep users of their own.

For the relying party in `eh_os_contract_auth`:

1. **oidcc** with `oidcc_plug`, the Erlang Ecosystem Foundation's certified client.
2. **assent**, the client under `ash_authentication` and `pow_assent`.
3. **openid_connect** (DockYard).

For pages that call several applications:

1. **One credential per application, each asked for by its address** (RFC 8707 Resource
   Indicators): the client is the workload that serves the pages, and it names the application a
   credential is for on each token request.
2. **One credential naming every application the pages call** as its audience.
3. **The pages act with authority of their own** and the applications trust them for the person
   ([G-3](../ADR.md#g-3)).
4. **Not at all in v1**: each application's pages sign in on their own.

For how the credential behind a session is renewed:

1. **A rotated refresh token**, used by the application's server, each use re-deciding the
   credential from the bindings in force.
2. **A silent re-authentication** of the browser (`prompt=none`) every ten minutes.
3. **A longer credential for sessions.**

## Decision outcome

Chosen: **OpenID Connect's authorization code flow with PKCE, with EHOS the provider through
attesto inside the governance plane, applications the relying party through oidcc, one
credential per application asked for by its address, and the credential behind a session renewed
by a rotated refresh token**. It is the only option that lets an application in any language sign
people in with a library it already has, keeps EHOS's people and bindings the only ones, and leaves
the request path as it is. Options 2 and 3 for the flow both turn out to need option 1
underneath: token exchange needs a browser leg, and an ingress proxy is itself an OpenID Connect
client. Option 3 stays available later as a way to deploy the client for an application that wants
no code, not as a second protocol. Pages that call several applications are designed in from the
start, although the usual case has one, because the usual case is the special case of it where the
list is the workload's own application, and adding it later would change who a client is.

**What EHOS becomes.** An OpenID Connect provider whose clients are exactly the workloads it
deploys that serve pages, one client per workload × environment. It is still not a provider for
third parties, for software EHOS does not deploy, or for single sign-on to the company's other
software.

- **The client** is the workload that serves the pages, in one environment. Its `client_id` is
  `<workload>/<environment>`, where the workload is named as EHOS names what it deploys: an
  application's own workload by the application's name, so in the usual case the `client_id` is the
  credential's audience. It exists while that workload is deployed in that environment, and is
  never registered by hand or dynamically.
- **How a client proves itself: `private_key_jwt`** (OpenID Connect Core §9, RFC 7523), not a
  shared secret. The governance plane holds no Secret and may not read one
  ([D-55](0055-operator-realises-environments-and-deployments.md),
  [D-56](0056-what-a-workload-is-given-at-start.md)), so a secret it would have to check cannot be
  given the way a database password is. Instead the operator generates the client's key pair, once
  per workload × environment, as a Secret in the environment's namespace that the workload mounts,
  and writes only the public key into the deployment's status, which the governance plane already
  reads. EHOS checks each client assertion against that key, with a short `exp` and a `jti` used
  once. The private key never leaves the namespace, and the governance plane never holds anything
  that would let it pose as a client. D-56's list of what a workload is given gains two variables,
  `EHOS_CLIENT_ID` and `EHOS_CLIENT_KEY_FILE`, beside the `EHOS_ISSUER` it already has, and is
  amended by this record.
- **Which applications a client may get credentials for.** Its own application, if it is one,
  always. Any other only when two things hold:
  1. the workload declares it, in a key of `ehos.yaml` that the stage's plan names and a new
     version of `ehos.yaml` defines ([D-51](0051-ehos-yaml-is-defined-by-ehos.md));
  2. someone who could deploy that application in that environment has agreed, as a decision EHOS
     records ([D-39](0039-audit-record-of-platform-decisions.md)). Declaring is asking, never
     granting: pages that could get a credential for an application can act there as anyone who
     signs in, with that person's roles, so the application's side decides. A later deployment
     whose list grows waits for the same agreement, as any widening does
     ([§4.2](../architecture/authority/roles-and-capabilities.md)).
- **How an application is named in a request.** By the address EHOS assigned it in that environment
  ([D-55](0055-operator-realises-environments-and-deployments.md)), as the `resource` parameter of
  [RFC 8707](https://www.rfc-editor.org/rfc/rfc8707), which requires an absolute URI. EHOS maps
  the address to the audience `<application>/<environment>`; the credential is unchanged. An
  address the client may not get credentials for is refused with `invalid_target` and recorded.
- **Where a sign-in returns.** Exactly one redirect URI, `https://<address EHOS assigned the
  workload>/auth/ehos/callback`, compared as an exact string. A request naming any other is refused
  without redirecting.
- **The flow.** Authorization code only, PKCE with `S256` required, `state` and `nonce` required.
  The authorization response carries `iss` ([RFC 9207](https://www.rfc-editor.org/rfc/rfc9207)),
  and the client checks it. No implicit flow, no password grant
  ([RFC 9700](https://www.rfc-editor.org/rfc/rfc9700)). The authorization request may name, as
  `resource`, other applications the pages will ask credentials for. The sign-in's **granted set**
  is the client's own application, if it is one, and the applications the request named, each of
  which the client may get credentials for; a later request may name only applications in it. The
  one scope is `openid`. There is no consent screen: the company's own application asks, and what it
  may do is the person's role bindings, which an administrator already decided.
- **Who may sign in.** A person EHOS knows, not disabled, with at least one role bound, in that
  environment, in one of the applications of the granted set. Anyone else is
  refused at the authorization endpoint with a page saying so, and the refusal is recorded as a
  refused credential is
  ([FM-16](../TESTING.md#authority), [D-39](0039-audit-record-of-platform-decisions.md)).
  Signing in to an application signs the person in to EHOS, with the sign-in `phx.gen.auth`
  already gives the console ([D-35](0035-people-join-by-invitation.md)); a person with no platform
  role sees nothing there they could not before.
- **What the token endpoint returns.**
  - the **access token** is the credential of [D-33](0033-credential-format-and-keys.md) and
    [D-40](0040-queries-in-the-contract-with-scope.md): same key, same claims, ten minutes, one
    audience, plus one claim, `client_id` ([RFC 9068 §2.2](https://www.rfc-editor.org/rfc/rfc9068#section-2.2)),
    naming the client it was issued to. A verifier that does not know the claim ignores it, so
    `eh_os_contract_auth` verifies it as it does today; the claim lets an application, and EHOS's
    record of the issuance, tell a person acting through another application's pages from the
    person acting directly, which G-3 will need. Each token request, at the code exchange or a
    refresh, returns one credential: for the one `resource` it names, or, naming none, for the
    client's own application. Pages that call three applications make three requests, each with the
    refresh token the one before returned, and a person with no role in one of them gets no
    credential for it, refused and recorded as [FM-16](../TESTING.md#authority) requires, while
    the other two work. A refused request does not consume the refresh token it presented;
  - at the **code exchange**, a request without `resource` from a client whose person holds no role
    in its own application gets a credential for the first application, in the order the
    authorization request named them, where they do; the authorization endpoint has already
    established that one exists;
  - an **ID token** for the application's session, with `aud` the `client_id`, signed with the same
    key, and never carrying `cap`. The bearer verifier already refuses a token without `cap`; that
    refusal is now a security property, pinned by a test, since in the usual case an ID token's
    `aud` equals a credential's;
  - a **refresh token**, opaque, held by the workload's server and never by the browser.
- **Renewal.** Each use of a refresh token is a credential issuance for one application and is
  decided again from the bindings in force, as `Ehos.Credentials.issue/2` decides one today. It
  returns a new credential and a new refresh token, and the old one stops working. A refresh token
  used twice revokes every refresh token of that sign-in
  ([RFC 9700 §4.14](https://www.rfc-editor.org/rfc/rfc9700#section-4.14)); credentials already
  issued cannot be revoked and expire within ten minutes. The renewals of one session must
  therefore not run concurrently, on any replica, and a token response lost in transit ends the
  sign-in: the person signs in again. A removed binding stops the credentials for its application
  within ten minutes; a disabled person, or one with no binding left in any of the client's
  applications, is refused every renewal, so the session ends within ten minutes.
- **How long a sign-in lives.** Three limits, whose numbers the stage's plan proposes and this
  record is amended with when agreed:
  - **absolute**, from the person's sign-in at EHOS (`auth_time`), not from the code exchange.
    EHOS enforces it on every code and every refresh, whatever the client sends, and once the
    EHOS session's `auth_time` is past it the authorization endpoint makes the person sign in
    again, so fetching a fresh code does not extend it;
  - **idle**: a refresh token unused for longer expires;
  - **on demand only**: a credential is renewed when a request of that session needs one, never
    proactively and never by a job of the application while nobody is there. Using the refresh token
    without the person is acting for them in their absence, which is
    [G-3](../ADR.md#g-3)'s.
- **Signing out.** RP-initiated logout ends the EHOS session and revokes the refresh tokens of
  every client that session signed in to. Signing out of one application's pages therefore signs
  the person out of every application on that browser; that is what one sign-in means. Signing out
  of the console is the same act and revokes the same tokens. A logout request carries
  `id_token_hint`, or EHOS asks the person to confirm, so a page elsewhere cannot sign them out
  everywhere; its `post_logout_redirect_uri` is derived from the client's address and compared as
  an exact string, as the redirect URI is. Back-channel logout to the other clients is deferred:
  they cannot renew, so their sessions end within ten minutes.
- **Discovery: two documents, side by side.** EHOS publishes `/.well-known/openid-configuration`
  for the clients of sign-in, and keeps D-44's `/.well-known/ehos-issuer` for the verifier of
  credentials, unchanged.
  - The verifier in `eh_os_contract_auth` reads only `ehos-issuer`, as D-44 says, so an
    application that never signs a browser in never depends on OpenID Connect, and a credential
    copied from the console is checked exactly as one obtained by sign-in.
  - `credential_max_lifetime` stays in `ehos-issuer` alone. It is an agreement between EHOS and the
    verifier about what a leaked key can mint, not part of signing in, and it keeps D-44's
    versioning: a member an older verifier must not ignore comes with `ehos.issuer/v2`, which that
    verifier refuses. Discovery has no such rule; unknown members are ignored.
  - `issuer` and `jwks_uri` appear in both, with the same values, served from one function and
    pinned by a test, so they cannot drift. D-44 is still proposed; until it is accepted and its
    document served, `openid-configuration` stands alone and the test waits for it.
  - D-44 rejected RFC 8414's document partly because EHOS was not an authorization server. That
    reason is gone. Its other two stand: a lifetime member would be an extension in a registry EHOS
    does not own, and it would lose `ehos-issuer`'s versioning. D-44 itself expected this: when EHOS
    offers an OAuth flow, it publishes the standard metadata for it, and the shared fields agree.

**The provider's library: attesto, held to a gate.** attesto is the only Elixir provider that
has, in a stable release, Ed25519 signing, keys supplied through a behaviour (`Attesto.Keystore`,
so the key of D-33 is the only key), refresh rotation with family revocation in a store EHOS
implements (`Attesto.RefreshStore`), PKCE required, and end-session. It is also one author's and
four months old. So the stage's first step is a spike that must show, before anything depends on
it:

1. the access token the token endpoint returns can be EHOS's credential, issued by
   `Ehos.Credentials`, not a token of attesto's own format;
2. its stores can sit on EHOS's tables, in EHOS's transactions, with the audit row of
   [D-39](0039-audit-record-of-platform-decisions.md) in the same transaction;
3. the OpenID Foundation's conformance suite passes for the Basic OP and Config OP profiles,
   against EHOS, in CI, except the checks that require RS256 (below), which are expected to fail
   and are listed by name in the evidence;
4. a `resource` is checked against the client's agreed applications and yields one credential
   per token request (attesto's `Attesto.ResourceIndicator` validates and authorizes `resource`,
   and a refresh may narrow the granted set but never widen it);
5. a client assertion (`private_key_jwt`) is refused when expired, replayed, or signed by a key
   other than the one the deployment's status names;
6. only what this record lists is reachable: no dynamic registration, implicit, hybrid, CIBA, PAR,
   device flow or verifiable-credential endpoints mounted.

The version of `attesto`, and of `attesto_phoenix` if any of it is used (89 releases since 31 May
2026, at its third major version), is pinned exactly, and every upgrade is reviewed as EHOS's own
code would be. If the spike fails any of the six, the provider is Hydra (option 3) and this record
is amended before code depends on it.

**ID tokens are signed with Ed25519, not RS256.** OpenID Connect Core (§15.1) and Discovery require
a provider to support RS256 for ID tokens. EHOS has one key, Ed25519
([D-33](0033-credential-format-and-keys.md)), and every relying party in v1 is
`eh_os_contract_auth`, whose library verifies Ed25519. EHOS therefore deviates from that one
requirement, accepts that the conformance suite's RS256 checks fail, and adds an RS256 key only
when a relying party outside the BEAM needs one. One detail is the spike's to settle: oidcc names
the algorithm `EdDSA`, while D-33's credentials, and the `alg` member of each key in the JWKS, say
`Ed25519`, RFC 9864's name. If oidcc refuses an ID token whose header says `Ed25519`, the spike
decides together the ID token's header, the keys' `alg` member and
`id_token_signing_alg_values_supported`, so that no relying party that checks a key's `alg`
against a token's sees them disagree; credentials keep `Ed25519`.

**What applications get.** A second Plug in `eh_os_contract_auth`, for a browser session rather
than a bearer token, built on oidcc and `oidcc_plug` (at least 3.9.0 and 0.5.1, which fix
CVE-2026-75759, CVE-2026-66883 and CVE-2026-66884). `oidcc_plug` signs the browser in and handles
the callback; renewal is not in it, so the Plug calls `Oidcc.refresh_token/5` itself, passing
`resource` in its `body_extension` when the pages call more than one application. It keeps the
refresh token and one credential per application on the server, in a table of the workload's own
schema keyed by the session, never in Phoenix's default cookie session, which would hand the
refresh token to the browser. It renews a credential when a request needs one and it has expired
or is about to, and one renewal runs at a time per session, however many LiveView processes and
replicas that session reaches: a renewal first takes a lease on the session's row, with an expiry,
then reads the row again and renews only if the credential is still stale, so a waiter uses the
credential its predecessor got instead of presenting a refresh token already used. No database
transaction stays open across the call to EHOS; the call's timeout is shorter than the lease, and
a waiter gives up after a bounded wait. It hands the engine the same
verified credential the bearer Plug does. The engine does not change.
oidcc is also what EHOS uses when it becomes a relying party of a client's own identity provider.

**Not decided here.**

- **People who are not console people.** Whether a patient or a client's customer is a principal in
  EHOS at all, with self-registration and thousands per application, or an actor the application
  holds inside its own authority, is end-user delegation from another direction
  ([G-3](../ADR.md#g-3), [D-07](../ADR.md#d-07)'s "delegated end user"). It needs its own
  record, asked for in [issue 100](https://github.com/EmpoweredHouse/eh-os/issues/100). Until it
  has one, an application's own end users stay the application's.
- **Pages with authority of their own.** Pages that carry the person's credentials are decided
  here. Pages that would do, for the person, something the person may not do themselves, or that an
  application would trust for the person without the person's credential, are end-user delegation
  ([G-3](../ADR.md#g-3)) and stay undecided.
- **Sign-in through a client's own identity provider.** It sits upstream of EHOS's sign-in, as D-24
  says, and changes nothing here: applications still talk only to EHOS.
- **MFA.** Still not in v1 ([D-24](0024-identity-issued-by-ehos.md)), and a stronger argument now
  that one sign-in opens every application.

### Consequences

- Good, because the roles an administrator binds on `/bindings` are the roles every application
  enforces, and removing a person removes them everywhere within ten minutes.
- Good, because an application gets sign-in from a library and the template, not from code its
  team writes.
- Good, because requests are still decided locally. The credential and its verification are
  unchanged, and so is FM-19.
- Good, because pages over several applications need no second design: they are the same client
  with a longer list, and each application still sees a credential naming only itself.
- Good, because the protocol is the standard one, so a frontend that is not Elixir, an ingress
  proxy, or EHOS's own upstream provider later all fit without a second design.
- Bad, because EHOS now owns a larger security-sensitive surface: redirect handling, codes, PKCE,
  refresh rotation, logout. Mitigated by a library that implements the protocol, a client set
  EHOS derives rather than accepts, exact redirect matching, the conformance suite in CI, and the
  tests below.
- Bad, because the provider library is young and has one author (`attesto_phoenix` even more so,
  at its third major version in four months), so its maintenance is a risk EHOS carries.
  Mitigated by the gate above, an exact pin, Hydra as the named way out, and keeping EHOS's code on
  attesto's behaviours rather than its generated controllers, so a change of library replaces
  endpoints, not the model.
- Bad, because a signed-in session now depends on EHOS every ten minutes. While EHOS is down,
  requests already holding a credential are decided, and a session whose credential expires cannot
  be renewed: its person is signed out of the application until EHOS returns, and nobody new can
  sign in. [§6.4](../architecture/evidence/when-something-breaks.md) says EHOS is not on the path of a
  call; it is now on the path of a session every ten minutes, and §6.4 now says so. A longer
  credential would loosen it at the cost of FM-20, and is not chosen.
- Bad, because a workload that may get credentials for other applications is worth more to an
  attacker: compromised, it acts in each of them as everyone who signs in. Mitigated by the
  agreement on the application's side, one audience per credential, and the audit record of each
  issuance naming the client.
- Bad, because `ehos.yaml` gains a key and a version, and the console gains a decision (agreeing to
  a client) with its page and its record.
- Bad, because the operator gains a key pair to generate per workload × environment and a status
  field to report, and every application that signs people in keeps a table of sessions. Both are
  the price of keeping secrets out of the governance plane and the refresh token out of the
  browser.
- Bad, because the deviation from RS256 means EHOS cannot claim certification for the profiles that
  test it. Accepted while every relying party is `eh_os_contract_auth`.
- Neutral: pages over several applications that are a workload of their own, beside the
  applications, need EHOS to deploy a workload without a contract ([D-19](../ADR.md#d-19),
  [D-22](../ADR.md#d-22)). Until it does, such pages live in the workload of one of the
  applications and name the others.
- Bad, because one sign-in now opens every application, so a stolen EHOS session is worth more.
  Mitigated by the bounded sign-in, by sign-out ending all of them, and later by MFA.
- Bad, because password reset and account recovery become something every application's users
  meet, not only console users. They are `phx.gen.auth`'s, as before, until an upstream provider
  takes them over.
- Neutral: D-24's exclusion of "a general OpenID Connect provider for third parties" still holds;
  what changes is that EHOS is a provider at all.

### Confirmation

Tests the stage must have, each in the suite and listed in its evidence:

- a person with no role in any of the client's applications in that environment is refused at the
  authorization endpoint, and the refusal is recorded ([FM-16](../TESTING.md#authority),
  [FM-21](../TESTING.md#authority)); a person with a role only in another application of the
  granted set signs in and gets that application's credential at the code exchange;
- a redirect URI or post-logout redirect URI other than the derived one, a missing or wrong PKCE
  verifier, a reused authorization code, an expired or replayed client assertion, and a client
  that is not a deployed workload × environment are each refused;
- an ID token presented to an application as a bearer credential is refused;
- a logout request without `id_token_hint` signs nobody out until the person confirms;
- a refresh token idle past its limit, or a sign-in past its absolute limit, is refused, and a
  fresh code from EHOS's session does not extend the absolute limit;
- a binding removed, or a person disabled, while a session lives: the next renewal is refused and
  the application stops accepting the person within ten minutes ([FM-20](../TESTING.md#authority));
- `issuer` and `jwks_uri` are identical in `/.well-known/openid-configuration` and
  `/.well-known/ehos-issuer`;
- a refresh token used twice revokes the sign-in; two LiveView processes of one session, on two
  replicas, whose credentials expire together renew without revoking it; a refused renewal leaves
  the refresh token it presented valid;
- a client asking for a credential for an application it has not declared, or has declared without
  the application's side agreeing, is refused with `invalid_target` and recorded; a refresh asking
  for an application outside the sign-in's granted set is refused;
- pages calling two applications get two credentials, each with one audience, and each is refused
  by the other application; a person with a role in only one of them gets a credential for that one
  and a recorded refusal for the other;
- with EHOS stopped, an application decides a request with the credential it holds and refuses
  once that credential expires ([FM-19](../TESTING.md#authority));
- an application built from the template signs a browser in, keeps its session past ten minutes,
  and calls its engine with a credential the engine accepts.

## Pros and cons of the options

### How a browser signs in

#### OpenID Connect authorization code flow with PKCE

- Good, because it is the standard answer to exactly this question, with certified client
  libraries in every language.
- Good, because the access token can be the credential that already exists, so verification and
  the engine stay as they are.
- Good, because an upstream provider later is the same protocol one hop further up.
- Bad, because it makes EHOS a provider, which D-24 avoided, and so a target.

#### Token exchange (RFC 8693)

- Good, because it is a small addition to a token endpoint.
- Bad, because the browser still has to reach EHOS and come back, which is option 1's browser leg
  without its standard, its libraries or its review.

#### Authentication at the ingress

- Good, because the application has no sign-in code.
- Bad, because a forward-auth call to EHOS on each request puts EHOS on every request's path,
  against [§6.4](../architecture/evidence/when-something-breaks.md); and oauth2-proxy beside the
  application is an OpenID Connect client, so it needs option 1 anyway.
- Bad, because renewal and sign-out happen in a component the application cannot see.

#### Keep the copied credential

- Good, because nothing is built.
- Bad, because no person will copy a credential every ten minutes, so every application with pages
  will sign people in itself, and EHOS's roles become advice.

### What runs the provider

#### attesto inside the governance plane

- Good, because people, bindings, issuance and audit are already there, in one transaction.
- Good, because nothing extra runs on the cluster.
- Good, because it has in a stable release what this record needs and boruta lacks: Ed25519, keys
  through `Attesto.Keystore`, refresh rotation with family revocation through
  `Attesto.RefreshStore`, PKCE required, end-session. Its stores are behaviours, with Ecto
  implementations to start from.
- Good, because the research found attesto 1.0.0 listed by the OpenID Foundation as certified for
  the Basic OP, RP-Initiated Logout OP and Back-Channel Logout OP profiles. That listing was not
  confirmed independently when this record was accepted (the page renders its list with a script);
  the spike's own conformance run is what counts.
- Bad, because it is young and narrowly held: first release 30 May 2026, 57 releases and three
  major versions since, nearly every commit by one author. Its surface (OpenID for Verifiable
  Credentials, CIBA, FAPI) is far wider than what EHOS uses. This is what the gate is for.

#### boruta inside the governance plane

- Good, because it is older (certified Basic OP for 2.1.0 in 2022), on Ecto, with users through a
  `ResourceOwners` behaviour, and about 560 000 downloads.
- Bad, because its stable line, 2.3.8, signs ID tokens with the `RS*` and `HS*` algorithms only;
  Ed25519 is only on the 3.0 betas, the last of them from July 2025.
- Bad, because it has no end-session endpoint, and its token table stores a token's value in a
  255-character column, too short for EHOS's credential without changing its migration.
- Bad, because it is one maintainer's too, and three advisories were published on 30 July 2026,
  one critical (expired JWT client assertions accepted), all fixed in 2.3.7.

#### Ory Hydra beside EHOS

- Good, because Hydra is a widely deployed implementation that keeps no users of its own: it asks
  EHOS who signed in and what to grant, and EHOS keeps its sign-in pages.
- Bad, because it is a second workload with its own database on a small server, which D-24 and
  D-23 argue against.
- Bad, because its access tokens are its own. EHOS's credential would have to be carried in them
  through its token hook, or minted beside them, and applications would verify two things.
- Bad, because every sign-in becomes a round trip between two systems whose records of it must
  agree.

#### Our own endpoints over JOSE

- Good, because the subset is small: an authorization endpoint, a token endpoint, discovery, the
  JWKS EHOS already serves, and end-session.
- Bad, because a protocol whose failures are security failures would be written by us, against
  CONTRIBUTING.md's rule and D-24's mitigation. The conformance suite would catch what it tests and
  nothing else.

#### Zitadel, Keycloak or Authelia

- Bad, for the reasons D-24 gave: their own model of users and roles, and their weight. Zitadel is
  also AGPL-3.0, a concern for a product meant to be opened, and Authelia reads users from a file
  or LDAP.

### The relying party

#### oidcc

- Good, because it is the Erlang Ecosystem Foundation's, maintained, and certified as a relying
  party (Basic, Config, Form Post, Third-Party-Initiated Login, RP-Initiated Logout, for 3.0.0).
- Good, because it verifies Ed25519 and does PKCE, refresh and logout, and serves EHOS later as a
  relying party of a client's own identity provider.
- Bad, because of a recent high advisory (CVE-2026-75759, an encrypted unsigned ID token accepted,
  fixed in 3.9.0) and two in `oidcc_plug` fixed in 0.5.0. Mitigated by the minimum versions above.
- Bad, because it runs a supervised worker per issuer in every application, and `oidcc_plug` does
  not renew a session, so that part is `eh_os_contract_auth`'s.

#### assent

- Good, because it is light, stateless, widely used (`ash_authentication`, `pow_assent`) and
  verifies Ed25519.
- Bad, because it is not certified, so more of what a relying party must check is ours to test.

#### openid_connect

- Bad, because it has no PKCE helper, is not certified, and is little used outside DockYard's own
  work.

### Pages that call several applications

#### One credential per application, asked for by its address

- Good, because the credential, its single audience and the verifier stay as D-33 and D-34 made
  them, and a credential stolen from one application is useless at another.
- Good, because it is the standard mechanism (RFC 8707), which attesto implements and oidcc can
  send.
- Bad, because pages over n applications hold n credentials and renew each.

#### One credential naming every application

- Good, because the pages hold one token.
- Bad, because any application receiving it could replay it at the others, which is what one
  audience prevents, and D-33's verifier and FM-16's refusals are per audience.

#### Pages with authority of their own

- Bad, because it is end-user delegation, G-3, undesigned: the record would have to name both the
  pages and the person, and nothing yet says how an application trusts that.

#### Not at all in v1

- Bad, because the first product with more than one domain would put a sign-in per domain in front
  of its users, or sign them in itself, and either undoes driver 1. Designing it later would also
  change what a client is, which every application already relies on.

### How the credential is renewed

#### A rotated refresh token

- Good, because renewal happens on the application's server, out of the browser's sight, for a
  LiveView as for a page.
- Good, because each renewal is an issuance EHOS decides and records, so revocation keeps its
  ten-minute bound.
- Bad, because the application holds a long-lived secret. Mitigated by rotation, reuse detection,
  and the bounded sign-in.

#### A silent re-authentication every ten minutes

- Bad, because it needs the browser in the loop: a LiveView or a background request cannot do it,
  and browsers increasingly block the third-party cookies it relies on.

#### A longer credential for sessions

- Bad, because it lengthens FM-20's bound for every person, which is the property D-33 bought.

## More information

- [Issue 95](https://github.com/EmpoweredHouse/eh-os/issues/95), and `eh-os-contract`'s `PLAN.md`, E6.
- The libraries as found on 1 October 2026, from hex.pm, their repositories and their published
  advisories:

  | Library | Version, date | Licence | Note |
  | --- | --- | --- | --- |
  | `attesto` / `attesto_phoenix` | 2.1.0, 12 Sep 2026 / 3.3.3, 30 Sep 2026 | MIT | First release 30 May 2026; one author |
  | `boruta` | 2.3.8, 1 Aug 2026; 3.0.0-beta.4, 5 Jul 2025 | MIT | Ed25519 only in 3.0 betas; advisories GHSA-xjv8-vmh5-xhf6, GHSA-w869-fcf2-68vp, GHSA-5q9h-vf5j-fr2g |
  | `lockspire` | 1.5.0, 28 Aug 2026 | Apache-2.0 | No Ed25519, no certification claim; not considered further |
  | `ex_oauth2_provider` | 0.5.7, 5 Aug 2023 | MIT | No OpenID Connect, no PKCE; unmaintained |
  | Ory Hydra | v26.2.0, 20 Mar 2026 | Apache-2.0 | Headless; own database |
  | `oidcc` / `oidcc_plug` | 3.9.0, 30 Aug 2026 / 0.5.1, 4 Aug 2026 | Apache-2.0 | Certified RP; CVE-2026-75759, CVE-2026-66883, CVE-2026-66884 fixed |
  | `assent` | 0.3.1, 20 Jun 2025 | MIT | Not certified |
  | `openid_connect` | 1.0.1, 7 Jan 2026 | MIT | No PKCE helper |
  | oauth2-proxy | v7.15.5, 1 Oct 2026 | MIT | Several critical authentication bypasses in 2025 and 2026 |

- Certification: [OpenID certified implementations](https://openid.net/developers/certified-openid-connect-implementations/).
- Revisit when a pilot needs end users who are not EHOS people (G-3), when a client's identity
  provider must sit upstream, if the spike fails its gate, or if attesto stops being maintained.
