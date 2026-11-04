---
status: accepted
date: 2026-10-02
decision-makers: [Emil]
consulted: [eh-os#134, eh-os#135, eh-os-contract#78, oidcc 3.9.0, attesto 2.1.0, jose 1.11.12]
---

# D-68 · A workload that serves pages is given its client key as a JWK with a thumbprint `kid`, and the other applications' addresses as one variable, and it signs out to its root

*Amended by [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)
(accepted, 4 November 2026, not built yet):* for the mapping of the entry `PHX_HOST`
names, the client accepts the mapped domain's return and sign-out addresses beside the canonical
ones once the mapping is switched, the mapped ones alone once it is active, and none of them while
it is lost.

*Amended by [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) (accepted, 2 October 2026):* "a workload that serves pages" is one whose `ehos.yaml/v2` declares `sign_in`, and the
operator keys its client key on `spec.signIn`, not on a public entry `web`.

Amends [D-56](0056-what-a-workload-is-given-at-start.md), as already amended by
[D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md), and fixes three details D-64
leaves open. D-64 and D-56 stay in force for everything else.

## Context and problem statement

D-64 makes every workload that serves pages a client of EHOS's sign-in, and gives the browser
session to a Plug in `eh_os_contract_auth`, on `oidcc` (Stage 9's step 6,
[eh-os-contract#78](https://github.com/EmpoweredHouse/eh-os-contract/issues/78)). Three things the
Plug must send or read exactly are not fixed by any record. Each is an interface between EHOS and
every application, like the callback path `/auth/ehos/callback`. Changing one later means changing
every application. Step 6 found all three and filed them as
[#135](https://github.com/EmpoweredHouse/eh-os/issues/135) and
[#134](https://github.com/EmpoweredHouse/eh-os/issues/134):

1. **The format of the key file.** D-56, as amended by D-64, gives the workload
   `EHOS_CLIENT_KEY_FILE`, "the path of a private key the operator generated", and says nothing of
   its format. The Plug loads it with JOSE and hands it to `oidcc` as `client_jwks`. `oidcc` copies
   the key's `kid` into each client assertion's header (`oidcc_jwt_util:sign/4`, 3.9.0). It also
   refuses a key whose `use` is anything but `sig`. On EHOS's side,
   `Attesto.ClientAssertion.verify/5` narrows the client's keys by that `kid`
   (`Attesto.JWS.verification_candidates/2`, 2.1.0). An assertion whose header names a `kid` is
   checked only against a key with the same `kid`, so a key without one never verifies it. The
   private file and the public JWK the operator writes into the deployment's status must therefore
   agree.
2. **The exact post-logout address.** D-64 says a logout request's `post_logout_redirect_uri` is
   "derived from the client's address and compared as an exact string". `Ehos.SignIn.Client` has
   the field, and EHOS's tests use `https://<address>/`, but nothing fixes the string the Plug
   must send.
3. **The other applications' addresses.** D-64 names an application in a request, as `resource`
   ([RFC 8707](https://www.rfc-editor.org/rfc/rfc8707)), "by the address EHOS assigned it in that
   environment", an absolute URI. A workload knows the other applications its pages call by name,
   from `sign_in.applications` in `ehos.yaml/v2` ([D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)).
   D-56 gives it its own `PHX_HOST` and no other application's address. D-56's own *More
   information* asks to be revisited when "a workload needs … the address of another
   application". An application can also have more than one address: [D-55](0055-operator-realises-environments-and-deployments.md)
   gives its entry `web` the host `<application>.<environment>.<installation domain>` and any
   other public entry `<application>-<entry>.<environment>.<installation domain>`. So "the address"
   is not yet one string.

## Decision drivers

1. Each value is one exact string, the same on both sides, with a test on each side that pins it.
2. Nothing the workload is given needs the governance plane while it runs (D-56, P-7).
3. The application never knows it runs on Kubernetes, and builds no address from a pattern of its
   own (D-56's drivers).
4. A value that changes restarts the workload (D-56), so values should change only when the
   deployment does.
5. Prefer what the libraries already do over a convention EHOS adds.

## Considered options

For the key file:

1. **A JWK, in JSON**, private, with `kid` its [RFC 7638](https://www.rfc-editor.org/rfc/rfc7638)
   thumbprint.
2. **A PEM file** (PKCS#8), with no `kid`.

For the post-logout address:

1. **The workload's root**, `https://<host>/`.
2. **A path of its own**, such as `https://<host>/auth/ehos/signed-out`.

For the other applications' addresses (#134's options):

1. **One variable**, a JSON object from each name in `sign_in.applications` to its address.
2. **A mounted file** with the same content.
3. **The address pattern made an interface**, from which the workload derives each address.
4. **Nothing from EHOS**: each application configures the addresses itself.

## Decision outcome

**The key file is a JWK.** The Secret the operator generates for a workload × environment
(D-64) holds one private Ed25519 key, written as a JSON object with exactly these members:
`"kty": "OKP"`, `"crv": "Ed25519"`, `"x"`, `"d"`, `"use": "sig"`, `"alg": "Ed25519"`, and `"kid"`,
the RFC 7638 thumbprint of the public key (SHA-256, base64url without padding). The public JWK the
operator writes into the `EhosDeployment`'s status is the same object without `"d"`. EHOS's client
holds that one key, so an assertion is accepted only with its `kid` or with none.
`EHOS_CLIENT_KEY_FILE` is the path of that file, mounted read-only. The key is generated once and
kept across redeploys (D-64), so its `kid` stays the same as long as the key does.

Why a JWK: it is what `oidcc` takes, what EHOS publishes its own keys as, and the only one of the
two formats that can carry the `kid` both sides must agree on. A thumbprint `kid` is derived from
the key itself, so the operator need not store it, and no two keys share one. `"alg": "Ed25519"`
matches EHOS's own keys and the first algorithm discovery names for client assertions
(`token_endpoint_auth_signing_alg_values_supported`, `["Ed25519", "EdDSA"]`).

**The post-logout address is the workload's root.** A client's `post_logout_redirect_uri` is
exactly `https://<host>/`, where `<host>` is the host of the workload's entry `web`, the same host
as its redirect URI, `https://<host>/auth/ehos/callback`. It is compared as an exact string: the
trailing slash belongs to it, and no query is allowed. The root is where an application already
shows a signed-out visitor its sign-in. A page of its own would be a second path every application
must serve, for no protection the exact comparison does not already give.

**One application, one address, in one variable.** The address that names an application in an
environment, as `resource`, is exactly `https://<application>.<environment>.<installation domain>`:
the host of its entry `web`, with no path and no trailing slash. It is that address whether or not
the application serves `web`, because it names the application, not an endpoint. EHOS's client
maps that one string per application to its audience `<application>/<environment>` (`Ehos.SignIn.Client`'s `resources`), and no other address
of the application is accepted as `resource`.

A workload that serves pages is also given:

| Name | Value |
| --- | --- |
| `EHOS_SIGN_IN_APPLICATIONS` | A JSON object from each application name in its `sign_in.applications` to that application's address in this environment, as above; `{}` when it names none, or its `ehos.yaml` is `v1` |

The operator computes each address from the name, the environment and the installation's domain
(`Ehos.Operator.Environment`'s `domain`), all of which it holds before the workload starts. So the
value is known before the other application is deployed, and changes only when the workload's own
deployment does: the list is the deployment's, and environments are not renamed (D-55). Every
application the workload declares gets an address, agreed or not. An address is not a grant:
EHOS still refuses, with `invalid_target`, any it may not issue for (D-64).

Chosen, for the addresses, option 1, **"One variable"**, because it keeps D-56's reasoning: fixed
names, all in the cluster before the workload starts, read without a library. The Plug reads the
variable as its `applications`.

### Consequences

- Good, because each of the three is one exact string, written by the operator and checked by EHOS
  on one side and sent by the Plug on the other, with nothing derived by an application.
- Good, because the `kid` both sides need is in the key the operator writes, and no record or
  table keeps it apart from the key.
- Good, because an application whose pages call another needs no address configured by hand, and
  no change when the other is deployed later.
- Bad, because an application's addresses for `resource` and for its entries other than `web`
  differ: a page calling `ledger-api.production…` names `https://ledger.production…` as its
  `resource`. The variable makes that the platform's choice, not the application's.
- Bad, because a JWK in a file is a less common format for a private key than PEM, so a person
  inspecting the Secret reads JSON. The Secret is read only by the operator and the workload
  (D-56).
- Bad, because a changed installation domain changes every address, so every workload whose pages
  call another restarts. It already restarts for its own `PHX_HOST`.
- Neutral: the variable is given to a workload that serves pages, not to one that does not, which
  is not a client of sign-in.

### Confirmation

- **Step 2's operator tests:**
  - the key file is a JSON object with exactly the members above;
  - its `kid` is the thumbprint of its public key;
  - the status JWK is the same object without `"d"`;
  - a redeploy keeps all three.
- **Step 2's governance tests:**
  - a client derived from a deployment has `redirect_uri` `https://<host>/auth/ehos/callback`,
    `post_logout_redirect_uri` `https://<host>/` and that one JWK;
  - the token endpoint accepts an assertion signed with the file through JOSE, with its `kid` in
    the header;
  - it refuses one whose header names another `kid`.
- **Step 3's tests:**
  - the operator gives `EHOS_SIGN_IN_APPLICATIONS` with an address for every declared application,
    agreed or not, and `{}` for `v1`;
  - each agreed one is a key of the client's `resources`, mapped to that application's audience;
  - another of its addresses is refused as `invalid_target`.
- **In `eh-os-contract`'s suite (step 6):**
  - the Plug loads such a file and renews through `Oidcc.refresh_token/5`;
  - it sends exactly the post-logout address above.
- The two tables of D-56 and this record are what the template in `ehos-tools` reads (step 7).

## Pros and cons of the options

### The key file as a JWK

- Good, because `oidcc` and JOSE take it as it is, and it carries `kid`, `use` and `alg`.
- Bad, because it is JSON, not the PEM most tools expect of a private key.

### The key file as PEM

- Good, because it is the usual format, and JOSE reads it.
- Bad, because it cannot carry a `kid`. Either no `kid` anywhere, which works only while a client
  holds one key and leaves no room to roll one, or a `kid` kept apart from the key and given
  separately.

### The post-logout address at the root

- Good, because every application has a root, and the signed-out visitor sees its sign-in.
- Bad, because an application cannot tell a signed-out return from any other visit without its
  own `state`.

### The post-logout address at a path of its own

- Good, because the application can show a page for having signed out.
- Bad, because every application must serve one more path, and the path becomes as fixed as the
  callback.

### One variable

- Good, because it is read like every other value D-56 lists, with no library and no pattern.
- Bad, because it is JSON in a variable, the first value of D-56's list that is not a plain
  string.

### A mounted file

- Good, because it has room for more than addresses later.
- Bad, because it is one more mount for a few short strings, and D-56 chose variables for values
  like these.

### The address pattern as an interface

- Good, because nothing is added to D-56's list.
- Bad, because the application must also be given the installation's domain, and every
  application then carries D-55's rule, which changing would break.

### Nothing from EHOS

- Good, because EHOS does nothing.
- Bad, because every application configures addresses EHOS assigns, by hand, and they go stale
  when an address changes.

## More information

- D-56's two tables stay as they are, and this record adds `EHOS_SIGN_IN_APPLICATIONS` beside
  `EHOS_CLIENT_ID` and `EHOS_CLIENT_KEY_FILE`, which D-64 added.
- Accepted by the user on 2 October 2026. Step 6's Plug, which read both a PEM and a JWK key file
  and took `applications: %{name => address}` from configuration until then, now reads the JWK
  only and the variable ([eh-os-contract#81](https://github.com/EmpoweredHouse/eh-os-contract/issues/81)).
- Revisit when a client needs a second key, to roll its key without a restart, or when a relying
  party outside the BEAM needs an RS256 key (D-64, *Deliberately later*).
