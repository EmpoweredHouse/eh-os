# Signing in to an application

<!-- generated: concept application-sign-in -->

**Maturity:** [Built](../../evidence/stage-9.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-66](../../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md), [D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md), [D-70](../../adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md), [D-71](../../adr/0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md), [D-88](../../adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md), [D-89](../../adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md), [D-113](../../adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md), [D-166](../../adr/0166-on-a-developer-s-computer-an-application-signs-a-person-in-as-an-actor-of-its-domain-with-a-key-it-makes-at-start-and-a-release-refuses-that-key.md), [D-168](../../adr/0168-the-development-sign-in-page-and-the-terminal-s-endpoint-ship-in-eh-os-contract-auth-and-an-application-mounts-them-in-dev-routes.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md), [D-215](../../adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md), [D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md), [D-242](../../adr/0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md)

<!-- /generated -->

A person the company lets in has one identity, in EHOS, and signs in to every application through
it. An application never sees their password and keeps no accounts of its own for them. EHOS is an
OpenID Connect provider for the
applications it deploys and for `ehosctl` ([D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)). It is also an OAuth provider for the AI assistants that an
installation allows, as [Reaching applications from an AI assistant](assistants.md) says.
An application that serves people who come to it by themselves keeps accounts of its own for them
([D-242](../../adr/0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md)). It signs them in with a link it mails through EHOS. Its staff
still sign in through EHOS. No application does this yet.

## Which applications sign people in

An application signs people in only when its `ehos.yaml` says so, and it must then serve pages
([D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)). Nobody registers it as a client: EHOS derives the client from the deployment in
force, with the address to return to, and gives the workload a private key of its own to prove
itself with ([D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)). A deployment that stops asking stops being a client.
In a production environment, a domain mapped to the entry `PHX_HOST` names changes that address:
the client returns to the domain alone once the mapping is *Active*, and to both while the mapping
moves the workload. It accepts the domain only after the governance plane's own DNS check at
*Switching* agreed, and stops when two checks in a row disagree. What the operator reports moves a
mapping between states, but never past that check ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md),
[`lib/ehos/domains/progress.ex`](../../../lib/ehos/domains/progress.ex)).

## How a sign-in goes

1. A person opens the application, which sends them to EHOS.
2. EHOS signs them in, or finds them already signed in, and decides whether they may use this
   application: they must hold a role in it, or in another application its pages ask for, in this
   environment. The decision is recorded.
3. EHOS sends them back with a one-time code. The application exchanges the code, proving itself
   with its key, for the person's credential and an ID token saying who they are.
4. From then on the application decides each call from the credential, and renews it through EHOS
   before it expires.

The flow is the authorization code flow, with the protections the standard makes optional made
required: PKCE ([D-66](../../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)), a nonce ([D-71](../../adr/0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md)), state, and the issuer named in the
response. A sign-in lasts at most the installation's absolute limit from when the person last
proved who they are, and ends sooner after its idle limit with no renewal: twelve hours and an
hour unless the installation sets others ([D-113](../../adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md)). Each renewal is decided again from the person's role
bindings, so a person who has lost every role in the application is refused at the next one.

The application receives the person's id and their capabilities, in the credential, and, in the ID
token, their email and name when the sign-in asks for them. It never receives their roles.

## Pages that call another application

An application's pages may call a second application as the person signed in. Its `ehos.yaml` names
that application, and the second application's side agrees, in that environment: a person who may
deploy it gives a **sign-in agreement** that lasts until withdrawn
([D-70](../../adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)). Declaring alone grants nothing. The pages then get one credential per application,
each for that application alone, and only with the capabilities the person holds there
([D-88](../../adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md)).

An application trusted this way acts in the other as every person who signs in to it, with what
they hold there. That is what the sign-in agreement is for, and why the other side gives it.

## Signing out

Signing out ends the person's session at EHOS and stops every application of that session from
renewing. A credential an application already holds stays valid until it expires, up to ten
minutes: EHOS does not yet tell applications that a session ended.

## The terminal

`ehosctl` signs a person in through the same provider, as a client with no secret of its own,
returning to a port on the person's machine ([D-89](../../adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)). EHOS asks for the password at every
terminal sign-in, and the terminal's sign-in is separate from the browser's. What it keeps is
described in [`ehosctl` and its two planes](../platform/ehosctl-planes.md).

## An AI assistant

An AI assistant signs a person in as the terminal does, with the password at every sign-in. Its
client has no secret, or proves itself with a key that its document names
([D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md)).
`mcp-inspector` returns to a port on the person's machine. The person then consents on EHOS's page
to read, or to read and write, in the one environment whose address the assistant named. The
assistant gets an assistant token for that environment, never a credential for an application or for
EHOS's API
([D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md),
[D-215](../../adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md)).
[Reaching applications from an AI assistant](assistants.md) describes the rest.

## On a developer's computer

With no EHOS, an application signs a person in on a developer's computer, as the actors of its
domain the developer chooses ([D-166](../../adr/0166-on-a-developer-s-computer-an-application-signs-a-person-in-as-an-actor-of-its-domain-with-a-key-it-makes-at-start-and-a-release-refuses-that-key.md)). The application makes a key at start and trusts it.
It also trusts the keys of EHOS that it holds or fetches from its configured issuer. No other
application trusts that key.

`ehos_contract_auth` refuses to start the mode, and to trust its key, unless the application runs
from its source in Mix's development environment. It also refuses the mode in a Mix release, under
the configuration that EHOS's credentials need, and where the variables are set that EHOS gives each
container it starts for an application. [D-166](../../adr/0166-on-a-developer-s-computer-an-application-signs-a-person-in-as-an-actor-of-its-domain-with-a-key-it-makes-at-start-and-a-release-refuses-that-key.md), "The refusal", lists each condition.

The sign-in page and the terminal's endpoint are `ehos_contract_auth`'s, and an application
mounts them in its development routes ([D-168](../../adr/0168-the-development-sign-in-page-and-the-terminal-s-endpoint-ship-in-eh-os-contract-auth-and-an-application-mounts-them-in-dev-routes.md)). Both answer only a request from the same
computer, addressed to `localhost` or a loopback address, whatever address the application listens
on. The request also carries a token that the application prints at start. A browser that opened
the printed link keeps the token in its session, and the page accepts it until the application
restarts.

ehos_contract's tests hold the refusal: each condition alone, in a process of its own
([`development_refusal_test.exs`](https://github.com/EmpoweredHouse/eh-os-contract/blob/v0.14.2/packages/eh_os_contract_auth/test/development_refusal_test.exs)),
and a Mix release that carries Mix
([`development_release_test.exs`](https://github.com/EmpoweredHouse/eh-os-contract/blob/v0.14.2/packages/eh_os_contract_auth/test/development_release_test.exs)).
The versions that carry the mode are in the release notes of
[eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract/releases/tag/v0.14.2) and of
[`ehos_app`](https://github.com/EmpoweredHouse/ehos-tools/releases/tag/ehos_app-v0.34.0). What the mode does
not check, such as the role bindings of an environment, still needs EHOS.

## How it is proven

The provider is checked in CI against the OpenID Foundation's conformance suite, with the modules
that are expected to fail named and explained ([D-66](../../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)). EHOS does not claim certification:
the certification asks for RS256, and EHOS signs with Ed25519 only.

## Where the detail is

The endpoints and claims: [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md). An application's side:
ehos_contract's `ehos_contract_auth`.

Part of [Authority](../authority.md).
