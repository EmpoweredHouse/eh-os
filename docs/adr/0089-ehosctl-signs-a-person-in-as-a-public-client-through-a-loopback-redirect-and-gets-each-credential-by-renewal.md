---
status: accepted
date: 2026-10-09
decision-makers: [Emil]
consulted: []
---

# D-89 · `ehosctl` signs a person in as a public client of EHOS's provider, through a loopback redirect, and gets each credential by a renewal that names its audience

*Amended by [D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md) (accepted, 22 December 2026, not built yet):* where a person has a
second factor, `ehosctl login` needs it after the password. A passkey used on EHOS's page for that
request counts as the password and the second factor together. A mailed link still does not count.

Extends [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md): EHOS's provider gains
one client that is not a workload, the terminal. Amends
[D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)'s
sign-in limits for that one client.

## Context and problem statement

Stage 7 gives `ehosctl` `login`, and every governed command after it
([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md))
calls EHOS's API or an application with a credential ([D-33](0033-credential-format-and-keys.md)):
ten minutes, one audience, either EHOS's API (`ehos`) or one application in one environment.
Today a person gets one only from the console's Credentials page, by hand, and asks again when it
expires. A terminal that runs thirty commands an hour cannot work that way.

EHOS already signs people in: its OpenID Connect provider (D-64) serves the pages of the workloads
it deploys, with the authorization code flow, PKCE and a rotated refresh token, and each renewal is a
credential issuance for the one application it names, decided again from the bindings in force. Its
clients are exactly those workloads: each proves itself with a key the operator generated
(`private_key_jwt`), returns to one exact address, and may get credentials only for a granted set of
applications whose side agreed ([D-70](0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)).
A binary on a laptop has none of that: it cannot keep a secret, it has no address of its own, and it
acts for the person directly rather than through pages someone else deployed.

ARCHITECTURE.md ("Who is calling") fixes two things already: identity comes from signing in, never
from a flag, and machines never sign in.

## Decision drivers

1. **No new kind of secret.** Whatever reaches the terminal is the same credential as everywhere
   else, issued and refused by the same decision, and recorded (D-33, [FM-16](../TESTING.md#authority)).
2. **No more reach than the console.** The terminal gets a credential exactly where the Credentials
   page would give one (P-4).
3. **The standards for a native application** ([RFC 8252](https://www.rfc-editor.org/rfc/rfc8252),
   [RFC 9700](https://www.rfc-editor.org/rfc/rfc9700)): the system browser, PKCE, no password typed
   into the tool.
4. **As little new surface on the provider as possible.** It is security-critical and passes the
   OpenID Foundation's conformance suite
   ([D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)).
5. Typing a password about once a week, not every day: a terminal is used all week, and a sign-in
   that ends every evening is one people work around.

## Considered options

1. **A public client with the authorization code flow, PKCE and a loopback redirect**, renewing by
   refresh token, one audience per renewal.
2. **The device authorization grant** ([RFC 8628](https://www.rfc-editor.org/rfc/rfc8628)): the
   terminal shows a code, the person enters it in any browser.
3. **Personal access tokens** made in the console, long-lived, pasted into the terminal.
4. **The Credentials page as it is**: the person copies a ten-minute credential into the terminal.
5. **The password grant**: `ehosctl` asks for the email and password and sends them.

## Decision outcome

Chosen option: **"A public client with a loopback redirect"**, because it reuses D-64's flow, PKCE
and renewal as they are, needs the browser the person already signs in with, and puts nothing in the
terminal that the provider does not already issue (drivers 1, 3, 4).

- **The client.** One per installation, `client_id` `ehosctl`, built into EHOS rather than registered.
  It is public: token endpoint authentication `none` (RFC 8252 §8.4), and PKCE with `S256` is what
  binds the code to the terminal that asked for it, as D-66 already requires of every client.
  `state` and `nonce` are required as for any client (D-71). Its credentials carry
  `client_id: ehosctl` (D-64), so a record and an application can tell a call from the terminal
  from one through pages.
- **The redirect.** `http://127.0.0.1:<port>/callback` and `http://[::1]:<port>/callback`, the port
  whatever the terminal could open, compared exactly except for the port (RFC 8252 §7.3). `localhost`
  is not accepted (§8.3). Plain HTTP is safe here because the address never leaves the machine;
  the code alone is useless without the PKCE verifier the terminal kept.
- **Who may sign in.** Any person EHOS knows and has not disabled, a role bound or not: the
  terminal's first credential is for EHOS's API, which grants a person exactly what their bindings
  do there, possibly nothing, and `ehosctl roles` must work for someone who has none yet. A disabled
  person is refused at the authorization endpoint and recorded, as D-64 refuses one.
- **The audiences.** Every audience the Credentials page offers that person: EHOS's API, named by
  EHOS's issuer as `resource`, and every application × environment where a role is bound to them,
  named by its address (RFC 8707, as D-64 names them). There is no granted set and no agreement:
  D-70's agreement protects an application from another application's pages acting as its users,
  and here the person acts directly, as on the Credentials page. An audience where no role grants
  anything is refused at renewal and recorded (FM-16).
- **One credential per renewal.** The code exchange returns a credential for EHOS's API, a refresh
  token and an ID token. Each later credential, for EHOS's API or an application, is a renewal that
  names its `resource`, returning one credential and a new refresh token, decided again from the
  bindings in force (D-64, unchanged). The terminal keeps each credential until it expires and asks
  for the next only when a command needs it, never in the background (D-64's "on demand only").
- **Renewals do not race.** A refresh token used twice revokes the whole sign-in (RFC 9700 §4.14),
  and two commands in two shells would do exactly that. `ehosctl` holds a lock on its stored token
  for the length of a renewal; how it does so is ehos-tools' record.
- **How long it lives** (the user's choice, 9 October 2026). The terminal's sign-in has limits of
  its own, which amend D-66's twelve hours for this client alone:
  - **a fresh password at every `ehosctl login`**: the authorization request carries `max_age=0`, so
    EHOS asks for the password even when the browser is signed in, and the limits run from that
    moment, not from an older browser session;
  - **seven days absolute** from that sign-in;
  - **three days idle**: a sign-in no command renewed for three days ends, so a laptop left in a
    drawer signs itself out, and a weekend does not;
  - **renewal decides again**, as D-64 says: each ten-minute credential is decided from the bindings
    in force, so a removed role binding or a disabled person stops the terminal within ten minutes,
    whatever is left of the seven days.

  `ehosctl whoami` says until when.
- **Where the token is kept** (the user's choice, 9 October 2026): in the system's keychain where
  there is one (macOS Keychain, the Secret Service on Linux), otherwise in a file readable by the
  person alone, with a warning that says so. Never on a process's command line, never printed:
  `ehosctl credential` prints a credential, ten minutes long, and never the refresh token. How, and
  the cached credentials and the lock beside it, are ehos-tools' `T-xx`.
- **Signing out, and the terminal apart from the browser.** A terminal's sign-in is its own: signing
  out of the console or of an application's pages does not end it, and `ehosctl logout` does not
  sign the browser out. This departs from D-64's "one sign-in" for this client only, since a
  seven-day sign-in tied to a browser session would end whenever the browser does. It ends by:
  - `ehosctl logout`, through a revocation endpoint ([RFC 7009](https://www.rfc-editor.org/rfc/rfc7009))
    that accepts the `ehosctl` client's refresh tokens and nothing else;
  - **the console's list of signed-in terminals** (the user's choice, 9 October 2026): each person
    sees their terminals' sign-ins, with when each was signed in and last renewed, and revokes any of
    them, a lost laptop's for one; someone holding `ehos.people.manage` can revoke a person's, as
    they can disable the person. Each revocation is recorded;
  - its limits, a refresh token used twice, or the person disabled.
- **Discovery.** `/.well-known/openid-configuration` lists `none` among the token endpoint's
  authentication methods and gains `revocation_endpoint`, since the provider now offers both
  ([D-44](0044-issuer-publishes-credential-metadata.md) expected this). Nothing else becomes
  reachable: no registration, no device flow.
- **The Credentials page stays**, for a credential pasted into another tool.
- **Machines still never sign in.** A pipeline uses Stage 8's deployment identity, not `ehosctl
  login`.

### Consequences

- Good, because the terminal holds nothing the provider does not already issue, and every
  credential it gets is decided and recorded as the console's are.
- Good, because the person types their password only into EHOS's own page, in their own browser.
- Bad, because a public client is a second way to start a sign-in with nothing proving which
  program asked. Mitigation: the code is bound to the PKCE verifier, the redirect never leaves the
  machine, and what a stolen code would give is what the person could already get on the
  Credentials page.
- Bad, because a refresh token now lives seven days on a laptop, where a browser's lives twelve
  hours. Mitigation: the keychain by default, three days idle, every renewal decided again, reuse of a
  token ending the sign-in, and a revocation anyone can make from the console.
- Bad, because `login` needs a browser on the same machine. Over SSH, the person forwards the port
  or signs in locally; the device flow is weighed again when someone needs it (below).
- Bad, because the provider changes: a client kind, loopback matching, a revocation endpoint.
  Mitigation: each with its tests, and the conformance gate runs again before the change merges.
- Neutral: an application cannot tell a person's call from the terminal from their call from its
  own pages except by `client_id`, which is what D-64 added the claim for.

### Confirmation

- A test signs a person in as `ehosctl` through `http://127.0.0.1:<port>/callback` with PKCE, gets a
  credential for EHOS's API, renews it for an application where a role is bound, and is refused,
  recorded as FM-16, where none is.
- Tests refuse: a redirect to `localhost`, to a non-loopback address, or with another path; a code
  exchange without the PKCE verifier; a public client at `client_credentials`; and a workload
  client's token at the revocation endpoint.
- A test uses one refresh token twice and the sign-in ends (RFC 9700 §4.14).
- Tests end a terminal's sign-in at seven days, and after three days unrenewed; one signs the
  console out and the terminal still renews; one revokes a terminal from the console's list, and the
  next renewal is refused and the revocation recorded.
- The OpenID Foundation's conformance gate (D-66) passes over the changed provider.

## Pros and cons of the options

### A public client with a loopback redirect

- Good, because it is D-64's flow with one more client, and the standard for native applications
  (RFC 8252, used by `gcloud auth login` and `gh auth login`'s browser mode).
- Bad, because it needs a browser on the same machine.

### The device authorization grant

- Good, because it works from any terminal, SSH included.
- Bad, because a code the person types elsewhere is the classic phishing path: someone else's
  terminal can show it (RFC 8628 §5.4), and the person cannot tell which terminal they are signing
  in.
- Bad, because it is two new endpoints and a polling loop on a provider that offers neither.

### Personal access tokens

- Good, because they need no browser at all.
- Bad, because they are a long-lived bearer secret, against D-33's ten minutes, which would live in
  shell histories and dotfiles, need their own revocation and expiry, and carry roles as they were
  when the token was made unless decided again on every use, which is what renewal already does.

### The Credentials page as it is

- Good, because it exists.
- Bad, because a person would paste a credential every ten minutes, or keep one per application.

### The password grant

- Bad, because RFC 9700 §2.4 forbids it: the tool would see the password, and nothing could ever
  ask for a second factor.

## More information

Decided under [#319](https://github.com/EmpoweredHouse/eh-os/issues/319), Stage 7's step 3, and accepted
by the user on 9 October 2026.

- Revisit the device flow when a person needs `ehosctl` where no browser can reach it, with its
  phishing mitigations (showing the terminal's host name, a short code lifetime) in the record that
  adds it.
- The terminal names an application by its address, which step 5's API returns with the
  applications a person holds a role in.
