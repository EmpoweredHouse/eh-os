---
status: proposed
date: 2026-12-20
decision-makers: []
consulted: [D-20, D-24, D-31, D-35, D-47, D-64, D-125, D-212, D-247, "oidcc 3.9.2"]
---

# D-252 · The first Enterprise feature is sign-in through the company's identity provider over OpenID Connect, for people EHOS already invited, set in the chart

## In short

A company keeps its people in one directory, such as Microsoft Entra ID. It wants them to sign
in to each tool with that account. Today a person signs in to EHOS with a link
that EHOS mails, or a password. Under this decision, an Enterprise license lets an installation
sign people in through the company's directory, and through EHOS to each application. Only people
that EHOS invited can sign in. The administrator sets the directory when they install EHOS, and can
make it the only way in. If the license ends, nobody loses
access: the directory set at that time keeps working. Only a change to another directory waits for
a new license.

## Context and problem statement

[D-24](0024-identity-issued-by-ehos.md) makes EHOS the issuer of every person's identity, and
leaves out "federation to a client's identity provider, SSO/SAML (Enterprise,
[D-20](../ADR.md#d-20))", to be recorded when it is built. A person joins only by invitation
([D-35](0035-people-join-by-invitation.md)), and signs in to the console with what `phx.gen.auth`
generated: a magic link EHOS mails, or an optional password. Applications sign people in through
EHOS with OpenID Connect ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)),
and `ehosctl login` goes through the console's sign-in page.

[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
gives the founders' direction for the line in sign-in: Community keeps EHOS's own accounts and
sign-in to applications through EHOS; Enterprise adds "sign-in through the company's identity
provider (SSO with SAML or OIDC), people and groups provisioned from it (SCIM)". It asks each
Enterprise feature for a record that names the feature, says where the line runs and says how it
lapses: it keeps what narrows and protects access, and stops what widens access or adds something
new. [D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)
gives every feature the same check (`Ehos.Licensing.require/1`), the same off state and the same
warnings; [the plan that builds it](../plans/enterprise-features-off.md) leaves the first real
feature to its own record. This is that record.

What the installation already has: the governance plane reaches the internet only through the
egress proxy, which admits hosts by name and reaches public addresses only
([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md));
a session lasts 14 days (`Ehos.Accounts.PersonToken`); a person who manages people can disable a
person and sign their terminals out. Nothing in EHOS today talks to a company's identity provider.

## Decision drivers

- Nobody is locked out: not by a license that lapses, not by an identity provider that is down.
- The identity provider authenticates; it does not decide who is in EHOS. Who is a person, and
  what they may do, stays EHOS's (D-24, D-31).
- A compromised governance plane, or a person with a console role, cannot point the installation's
  sign-in at a provider of their own.
- A lapse never weakens a control that already holds (D-212).
- A standard, certified client library, not one written here.
- Cheap first: the protocol every common provider speaks, one provider for each installation.

## Considered options

1. **An OpenID Connect relying party inside the governance plane, with oidcc, set in the chart**
2. **An identity broker in the installation** (Keycloak or Dex), federating any provider, SAML
   too, with EHOS its relying party
3. **Authentication at the ingress** (oauth2-proxy or the ingress controller's own), in front of
   the console
4. **The same relying party, set in the console and EHOS's API**

And, within option 1, who may sign in: **people EHOS invited** or **anyone the provider knows,
made a person on first sign-in** (just-in-time).

## Decision outcome

Chosen option: **1, for people EHOS invited**, because it is the only one that keeps EHOS's people
the only people, puts no second identity system in the installation, and keeps the choice of
provider out of reach of the governance plane at run time. SAML and provisioning (SCIM) are not in
this record: each gets a record of its own when it is built.

### The feature

The list of features gains `sso`. A license that names it turns on sign-in through the company's
identity provider. A later record for SAML may add that protocol under the same name, since a
company buys single sign-on, not a protocol.

### What the chart sets

The administrator of the platform sets the provider when they install or upgrade, under
`governance.signIn.oidc`:

- `issuer`: the provider's issuer URL, one organization's (an Entra ID tenant's, not `common`);
  EHOS reads the rest from its discovery document.
- `clientId`, and `clientSecret` as a Kubernetes Secret's name and key.
- `displayName`: the button's words, such as "Sign in with Example Company".
- `hosts`: the hosts the governance plane calls beside the issuer's, such as a token or key
  endpoint on another host. The chart adds them and the issuer's host to the egress proxy's
  allowed hosts, as it adds the license server's.
- `cidrs` and `ca`: for a provider at a private address, its addresses, which the chart admits
  for the egress proxy alone, and the certificate of a private authority.
- `required`: makes the provider the only way in (below). Default `false`.
- `reauthenticateHours`: how long a session that began at the provider lasts. Default 12.

The console and EHOS's API offer no way to set or change the provider. The redirect URI is the
console's own, `https://<console host>/sign-in/oidc/callback`.

### How a person signs in

1. The sign-in page shows the provider's button while the feature is on and the provider is set.
2. EHOS sends the browser to the provider with the authorization code flow, PKCE, a state and a
   nonce, asking for `openid email profile`.
3. On the way back, oidcc exchanges the code with the client secret through the egress proxy, over
   an HTTP adapter on Req that EHOS writes (oidcc 3.9's `http_adapter`), and checks the ID token:
   issuer, audience, expiry, nonce and signature against the provider's keys.
4. EHOS finds the person by the pair of issuer and subject. With no pair, it links one on the
   first sign-in when the token's email equals the email of a person who is invited or joined, not
   disabled and not linked yet, and either the token says `email_verified: true` or the person
   proved the mailbox in the same flow: they came from their invitation's link, or from a link the
   sign-in page mails them. An installation that sends no mail links only on `email_verified: true`.
5. After the link, only the pair counts: a changed email at the provider moves nothing. A person
   who is disabled in EHOS is refused, as with every way in.
6. With no person to link, the provider's account gets nothing: no person is made, and the page
   says to ask an administrator for an invitation.

The session lasts `reauthenticateHours`, then the person goes through the provider again, so a
person disabled at the provider is out of EHOS within that time. Every sign-in, link and refusal is
recorded, as other sign-ins are.

### Through EHOS to the applications and `ehosctl`

Applications and `ehosctl login` sign in through the console's sign-in page (D-64), so they use
the provider with no change of their own. Neither gains an action: setting the provider is the
chart's, so `ehosctl` and the API need no new route, and the feature's state shows where D-247
shows every feature's.

### The provider as the only way in

With `required: true`, the magic link and the password sign nobody in, except a person bound at
the whole platform to a role that holds `ehos.people.manage`: they keep the magic link as the way
back when the provider is down, and each such sign-in is recorded and mailed to the other such
people. An invitation's link, and the link the page mails, then prove the mailbox and lead on to
the provider instead of signing in. The release command that prints a sign-in link
(`Ehos.Release.invite`) stays, for whoever can run commands in the governance pod. This amends
D-35, under which every flow `phx.gen.auth` generated stays.

### When the feature is off, and when it lapses

- **Never licensed** (`not_licensed`): the chart's provider is not used, the button does not show,
  `required` does not apply, and the governance plane logs at start that the provider is set but
  the feature is off. The License page shows it as D-247 says.
- **Lapsed**: the provider in force when the feature lapsed keeps working, for everyone: sign-in,
  linking an invited person on their first sign-in, and `required`. It is access the feature
  granted and a restriction it configured, which D-212 keeps. The installation records the issuer
  and client ID in force each time a node uses the provider while the feature is on, so it knows
  which one that is. A rotated client secret or a new certificate authority is allowed: it
  protects. Another issuer is a new provider, which `require/1` refuses as `enterprise_required`
  with the state `lapsed`; while the chart names it, no provider is in use and `required` does not
  apply, so the magic link returns, which is recorded and shown in the console's banner.
  Removing the provider is allowed.
- **A license bought ahead** (`starts_later`): as never licensed for a provider the installation
  never used, and as lapsed for the one in force before.

### Consequences

- Good, because a company signs in to EHOS and to every application EHOS deploys with the account
  it already manages, with its own multi-factor rules.
- Good, because EHOS's people stay the only people: an account at the provider gets nothing
  without an invitation, and a role comes only from a role binding.
- Good, because the provider comes from the chart, so neither a console role nor code that runs
  in the governance plane can send sign-in to a provider of its own; it takes the cluster's
  administrator.
- Good, because no lapse locks anyone out: the provider in force keeps working.
- Bad, because a lapsed installation keeps single sign-on with its provider for as long as it
  likes. What the lapse takes away is a change of provider, and every Enterprise feature that
  comes later. D-212's rule for a lapse makes it so, and this record does not bend it.
- Bad, because a person disabled at the provider keeps their EHOS session for up to
  `reauthenticateHours`, and EHOS learns nothing of the provider's groups. SCIM, a later record,
  closes both; until then, a person who manages people disables them in EHOS too.
- Bad, because the first link trusts the provider's email, when it does not say it verified it,
  only after a mailbox proof; a person whose provider leaves `email_verified` out (Entra ID does)
  and whose installation sends no mail cannot link, and is told so.
- Bad, because `required` leaves a magic link for administrators of the whole platform. That is
  the way back when the provider fails, and the reason each use is recorded and mailed.
- Bad, because a provider whose endpoints are on hosts other than the issuer's needs them listed
  in `hosts`; EHOS refuses to use a discovered endpoint whose host the proxy does not admit, and
  says which.
- Neutral: one provider for each installation. A second is a later decision, if a company needs
  one.

### Confirmation

What the build must write:

- `test/ehos/sign_in/oidc_test.exs`: a provider stubbed with Hammox behind the HTTP adapter; the
  flow refuses a wrong state, nonce, issuer, audience and signature; it links only an invited or
  joined person who is not disabled and not linked, on `email_verified: true` or a mailbox proof,
  and never on an email alone; after the link, a changed email moves nothing; with no person, it
  makes none.
- The feature's states, through `require/1`'s example feature replaced by `sso`: not licensed, the
  button is absent and `required` does not apply; lapsed, the provider in force keeps working and
  another issuer is refused as `enterprise_required`.
- `required: true`: the magic link and the password are refused, except for a person bound at the
  whole platform to a role that holds `ehos.people.manage`, and that sign-in is recorded and
  mailed.
- A session that began at the provider ends after `reauthenticateHours`.
- The chart's tests: the issuer's host and `hosts` among the egress proxy's allowed hosts, `cidrs`
  in the proxy's rule only while set, and no route of the console or the API that sets the
  provider.
- A run against a real provider in CI, such as a Keycloak the job starts, before the
  feature is released.

## Pros and cons of the options

### 1. A relying party inside the governance plane, with oidcc, set in the chart

- Good, because oidcc is the Erlang Ecosystem Foundation's OpenID Connect client, certified by the
  OpenID Foundation, and its HTTP layer can be replaced, so its calls go through the egress proxy.
- Good, because the session stays EHOS's, so `ehosctl`, the applications and every check that
  reads a person work unchanged.
- Bad, because the governance plane gains a client of an outside system, and an endpoint that a
  browser reaches with what the provider sends.
- Bad, because SAML needs another library later.

### 2. An identity broker in the installation

- Good, because one component speaks OpenID Connect and SAML to any provider.
- Bad, because it is a second identity system with its own users and roles, which D-24 turned
  down for Zitadel and Keycloak, to install, upgrade and secure in every installation.
- Bad, because its own administrators could then decide who is a person.

### 3. Authentication at the ingress

- Good, because nothing in the governance plane changes.
- Bad, because the proxy's identity is not EHOS's session: `ehosctl login`, D-64's sign-in to
  applications and the people directory would each need it carried through.
- Bad, because the ingress controller is shared with the applications, and a mistake there exposes
  them too.

### 4. The same relying party, set in the console and EHOS's API

- Good, because an administrator changes the provider without an upgrade, and `ehosctl` could do
  it too.
- Bad, because whoever holds that capability, or runs code in the governance plane, could send
  every sign-in to a provider of their own and become anyone who links.
- Bad, because the egress proxy would have to admit hosts that change at run time, against D-125.

### Just-in-time people, within option 1

- Good, because a company adds nobody by hand.
- Bad, because every account at the provider becomes a person, who sees the people directory's
  emails where a binding lets them, and the feature then widens access, so a lapse would have to
  stop it while people depend on it.
- Bad, because SCIM does it better, with groups and removal, and is its own record.

## More information

No issue: decided with the user in the session that wrote it, from the founders' direction in
D-212. The red team's report is linked here once it has run.

Revisit when a company needs a second provider, SAML or provisioning, or when the egress proxy
admits hosts by another rule.
