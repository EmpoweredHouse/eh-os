---
status: accepted
date: 2026-09-27
decision-makers: [Emil]
consulted: [eh_os_contract_auth as merged, RFC 8414, RFC 7517, RFC 8615]
---

# D-44 · EHOS publishes an issuer document naming its keys and the longest credential it issues, and applications bound a credential's lifetime by what it says

Extends [D-33](0033-credential-format-and-keys.md) and [D-34](0034-verifier-in-ehos-contract.md),
as amended by [D-43](0043-verifier-as-built-authorizes-in-the-engine.md).

*Bears on it: [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) (accepted, 1
October 2026)* makes EHOS an OpenID Connect provider, which removes one of the reasons given here
against RFC 8414's document. `ehos-issuer` stays as decided here, beside
`/.well-known/openid-configuration`, with `issuer` and `jwks_uri` identical in both.

## Context and problem statement

Some parameters must be agreed by EHOS, which issues credentials, and by every application, which
verifies them. Today each side holds them as constants of its own:

- **the longest credential.** EHOS issues credentials for ten minutes
  (`Ehos.Credentials.lifetime_seconds/0`, D-33). `eh_os_contract_auth` refuses, as
  `:bad_signature`, a credential whose `exp` is more than fifteen minutes away: EHOS's ten, plus
  five for clocks that disagree. A leaked signing key therefore cannot mint a credential that lives
  for a year. The bound is right, and it is a constant in the package, which `ehos-contract`'s own
  plan lists as a default still waiting for the user's confirmation;
- **where the keys are.** The package fetches `<issuer>/.well-known/jwks.json` unless the
  application configures `jwks_url`.

The first is a real coupling. If EHOS ever issues credentials for longer than fifteen minutes, for
agents ([D-23](../ADR.md#d-23), [G-2](../ADR.md#g-2)) for instance, every application refuses every
one of them. Nothing on either side says why: the refusal is `:bad_signature`, and EHOS has no way
to know which bound an application holds.

The bound cannot come from the credential itself. `exp` is exactly what a leaked key would forge,
and so is any claim beside it. It has to come from EHOS over a channel that a signing key does not
control. The keys already come over such a channel: the JWKS is trusted because it arrived over
HTTPS from the configured issuer, and the issuer's TLS certificate is the trust anchor the package
names. Anything published there is as trustworthy as the keys, and no more.

Other limits in the package look like agreements and are not:

- a header with `crit` is refused;
- the key set is fetched over `https` only, or `http` for `localhost`;
- no redirect is followed;
- a body over 64 KB, or more than 16 keys, is a failed fetch.

EHOS satisfies all of them today.

## Decision drivers

1. A change on EHOS's side never silently breaks an application. It is either followed by
   applications or refused where someone can see it.
2. No new trust anchor. Whatever the application learns, it learns from the issuer's URL under the
   same TLS certificate as its keys.
3. A leaked signing key gains nothing. The bound comes from a channel that key does not control.
4. The application still decides alone while EHOS is down
   ([§6.4](../architecture/ARCHITECTURE-legacy.md#64-when-something-breaks), [FM-19](../TESTING.md#authority)). What it
   learned last stays in force.
5. Standard formats where one fits, and no claim to be something EHOS is not.

## Considered options

For whether to publish at all:

1. **Publish an issuer document** that the application fetches with the keys.
2. **Keep constants on both sides, pinned by a test.** EHOS's suite asserts that its lifetime is
   within the package's bound, and a change to either is a coordinated release.

For the document's shape, if it is published:

1. **(a) RFC 8414 Authorization Server Metadata** at `/.well-known/oauth-authorization-server`,
   using its field names, with the lifetime as an extension member.
2. **(b) A document in EHOS's own versioned schema**, `ehos.issuer/v1`, in the style of
   `ehos.manifest/v1` ([D-32](0032-application-manifest.md), [D-38](0038-manifest-schema-and-digest.md)),
   borrowing RFC 8414's names where they mean the same thing.
3. **(c) Extension members in the JWKS document.** [RFC 7517 §5](https://www.rfc-editor.org/rfc/rfc7517#section-5)
   allows members a JWK Set does not define, and says an implementation that does not understand
   them ignores them.

## Decision outcome

Chosen: **publish an issuer document, in EHOS's own schema (b)**, because it is the only option
that lets EHOS change the lifetime without breaking an application it cannot see, and because EHOS
is not an OAuth authorization server and should not publish a document that says it is.

**The document.** `GET <issuer>/.well-known/ehos-issuer`, appended to the issuer as the JWKS path
is, served uncached like the JWKS:

```json
{
  "schema": "ehos.issuer/v1",
  "issuer": "https://ehos.example.com",
  "jwks_uri": "https://ehos.example.com/.well-known/jwks.json",
  "credential_signing_alg": "Ed25519",
  "credential_max_lifetime": 600
}
```

- `issuer` is exactly the `iss` EHOS writes. The application compares it with its configured
  issuer, as [RFC 8414 §3.3](https://www.rfc-editor.org/rfc/rfc8414#section-3.3) requires of its
  clients, and a mismatch is a failed fetch.
- `jwks_uri` is where the keys are. In v1 it must be on the issuer's origin, so the trust anchor
  stays one certificate. A document that names another origin is a failed fetch, and the
  application's `jwks_url` setting goes away.
- `credential_signing_alg` names the credential format. It is not a setting (below). A value the
  application does not know is a failed fetch, logged with the value, so a new format is refused
  where an operator can read why.
- `credential_max_lifetime` is the longest `exp - iat` EHOS will issue, in seconds. A positive
  integer.
- Unknown members are ignored. A member an older verifier must not ignore comes with
  `ehos.issuer/v2`, which such a verifier refuses as a failed fetch.

**What the application does with it.**

- It fetches the document and then the JWKS it names, on the same schedule as the keys
  ([D-34](0034-verifier-in-ehos-contract.md)): at start, every five minutes, and early on an unknown
  `kid`. The pair is one fetch. If either part fails, nothing changes.
- It keeps the last good document beside the last good key set, in the same table, and loads both
  at start.
- It refuses a credential whose `exp` is further away than `credential_max_lifetime` plus its own
  allowance for clock skew. Where the refusal is reported, it names this bound.
- A failed fetch keeps the last good copy, as for keys. An application that has never seen a
  document has never seen keys either, and refuses everything with `:no_keys`, as today.

**Changing the lifetime is choreographed like a rotation.** EHOS holds two values, the lifetime it
issues and the maximum it publishes, and refuses to start when the first exceeds the second.

- **To lengthen**, EHOS publishes the new maximum, waits one refresh interval (five minutes), and
  only then issues longer credentials. An application that missed the refresh refuses them, and
  says why.
- **To shorten**, EHOS issues shorter credentials first, and lowers the published maximum after one
  old lifetime, when no longer credential is outstanding.

The steps are manual in v1 and documented beside the key rotation in the chart's README, as
[D-33](0033-credential-format-and-keys.md)'s rotation is. Automating the waits is deferred with it.

**What stays constant, and why it is not a negotiated parameter.**

- The algorithm and the claim names are the credential format. A change to them is a new format,
  with a new schema version and a verifier that knows it, not a value an application follows at
  runtime. The document names the format so that a mismatch is visible, not so that it can change.
- Refusing `crit`, fetching over `https` only, following no redirect, and the limits of 64 KB and 16
  keys are the verifier's own defences. They protect the application from whoever answers for the
  URL, and nothing EHOS publishes should relax them.
- The allowance for clock skew is the application's, since it depends on the application's clock.
- The refresh interval of five minutes is a constant of the verifier that EHOS relies on, the other
  way round: the lengthening waits for it. If the package ever lengthens it, EHOS's wait grows with
  it.

**Refusing a change an application cannot follow, later.** The manifest an application submits can
name its generator (D-32's `engine`), so EHOS could refuse to raise the published maximum while an
application in force runs a verifier that does not read the document. That is not done now, for
three reasons:

- `engine` is optional in `ehos.manifest/v1`;
- `engine` names `eh_os_contract`, not `eh_os_contract_auth`, which is released separately;
- the version in force is what was submitted, not what runs. Stage 5, where deployments submit
  manifests, is where EHOS first knows what runs.

It is revisited in Stage 5, or earlier if EHOS lengthens the lifetime before then.

**Left open: a lifetime per kind of principal.** Once agents get credentials, they may need longer
ones than people. The document could publish one maximum per kind. Note that a per-kind bound only
constrains a leaked key if the verifier learns the kind from somewhere a leaked key cannot forge,
and a claim in the credential is not such a place. The verifier's bound against a leaked key is
therefore the largest of them, whatever the document says about each. That is not decided here.

**When it is built.** EHOS serves the document first, since an application that reads it needs an
EHOS that serves it. Nothing in Stage 4's closing test depends on it. The package reads it only
after this record is accepted, in `ehos-contract`'s own plan.

### Consequences

- Good, because EHOS can lengthen or shorten credentials without a release of every application,
  and an application that cannot follow refuses with a reason an operator can read.
- Good, because the application's configuration shrinks to the issuer and the audience, plus an
  internal certificate authority where there is one. `jwks_url` goes away.
- Good, because the trust anchor does not change. The document is exactly as trustworthy as the
  keys, and a leaked signing key cannot move the bound.
- Bad, because it is one more document EHOS serves and the package fetches, parses and stores,
  with one more way for a fetch to fail. Mitigated by making the pair one fetch with one outcome,
  so there is no state where keys are fresh and the bound is stale, or the other way round.
- Bad, because a package that reads the document needs an EHOS that serves it. With EHOS's side
  built first and no application in production, this costs an ordering, not a migration.
- Bad, because a new schema version stops old verifiers from refreshing their keys: they keep the
  last good set, and a rotation leaves them behind. EHOS must keep publishing v1 while it has
  applications on verifiers that read only v1. Knowing that is the Stage 5 check above.
- Bad, because the choreography is manual, and a lengthening done in one step makes applications
  refuse the longer credentials for up to five minutes. That fails closed, and it says why.
- Neutral: a path under `/.well-known` should be registered with IANA
  ([RFC 8615](https://www.rfc-editor.org/rfc/rfc8615)). `ehos-issuer` is not registered, as
  `jwks.json` is not. EHOS is deployed privately, and registration is revisited if EHOS is opened.

### Confirmation

- EHOS: a test that the document's `credential_max_lifetime` is at least the lifetime EHOS issues,
  that `issuer` equals the `iss` of an issued credential, and that `jwks_uri` serves the JWKS. A
  test that the server refuses to start when the issued lifetime exceeds the published maximum.
- In the package, once it reads the document: a credential beyond the published bound plus skew is
  refused; a failed or mismatched document keeps the last good pair; a first start without EHOS
  still refuses with `:no_keys`.
- The closing test of a stage that lengthens the lifetime, run through the choreography with EHOS
  stopped halfway: an application that saw the new maximum accepts the longer credential, and one
  that did not refuses it.

## Pros and cons of the options

### Publish an issuer document

- Good, because the bound follows EHOS without a release of every application.
- Bad, because it is built on both sides.

### Keep constants, pinned by a test

- Good, because there is nothing to build.
- Bad, because the test lives in EHOS and knows the package's number. An application on an older
  package holds an older number, and no test in EHOS sees it.
- Bad, because a lengthening needs every application released first, in an order nobody can check.

### (a) RFC 8414 metadata

- Good, because it is a standard, and generic tooling can read `issuer` and `jwks_uri`.
- Bad, because EHOS is not an OAuth authorization server. RFC 8414 requires
  `response_types_supported`, `authorization_endpoint` unless no grant type uses it, and
  `token_endpoint` unless only the implicit grant is supported. EHOS would publish empty or invented
  values, and a generic OAuth client that trusts the document would try flows EHOS does not offer.
- Bad, because the lifetime would be an extension member of a document whose member names have an
  IANA registry (RFC 8414 §7.1) that EHOS does not own.
- Neutral: if EHOS later offers an OAuth flow, for `ehosctl` in Stage 7 for instance, it publishes
  RFC 8414 metadata for that flow. The fields borrowed here keep their meaning, so the two documents
  agree.

### (b) EHOS's own schema

- Good, because it says only what is true, is versioned like the manifest, and fails closed on a
  version it does not know.
- Good, because it borrows `issuer` and `jwks_uri` from RFC 8414 with the same meaning.
- Bad, because nothing but `ehos-contract` will read it.

### (c) Members in the JWKS

- Good, because there is no second fetch: the bound arrives with the keys.
- Bad, because RFC 7517 says an implementation that does not understand the members ignores them.
  A bound that a conforming reader may ignore is not a bound.
- Bad, because the JWKS is the one document generic JOSE tooling reads, and it would carry EHOS's
  policy beside the keys.
- Bad, because `jwks_uri` cannot live in the document it locates, so a second document is still
  needed to drop `jwks_url`.

## More information

- [RFC 8414](https://www.rfc-editor.org/rfc/rfc8414), OAuth 2.0 Authorization Server Metadata: §2
  for its required members, §3 for the well-known path, §3.3 for the issuer comparison.
- [RFC 7517 §5](https://www.rfc-editor.org/rfc/rfc7517#section-5), additional members of a JWK Set.
- `EmpoweredHouse/eh-os-contract`, `main` at `6aacc53`: `packages/eh_os_contract_auth/README.md`,
  "The credential" and "How the key store behaves", for the constants this record moves.
- Revisit when agents get credentials (the open question above), in Stage 5 for the engine-version
  check, and when EHOS offers an OAuth flow.
