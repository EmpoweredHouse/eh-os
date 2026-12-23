# Credentials and the keys that sign them

<!-- generated: concept credentials-and-keys -->

**Maturity:** [Built](../../evidence/stage-4.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-24](../../adr/0024-identity-issued-by-ehos.md), [D-33](../../adr/0033-credential-format-and-keys.md), [D-34](../../adr/0034-verifier-in-ehos-contract.md), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-44](../../adr/0044-issuer-publishes-credential-metadata.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md), [D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), [D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)

<!-- /generated -->

EHOS is the only issuer of identity for what it runs ([D-24](../../adr/0024-identity-issued-by-ehos.md)). A principal proves who it is
and what it may do with a **credential**: a token EHOS signs, which the receiver checks with EHOS's
public key and without asking EHOS. That is what lets an application go on deciding while EHOS is
down, until the credentials it holds expire: nobody can sign in or renew one meanwhile.
On a developer's computer, with no EHOS, an application trusts a key of its own, which
`ehos_contract_auth` refuses wherever EHOS runs it ([application sign-in](application-sign-in.md#on-a-developers-computer), [D-166](../../adr/0166-on-a-developer-s-computer-an-application-signs-a-person-in-as-an-actor-of-its-domain-with-a-key-it-makes-at-start-and-a-release-refuses-that-key.md)).

## What a credential says

A credential ([D-33](../../adr/0033-credential-format-and-keys.md)) names:

- **who**: the principal's id;
- **for what**: exactly one audience. It is one application in one environment, or EHOS's own API.
  For an assistant token, it is the MCP server's address of one environment
  ([AI assistants](assistants.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md));
- **what it may do there**: for an application, the capabilities the principal's role bindings
  grant in that application and environment, worked out when it is issued; for EHOS's API, none,
  because EHOS decides each call from its own database
  ([where a permission stops something](enforcement-points.md)). An assistant token carries none:
  the MCP server exchanges it for a credential of the application;
- **until when**: ten minutes after it was issued. A credential that a workload or the MCP server
  gets for a person by an exchange can end sooner. It never outlives the one exchanged
  (`Ehos.Credentials`).

Roles never appear in it, only the capabilities they grant. EHOS never issues a credential for an
application that grants nothing there. It records every credential it issues, without the token
itself, and its refusals up to a bound
([where a permission stops something](enforcement-points.md)).

A credential is renewed rather than kept. A browser session and `ehosctl` ask EHOS for a new one as
the last runs out, and each new one is decided again from the person's role bindings in force
([signing in to an application](application-sign-in.md)). Ten minutes from when EHOS issued it is
therefore how long a removed role binding may still be honoured by an application whose clock
agrees with EHOS's. One whose clock lags honours it longer by as much as the lag; a lag of more than
five minutes refuses a fresh credential at first and then honours it past fifteen minutes. An
issued credential is never revoked: it is outlived.

## The keys

One key signs every credential EHOS issues, and the ID tokens of its sign-ins. It is generated in
the installation when EHOS is first installed, unless the installation brings its own, kept across
upgrades, and mounted into the governance plane alone; the operator cannot read it. It is kept as a
secret of the cluster, so whoever may read the cluster's secrets in EHOS's namespace holds it too:
the installation administrator, with the cluster's own access, and cert-manager, its cainjector and
CloudNativePG's operator, which read every secret in the cluster, among them ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)). EHOS's ingress controller
reads none there (`test/cluster/controller_access_test.exs`, [#846](https://github.com/EmpoweredHouse/eh-os/issues/846)), unless it is k3s's on a
server not yet switched ([#823](https://github.com/EmpoweredHouse/eh-os/issues/823)), or EHOS's on an installation not yet upgraded to confine it, or whose upgrade of it did not complete.

EHOS publishes the public half of each key it holds, and a description of what it issues, at
addresses an application reads from EHOS's own origin ([D-44](../../adr/0044-issuer-publishes-credential-metadata.md)). The trust anchor is that
origin's certificate. A second key may be published beside the first while it is rotated, by hand,
in steps that each restart the governance plane.

## Who checks a credential

- **An application** checks it with `ehos_contract_auth`, from ehos_contract
  ([D-34](../../adr/0034-verifier-in-ehos-contract.md)). The library keeps the last good keys in the application's own database, fetches
  them again every five minutes, and early when a credential names a key it does not know. A failed
  fetch keeps the old keys; an application that has never had keys refuses everything. Whether a
  capability allows a call is then decided inside the application's engine, before the command
  runs ([D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **EHOS's API** checks it the same way with its own key, then reads who the principal is and what
  they hold from its database.

What runs today departs from this: the library does not yet read the lifetime EHOS publishes, and
bounds a credential by a fifteen-minute limit of its own ([D-44](../../adr/0044-issuer-publishes-credential-metadata.md)).

## What the key reaches

Whoever holds the signing key can issue a credential for any principal, any application and any
capability, and every application accepts it. The governance plane holds it, so a compromised
governance plane can speak to any application as any person
([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)),
and so can anyone who reads the key from the cluster. Nothing contains that yet;
[the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md) says what else
such a governance plane reaches.

A key that leaks is replaced by rotating it. The rotation the chart describes keeps the old key
published until one credential's lifetime after the new one is in use, and an application drops it
only at its next fetch after that, or never while it cannot reach EHOS. A leaked key is dropped
at once instead, as the chart's README says
([when the signing key has leaked](../../../deploy/charts/ehos/README.md#when-the-signing-key-has-leaked)).

## How other principals prove who they are

- **A person** signs in through EHOS, in a browser or from `ehosctl`.
- **A workload principal** proves itself with a private key of its own, which the operator makes
  for it and gives to its serving container; the governance plane knows only the public half; the
  operator, the installation administrator, and cert-manager, its cainjector and CloudNativePG's operator, which
  read every secret in the cluster, as does an ingress controller not yet confined, can read the
  private one ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)), and so can any image deployed for the
  application in that environment.
- **A deployment identity** presents a token GitHub Actions signed for its run.

Each then holds a credential of the same kind, ten minutes long, for EHOS's API
([who can act](principals.md)). EHOS's API admits a deployment identity's credential only on the
routes that:

- make, read, extend and remove an environment;
- preview and make a deployment there, and list what was deployed there;
- register a build of its application, which reaches no environment ([builds](../operation/builds.md));
- say which EHOS this is and what it accepts.

Of the environments, it reaches only its application's ephemeral ones. Every other route refuses
it as a pipeline's
([D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)).

A person may also act through their application, to grant a role their rule lets them give
([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).
The application's workload, proving itself with its key, exchanges the credential its sign-in got
for the person for one for EHOS's API that names the person and, as the one acting, the workload.
EHOS issues it only for a person who is not disabled and whose role there carries such a rule, and
for a minute at most, so the person decides and the workload alone holds nothing. EHOS's API
refuses it on every route but the two that grant and revoke a role under a rule
([who may bind](roles-and-capabilities.md#who-may-bind)).

## Where the detail is

The claims, the key's rotation and the published documents: [D-33](../../adr/0033-credential-format-and-keys.md), [D-44](../../adr/0044-issuer-publishes-credential-metadata.md), and the
chart's README.

Part of [Authority](../authority.md).
