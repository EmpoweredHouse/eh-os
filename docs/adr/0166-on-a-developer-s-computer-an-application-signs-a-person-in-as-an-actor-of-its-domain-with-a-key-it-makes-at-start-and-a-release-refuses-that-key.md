---
status: accepted
date: 2026-11-10
decision-makers: [Emil]
consulted: []
---

# D-166 · On a developer's computer an application signs a person in as an actor of its domain with a key it makes at start, and a release refuses that key

*Amended by [D-168](0168-the-development-sign-in-page-and-the-terminal-s-endpoint-ship-in-eh-os-contract-auth-and-an-application-mounts-them-in-dev-routes.md) (accepted, 12 November 2026):* the page `/dev/sign-in` and the terminal's endpoint
are `eh_os_contract_auth`'s, and an application mounts them in `dev_routes`, instead of `ehos_app`
writing them (properties 4 and 6).

## Context and problem statement

An application that `ehos_app` generates signs people in only through EHOS
([D-24](0024-identity-issued-by-ehos.md), [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)),
and verifies each credential against EHOS's keys
([credentials and keys](../architecture/authority/credentials-and-keys.md)). On a developer's
computer, `mix phx.server` runs the application with no EHOS. There `/auth/ehos/sign-in` answers
503, so no page behind the session plug opens, and no command is accepted. The developer sees the
application only as a visitor.

Today the developer has two ways to see it as a person with a role. The first is to deploy what CI
built from `main` to the local EHOS in k3d, a dozen steps the first time (the guide comes with
[EmpoweredHouse/ehos-tools#881](https://github.com/EmpoweredHouse/ehos-tools/pull/881)). The
second is a preview of a pull request on an installation. Each takes minutes per change, and
neither runs the code on the developer's computer. The loop that Phoenix gives, edit and reload,
does not reach any page that needs a person.

The tests already have most of what this needs. `EhOsContract.Auth.Testing` signs credentials with
an Ed25519 key made per test run and pinned in `EhOsContract.Auth.Keys`, and writes a browser
session through a stand-in for the sign-in child that never calls EHOS. `pin_keys: true` and
`Mix.env() == :test` together hold these to the test environment. The people directory, grants and
mail already have implementations for development: `EhOsContract.Auth.People.Directory.Static`,
`EhOsContract.Auth.Grants.Local` and `EhOsContract.Auth.Mail.Local`. The question is whether the
key and the session may serve `mix phx.server` in development, and what keeps them out of an
installation.

## Decision drivers

- **No installation ever trusts a key that EHOS did not issue.** The key that signs credentials is
  the first thing EHOS protects ([the threat model](../architecture/cross-cutting/threat-model.md)).
  A mode that trusts another key must not start where EHOS runs the application, by configuration,
  by an edited Dockerfile, or by a release that carries Mix.
- **The developer sees what a person with a role sees.** The credential carries the capabilities
  that the domain grants the person's actors, and the request goes through the same plugs and the
  same check in the engine as in production.
- **One code path.** What runs on the computer differs from production only in who signs the
  credential, not in how the application verifies and authorizes it.
- **Reuse what the tests prove.** The parts of `EhOsContract.Auth.Testing` already have tests; a
  second copy would drift from them.
- **The local EHOS stays the check of the whole flow.** OpenID Connect itself, sign-out at EHOS and
  real grants are EHOS's, and the developer still checks them before a pull request.

## Considered options

1. **A development mode in `eh_os_contract_auth`:** a key made at each start, a page that signs a
   person in as actors of the domain, and a refusal wherever EHOS could run the application.
2. **Only the local EHOS in k3d and previews**, as now.
3. **A mock OpenID Connect provider** in Docker, such as `mock-oauth2-server`, that the application
   signs in with.
4. **A plug in the application that assigns an actor** in development, with no credential.

## Decision outcome

Chosen option: **"A development mode in `eh_os_contract_auth`"**, because it gives the developer
the pages and commands of a role on their own computer through the same verification as
production, and because the parts it needs already exist and are tested.

The mode has these properties:

1. **The key.** The application makes an Ed25519 key when the mode starts, holds it in memory, and
   pins it in `EhOsContract.Auth.Keys`. Nothing writes it to disk or to the table of keys. A
   restart makes a new key, and ends every session signed with the old one.
2. **The switch.** A setting of its own, distinct from `pin_keys`, turns the mode on. The generated
   project sets it in `config/dev.exs` alone. `pin_keys` stays for tests: `Keys.pin/2` admits the
   development key only after the refusal below has passed.
3. **The refusal.** `eh_os_contract_auth` refuses to start the mode unless all of these hold, and
   whatever the switch says:
   - the `:mix` application is started, a Mix project is loaded, and `Mix.env()` is `:dev`, as
     `mix phx.server` and `iex -S mix` have them;
   - the process is not a release: `RELEASE_NAME` and `RELEASE_ROOT` are not set;
   - EHOS did not configure the workload: neither `EHOS_ISSUER` nor `EHOS_AUDIENCE` is set, which
     EHOS sets in every container it starts, and neither `sign_in:` nor `workload:` (or its older
     name `people:`) is configured, the settings by which `EhOsContract.Auth.Choice.choose!/1`
     already refuses the stand-ins.

   The refusal reads the started applications, the Mix project, Mix's environment and the
   process's environment directly. It has no option or behaviour that a host could set to make a
   condition hold.

   Mix alone is not the guard. A release can carry Mix, through `extra_applications` or a
   dependency, and there Mix's environment is `:dev` when `MIX_ENV` is not set. The other two
   conditions hold for that case, and for an image that runs `mix phx.server`.
4. **The page.** `ehos_app` writes a page, `/dev/sign-in`, in the router's `dev_routes` block, which
   Phoenix compiles only in development. The page answers only a request from a loopback address
   with a `Host` of `localhost`, `127.0.0.1` or `[::1]`, whatever address the endpoint listens on,
   and that carries a token the mode makes at start and prints in the terminal, as Livebook does. A
   proxy or a tunnel on the same computer can pass the address and `Host` check; it does not have
   the token. The page sends no CORS headers.
   The developer chooses a person, one or more actors of the domain, and a value for each scope of
   the capabilities those actors hold. The page signs a credential with the union of the
   capabilities that the domain grants those actors, as the manifest declares them
   (`EhOsContract.Model.capabilities/1`), and writes a session as signing in through EHOS does.
5. **Renewal.** While the session lasts, the mode signs a new credential when the old one
   expires, as EHOS renews one. Renewal goes through the mode's own process, which exists only
   after the refusal has passed: nothing in a session chooses it, and no key is made outside the
   mode's start. A development session does not answer 503 after 10 minutes. A
   session that the mode cannot renew, after a restart for one, is signed out, and the browser is
   sent to `/dev/sign-in`.
6. **A command from the terminal.** A Mix task asks the running application for a credential,
   through an endpoint under `dev_routes` with the same checks and token, and prints it for
   `curl`.
   The key never leaves the application's memory.
7. **The rest of EHOS.** The generated `config/dev.exs` sets `People.Directory.Static`,
   `Grants.Local` and `Mail.Local`, which exist for development today.

A setting per environment in `config/dev.exs` is not a test that swaps an implementation, which
[D-160](0160-eh-os-s-code-is-behaviour-driven-as-ehos-tools-is-a-collaborator-or-a-setting-a-test-replaces-is-a-behaviour-mocked-with-hammox.md)
forbids. The test environment keeps `pin_keys: true` and its own helpers.

### Consequences

- Good, because a developer signs in with each role of the domain in seconds, with
  `mix phx.server` and a reload, and with no cluster.
- Good, because the credential goes through `EhOsContract.Auth.Session`, `EhOsContract.Auth.Plug`
  and the engine's check, so a capability the domain does not grant is refused on the computer as
  in production.
- Good, because the mode reuses the key, the session and the stand-ins that the tests already
  prove.
- Bad, because the authentication library gets one more way to trust a key. A defect in the
  refusal would let an installation trust a key that EHOS did not issue. Mitigation: the refusal
  has three independent conditions, none of which a configuration file can satisfy alone, and a
  test runs each case it refuses, a real release among them.
- Bad, because the page makes the developer's computer worth attacking: whoever reaches it signs
  in as any actor, against a database that may hold copied data. Mitigation: the token printed
  in the terminal, which a computer on the network, a proxy or a tunnel does not have, and the
  loopback and `Host` check, which also refuses a page that DNS rebinding points at `localhost`.
- Bad, because a person on the computer is not a person of EHOS. OpenID Connect, a sign-out at
  EHOS, a real grant and a real message do not happen. Mitigation: the generated `DEVELOPMENT.md`
  says so, and points to the local EHOS and to previews for these.
- Neutral: when the mode is built, the threat model's row for a credential to an application names
  the refusal as the control that keeps the development key out of an installation. Until the
  mode is built, the row is unchanged.

### Confirmation

None of these tests exist yet. Each must be written with the code:

- In eh-os-contract, each case runs in a child process of its own, started from a fixture project
  with the environment the case needs, since a `mix test` process always has Mix, a project and
  the `:test` environment. With the switch set, the mode is refused in each case alone, every
  other condition holding: `:mix` not started (with the release and EHOS conditions holding);
  `:mix` started with no project loaded; a project loaded with `Mix.env()` other than `:dev`;
  `RELEASE_NAME` set; `RELEASE_ROOT` set; `EHOS_ISSUER` set; `EHOS_AUDIENCE` set; `sign_in:`
  configured; `workload:` configured; `people:` configured. With every condition holding, the
  mode starts.
- In eh-os-contract, `Keys.pin/2` refuses the development key where the mode has not started;
  `pin_keys: true` without the switch does not start the mode; the switch without `pin_keys` does
  not admit the test stand-ins or a `plug:` key set. A credential signed with the development key
  is refused by a verifier that did not pin it.
- In eh-os-contract, after a restart, which makes a new key, a development session is signed out
  and sent to `/dev/sign-in`; where the mode has not started, no session is renewed by the
  development signer and no key is made.
- In ehos-tools, an end-to-end test builds a generated project as a release with `MIX_ENV=dev`,
  the switch set and `:mix` added to the release, and `bin/<application> start` refuses to start
  the mode.
- In ehos-tools, a test of the generated project that `/dev/sign-in` and the terminal's endpoint
  are compiled only where `dev_routes` is set, and that `config/prod.exs` and `config/runtime.exs`
  do not set the switch. For the page and for the endpoint, each check is tested alone, the other
  checks holding: no token; a wrong token; an address other than loopback; another `Host`. A
  request that passes every check is answered, and no answer carries an `Access-Control-Allow-`
  header.
- In the generated project, a session from `/dev/sign-in` opens a page behind the session plug,
  still opens it after the first credential expires, and a command outside the chosen actors'
  capabilities is refused.

## Pros and cons of the options

### A development mode in `eh_os_contract_auth`

- Good, because the developer sees each role through the same verification as production.
- Good, because it builds on parts that are tested and used by every generated test suite.
- Bad, because the library must keep the refusal correct, and the threat model must name it.
- Bad, because OpenID Connect itself and sign-out at EHOS are not exercised.

### Only the local EHOS in k3d and previews

- Good, because nothing new trusts another key.
- Good, because it exercises the whole flow, renewal and sign-out included.
- Bad, because the first run takes a dozen steps and a GitHub token, and each change waits for CI
  on `main`.
- Bad, because it runs the image, not the code on the computer, so a reload shows nothing.

### A mock OpenID Connect provider

- Good, because the application trusts the mock's keys through its configured issuer, as
  production trusts EHOS's, so the library gets no new way to trust a key and needs no refusal.
- Good, because the application's own sign-in code runs, with redirects, renewal and sign-out.
- Bad, because EHOS's credential is not a plain OpenID Connect token: it carries the capabilities
  and scopes of the person's roles, EHOS's audience per application, and an Ed25519 signature
  ([D-33](0033-credential-format-and-keys.md)). The mock must issue all of these, and answer
  EHOS's discovery document, which is a second issuer to keep equal to EHOS. Whether
  `mock-oauth2-server` signs with EdDSA was not checked.
- Bad, because it adds a container and its configuration to every generated project.

### A plug in the application that assigns an actor

- Good, because it is a few lines in the application.
- Bad, because the request does not go through `EhOsContract.Auth.Session` and
  `EhOsContract.Auth.Plug`, so a defect in how the application uses them is not seen on the
  computer.
- Bad, because the bypass is in the application's code, where a change to the router or the
  configuration can carry it into a release; nothing in the library refuses it.

## More information

No issue holds the discussion. The work is filed as
[EmpoweredHouse/eh-os-contract#619](https://github.com/EmpoweredHouse/eh-os-contract/issues/619),
for the mode, and [EmpoweredHouse/ehos-tools#882](https://github.com/EmpoweredHouse/ehos-tools/issues/882),
for the page and the generated `DEVELOPMENT.md`.

Revisit this record if EHOS issues credentials that an application cannot sign for itself, such as
credentials bound to a key of the person's device.
