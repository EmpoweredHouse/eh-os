---
status: proposed
date: 2026-10-01
decision-makers: []
consulted: [issue 95, RFC 6749, RFC 7636, RFC 9700, OpenID Connect Core 1.0, OpenID Connect RP-Initiated Logout 1.0]
---

# D-64 · A person signs in to an application's own pages through EHOS with OpenID Connect, and the access token the application gets is the credential EHOS already issues

Amends [D-24](0024-identity-issued-by-ehos.md) (EHOS becomes an OpenID Connect provider, for the
applications it deploys and for nobody else) and [D-33](0033-credential-format-and-keys.md) (a
credential is renewed behind a session, not only asked for by hand). Bears on
[D-44](0044-issuer-publishes-credential-metadata.md), which is proposed and says EHOS "is not an
OAuth authorization server".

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

The Stage 5 plan names the missing piece: "browser sign-in to an application through EHOS, a stage
of its own, with a record amending D-24, before the first link is handed to a client". Issue 95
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

## Decision drivers

1. **The roles bound in EHOS are what the application enforces.** No second model of grants in the
   application, and no second directory of the company's people
   ([D-31](0031-roles-and-the-union-credential.md)).
2. **A request is still decided locally** ([§6.4](../ARCHITECTURE.md#64-when-something-breaks),
   [FM-19](../TESTING.md#authority)). Signing in and renewing may need EHOS; serving a request must
   not.
3. **A removed binding or a disabled person stops working within the credential's lifetime**, ten
   minutes, for a session as for a copied credential ([FM-20](../TESTING.md#authority)).
4. **A standard protocol and a community-proven library on both sides**, never our own OAuth
   (CONTRIBUTING.md, and D-24's own mitigation for owning security-sensitive code).
5. **A client's own identity provider can be added upstream later without changing applications**
   (D-24, driver 4).
6. **Nobody gains authority through sign-in.** A client is an application EHOS deployed, and where
   a sign-in may return to is decided by EHOS, not asked for
   ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
7. **Footprint on a small server** ([D-23](../ADR.md#d-23)): no second identity system with its
   own database and its own model of users.

## Considered options

For how a browser signs in:

1. **OpenID Connect authorization code flow with PKCE, EHOS the provider.** The application is a
   confidential client; EHOS's token endpoint issues the existing credential as the access token,
   an ID token for the session, and a refresh token that renews both.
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

For how the credential behind a session is renewed:

1. **A rotated refresh token**, used by the application's server, each use re-deciding the
   credential from the bindings in force.
2. **A silent re-authentication** of the browser (`prompt=none`) every ten minutes.
3. **A longer credential for sessions.**

## Decision outcome

Chosen: **OpenID Connect's authorization code flow with PKCE, with EHOS the provider through
attesto inside the governance plane, applications the relying party through oidcc, and the
credential behind a session renewed by a rotated refresh token**. It is the only option that lets
an application in any language sign people in with a library it already has, keeps EHOS's people
and bindings the only ones, and leaves the request path as it is. Options 2 and 3 for the flow both turn out to need option 1 underneath:
token exchange needs a browser leg, and an ingress proxy is itself an OpenID Connect client. Option
3 stays available later as a way to deploy the client for an application that wants no code, not as
a second protocol.

**What EHOS becomes.** An OpenID Connect provider whose clients are exactly the applications it
deploys, one client per application × environment. It is still not a provider for third parties,
for applications EHOS does not deploy, or for single sign-on to the company's other software.

- **The client.** Its `client_id` is the credential's audience, `<application>/<environment>`. It
  exists while a deployment of that application runs in that environment, and is never registered
  by hand or dynamically. It is confidential: its secret is generated by EHOS and given to the
  workload at start by the operator, as its database role is
  ([D-56](0056-what-a-workload-is-given-at-start.md)).
- **Where a sign-in returns.** Exactly one redirect URI, `https://<address EHOS assigned>/auth/ehos/callback`,
  derived from the address of [D-55](0055-operator-realises-environments-and-deployments.md) and
  compared as an exact string. A request naming any other is refused without redirecting.
- **The flow.** Authorization code only, PKCE with `S256` required, `state` and `nonce` required.
  No implicit flow, no password grant ([RFC 9700](https://www.rfc-editor.org/rfc/rfc9700)). The
  one scope is `openid`. There is no consent screen: the company's own application asks, and what it
  may do is the person's role bindings, which an administrator already decided.
- **Who may sign in.** A person EHOS knows, not disabled, with at least one role bound in that
  application × environment. Anyone else is refused at the authorization endpoint with a page
  saying so, and the refusal is recorded as a refused credential is
  ([FM-16](../TESTING.md#authority), [D-39](0039-audit-record-of-platform-decisions.md)).
  Signing in to an application signs the person in to EHOS, with the sign-in `phx.gen.auth`
  already gives the console ([D-35](0035-people-join-by-invitation.md)); a person with no platform
  role sees nothing there they could not before.
- **What the token endpoint returns.**
  - the **access token** is the credential of [D-33](0033-credential-format-and-keys.md) and
    [D-40](0040-queries-in-the-contract-with-scope.md), unchanged: same key, same claims, ten
    minutes. `eh_os_contract_auth` verifies it as it does today;
  - an **ID token** for the application's session, with `aud` the `client_id`, signed with the same
    key;
  - a **refresh token**, opaque, held by the application's server and never by the browser.
- **Renewal.** Each use of a refresh token is a credential issuance and is decided again from the
  bindings in force, as `Ehos.Credentials.issue/2` decides one today. It returns a new credential
  and a new refresh token, and the old one stops working. A refresh token used twice revokes every
  token of that sign-in ([RFC 9700 §4.14](https://www.rfc-editor.org/rfc/rfc9700#section-4.14)).
  A removed last binding or a disabled person refuses the renewal, so the session ends within ten
  minutes. A sign-in lives at most a fixed time from when the person signed in, whatever the
  renewals; the number is set in the stage's plan and recorded here when agreed.
- **Signing out.** RP-initiated logout ends the EHOS session and revokes the refresh tokens of
  every application that session signed in to. Signing out of one application therefore signs the
  person out of every application on that browser; that is what one sign-in means. Back-channel
  logout to the other applications is deferred: they cannot renew, so their sessions end within
  ten minutes.
- **Discovery.** EHOS publishes `/.well-known/openid-configuration`. Whether D-44's
  `ehos-issuer` document stays beside it or becomes members of it is for D-44, which is proposed,
  to decide again in the light of this record.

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
   against EHOS, in CI;
4. only what this record lists is reachable: no dynamic registration, implicit, hybrid, CIBA, PAR,
   device flow or verifiable-credential endpoints mounted.

The version is pinned exactly and every upgrade is reviewed as EHOS's own code would be. If the
spike fails any of the four, the provider is Hydra (option 3) and this record is amended before
code depends on it.

**ID tokens are signed with Ed25519, not RS256.** OpenID Connect Discovery requires a provider to
list RS256 among its ID token algorithms. EHOS has one key, Ed25519
([D-33](0033-credential-format-and-keys.md)), and every relying party in v1 is
`eh_os_contract_auth`, whose library verifies Ed25519. EHOS therefore deviates from that one
requirement, and adds an RS256 key only when a relying party outside the BEAM needs one.

**What applications get.** A second Plug in `eh_os_contract_auth`, for a browser session rather
than a bearer token, built on oidcc and `oidcc_plug` (at least 3.9.0 and 0.5.1, which fix
CVE-2026-75759, CVE-2026-66883 and CVE-2026-66884). `oidcc_plug` signs the browser in and handles
the callback; renewal is not in it, so the Plug calls `Oidcc.refresh_token/5` itself. It keeps the
refresh token in the application's session store, renews the credential before it expires and
hands the engine the same verified credential the bearer Plug does. The engine does not change.
oidcc is also what EHOS uses when it becomes a relying party of a client's own identity provider.

**Not decided here.**

- **People who are not console people.** Whether a patient or a client's customer is a principal in
  EHOS at all, with self-registration and thousands per application, or an actor the application
  holds inside its own authority, is end-user delegation from another direction
  ([G-3](../ADR.md#g-3), [D-07](../ADR.md#d-07)'s "delegated end user"). It needs its own
  record, asked for in [issue 100](https://github.com/EmpoweredHouse/eh-os/issues/100). Until it
  has one, an application's own end users stay the application's.
- **A frontend that serves several applications** for one signed-in person
  ([D-22](../ADR.md#d-22)). One sign-in already reaches all of them. A frontend holding one
  credential per application it calls is possible with this record, and whether it should is G-3's.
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
- Good, because the protocol is the standard one, so a frontend that is not Elixir, an ingress
  proxy, or EHOS's own upstream provider later all fit without a second design.
- Bad, because EHOS now owns a larger security-sensitive surface: redirect handling, codes, PKCE,
  refresh rotation, logout. Mitigated by a library that implements the protocol, a client set
  EHOS derives rather than accepts, exact redirect matching, the conformance suite in CI, and the
  tests below.
- Bad, because the provider library is young and has one author, so its maintenance is a risk EHOS
  carries. Mitigated by the gate above, an exact pin, Hydra as the named way out, and keeping EHOS's
  code on attesto's behaviours rather than its generated controllers, so a change of library
  replaces endpoints, not the model.
- Bad, because a signed-in session now depends on EHOS every ten minutes. While EHOS is down,
  requests already holding a credential are decided, and a session whose credential expires cannot
  be renewed: its person is signed out of the application until EHOS returns, and nobody new can
  sign in. [§6.4](../ARCHITECTURE.md#64-when-something-breaks) says EHOS is not on the path of a
  call; it is now on the path of a session every ten minutes, and §6.4 says so when this record is
  accepted. A longer credential would loosen it at the cost of FM-20, and is not chosen.
- Bad, because one sign-in now opens every application, so a stolen EHOS session is worth more.
  Mitigated by the bounded sign-in, by sign-out ending all of them, and later by MFA.
- Bad, because password reset and account recovery become something every application's users
  meet, not only console users. They are `phx.gen.auth`'s, as before, until an upstream provider
  takes them over.
- Neutral: D-24's exclusion of "a general OpenID Connect provider for third parties" still holds;
  what changes is that EHOS is a provider at all.

### Confirmation

Tests the stage must have, each in the suite and listed in its evidence:

- a person with no role in an application × environment is refused at the authorization endpoint,
  and the refusal is recorded ([FM-16](../TESTING.md#authority), [FM-21](../TESTING.md#authority));
- a redirect URI other than the derived one, a missing or wrong PKCE verifier, a reused
  authorization code, and a client that is not a deployed application × environment are each
  refused;
- a binding removed, or a person disabled, while a session lives: the next renewal is refused and
  the application stops accepting the person within ten minutes ([FM-20](../TESTING.md#authority));
- a refresh token used twice revokes the sign-in;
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
  against [§6.4](../ARCHITECTURE.md#64-when-something-breaks); and oauth2-proxy beside the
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
- Good, because the OpenID Foundation lists attesto 1.0.0 as certified for the Basic OP,
  RP-Initiated Logout OP and Back-Channel Logout OP profiles, as the research found it; to be
  checked again before this record is accepted.
- Bad, because it is young and narrowly held: first release 30 May 2026, 57 releases and three
  major versions since, nearly every commit by one author. Its surface (OpenID for Verifiable
  Credentials, CIBA, FAPI) is far wider than what EHOS uses. This is what the gate is for.

#### boruta inside the governance plane

- Good, because it is older (certified Basic OP for 2.1.0 in 2022), on Ecto, with users through a
  `ResourceOwners` behaviour, and about 560 000 downloads.
- Bad, because its stable line, 2.3.8, signs ID tokens with RS* and HS* only; Ed25519 is only on
  the 3.0 betas, the last of them from July 2025.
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
