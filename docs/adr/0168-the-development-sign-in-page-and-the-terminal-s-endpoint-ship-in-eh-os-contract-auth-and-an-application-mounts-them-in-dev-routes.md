---
status: accepted
date: 2026-11-12
decision-makers: [Emil]
consulted: [EmpoweredHouse/eh-os-contract#619, EmpoweredHouse/eh-os-contract#621]
---

# D-168 · The development sign-in page and the terminal's endpoint ship in `eh_os_contract_auth`, and an application mounts them in `dev_routes`

Amends [D-166](0166-on-a-developer-s-computer-an-application-signs-a-person-in-as-an-actor-of-its-domain-with-a-key-it-makes-at-start-and-a-release-refuses-that-key.md),
properties 4 and 6. The rest of D-166 is unchanged.

## Context and problem statement

[D-166](0166-on-a-developer-s-computer-an-application-signs-a-person-in-as-an-actor-of-its-domain-with-a-key-it-makes-at-start-and-a-release-refuses-that-key.md)
lets an application sign a person in on a developer's computer with a key it makes at start, and
refuses that mode wherever EHOS could run the application. Its property 4 says that `ehos_app`
writes the page `/dev/sign-in` in the router's `dev_routes` block, and its property 6 that the
terminal asks for a credential through an endpoint under `dev_routes`. The mode itself, its key and
its refusal, are `eh_os_contract_auth`'s.

Building the mode in
[EmpoweredHouse/eh-os-contract#621](https://github.com/EmpoweredHouse/eh-os-contract/pull/621)
showed what property 4 asks of each application: about a hundred lines of a router scope, a
controller, the page's HTML and a `return_to` filter. That code guards a sign-in, every application
carries its own copy, and each release of the library can break it, since the page calls the
mode's functions and builds the session the library reads. After the user asked whether the
developer experience was good enough, the maintainer chose, on that pull request, to ship the page
in the library
([the comment on EmpoweredHouse/eh-os-contract#619](https://github.com/EmpoweredHouse/eh-os-contract/issues/619#issuecomment-6819131983)).
The library's change is merged; this record amends D-166 to match it.

## Decision drivers

- **Every check of D-166's property 4 still holds**: compiled only in development, a loopback
  address and `Host`, the token printed at start, and no CORS headers from the page as far as the
  application's own plugs allow.
- **Code that guards a sign-in has one copy**, tested where it is written, and changes with the
  mode it calls.
- **An application writes as little as it can** to use the mode, and the template has little to
  keep equal to the library.

## Considered options

1. **The library ships a router**, `EhOsContract.Auth.Development.Router`, that answers
   `/dev/sign-in` and `/dev/credential`, and an application mounts it in `dev_routes`.
2. **`ehos_app` writes the page and the endpoint** into each application, as D-166's property 4
   says.

## Decision outcome

Chosen option: **"The library ships a router"**, because the code that guards the sign-in then
has one copy, tested in the library with the mode it calls, and an application writes one line in
its router.

- `EhOsContract.Auth.Development.Router`, in `eh_os_contract_auth`, answers the page
  `/dev/sign-in`, its form, and the terminal's endpoint `/dev/credential`. The checks of D-166's
  property 4 are the router's: it answers only a request from a loopback address with a `Host` of
  `localhost`, `127.0.0.1` or `[::1]` that carries the token the mode prints at start. The page and
  its form also accept the hash of the token that the browser's session keeps after the first such
  request, until the application restarts; the terminal's endpoint does not. It removes each `Access-Control-Allow-*` header from its answers. The form also
  carries a CSRF token, and `return_to` is limited to a local path.
- `ehos_app` writes no page and no controller. It writes the switch in `config/dev.exs`, the mode's
  child, and this line in the router's `dev_routes` block, outside any pipeline, so that Phoenix
  compiles it only in development:

  ```elixir
  forward "/dev", EhOsContract.Auth.Development.Router
  ```

  The line comes after the generated `/dev` scope: the `forward` answers each path under `/dev`, so
  mounted first it would hide the dashboard and the mailbox preview.
- D-166's properties 1–3, 5 and 7, and its refusal, do not change.

### Consequences

- Good, because the page, the endpoint and their checks are written once, in the library that
  holds the mode, and an application cannot weaken them by editing its copy.
- Good, because an application writes three lines (the switch, the child and the `forward`), and
  a new release of the library brings a fix to the page without a change to the template.
- Bad, because a defect in the router now reaches every application at once. Mitigation: the
  router's tests in eh-os-contract run each check alone, and the review of
  EmpoweredHouse/eh-os-contract#621 undid the guard's address, `Host` and CORS checks and the
  router's CSRF and `return_to` checks, and watched each test fail.
- Bad, because the `forward` takes every path under `/dev`, so an application that mounts it
  before its own `/dev` routes loses them. Mitigation: the library's docs and the template put the
  line after the generated `/dev` scope.
- Bad, because the router cannot remove a CORS header that it never sees: one from a CORS plug in
  the endpoint that answers a preflight `OPTIONS` itself, or one that a plug adds as the answer is
  sent, through a callback registered before the router's. Mitigation: the router's docs say to
  keep such a plug off the `/dev` paths, and the template adds none.
- Bad, because a browser that opened the printed link once reaches the page with its session alone
  until the application restarts, and a session cookie on `localhost` is sent to every port of it.
  The same cookie, once signed in, already carries the development credential.

### Confirmation

- In eh-os-contract (EmpoweredHouse/eh-os-contract#621,
  `packages/eh_os_contract_auth/test/development_test.exs`): the guard
  with each check alone, the others holding (no token, a wrong token, an address other than
  loopback, another `Host`, a forwarded address and host), and no `Access-Control-Allow-` header;
  the router's page and form, a form without the CSRF token refused, `return_to` limited to a
  local path, and `/dev/credential` answered through the router. These replace the per-check tests
  that D-166's Confirmation put in ehos-tools.
- In ehos-tools ([EmpoweredHouse/ehos-tools#882](https://github.com/EmpoweredHouse/ehos-tools/issues/882)),
  to be written with the template's change: the generated router holds the `forward` only in the
  `dev_routes` block, outside any pipeline and after the generated `/dev` scope; the generated
  endpoint has no CORS plug; and `config/prod.exs` and `config/runtime.exs` do not set the
  switch.

## Pros and cons of the options

### The library ships a router

- Good, because the checks that guard the sign-in have one copy and one set of tests.
- Good, because an application writes one line in its router.
- Bad, because an application cannot change the page without leaving the library's router.

### `ehos_app` writes the page and the endpoint

- Good, because an application can change its page, and the library has no HTML.
- Bad, because each application carries about a hundred lines that guard a sign-in, and a release
  of the library that changes what the page calls can break them.
- Bad, because a change to the page reaches an existing application only when its developer applies
  the template's change.

## More information

Decided on [EmpoweredHouse/eh-os-contract#621](https://github.com/EmpoweredHouse/eh-os-contract/pull/621),
merged on 12 November 2026, and recorded on
[EmpoweredHouse/eh-os-contract#619](https://github.com/EmpoweredHouse/eh-os-contract/issues/619#issuecomment-6819131983).
The template's change is
[EmpoweredHouse/ehos-tools#882](https://github.com/EmpoweredHouse/ehos-tools/issues/882).
