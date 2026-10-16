---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-34 · Applications verify credentials and authorize commands with a package of `ehos-contract`, which keeps the last keys it saw in the application's own database

*Extended by [D-40](0040-queries-in-the-contract-with-scope.md) (proposed, 25 September 2026):*
`authorize/3` takes queries as well as commands, and checks a scoped query's value against the
credential's `scp`.

*Amended by [D-43](0043-verifier-as-built-authorizes-in-the-engine.md) (accepted, 27 September 2026):*
authorization is a gate the engine asks, not `authorize/3`; the test helper is keyed by capability;
an allowed command leaves two rows; and a capability is named after the application's domain.

## Context and problem statement

[D-24](0024-identity-issued-by-ehos.md) says applications verify credentials with "a small Elixir
library that fetches and caches the JWKS", and that this library is "the seam `ehos-contract`'s
resolver plugs into". Reading `ehos-contract` as it is on 24 September 2026 shows that the seam
does not exist in that form:

- `EhOsContract.Web.Resolver` decides access to the conformance **dashboard**. It returns `:all`,
  `:read_only` or `{:forbidden, path}`, and has nothing to do with commands
  (`eh-os-contract`, `packages/eh_os_contract_web/lib/eh_os_contract_web/resolver.ex`);
- the engine takes the actor as an opaque string in `ctx.actor` and verifies nothing
  (`packages/eh_os_contract/lib/eh_os_contract/event.ex`). There is no function a command passes
  through before its facts are emitted;
- the sandbox application does both steps itself. It verifies a token (`Taxvision.Identity.verify`),
  checks a claim (`entitled?`) and only then calls `EhOsContract.emit_all`
  (`sandbox/lib/taxvision/api.ex`).

Stage 4 closes when an application built on `ehos-contract` accepts a credential that carries a
capability, refuses one that does not, and records both, while EHOS is stopped
([ROADMAP.md](../ROADMAP.md#stage-4--identity-and-the-console), FM-19, FM-21). That needs three
things in the application:

- keys it holds without EHOS;
- a check it applies before a command runs;
- a place to record the decision.

The record of a command's authorization belongs to the application, in its own schema
([Where the state lives](../architecture/ARCHITECTURE-legacy.md#where-the-state-lives)).

## Decision drivers

1. Works with EHOS stopped, including after the application restarts, once it has seen the keys
   once ([§6.4](../architecture/ARCHITECTURE-legacy.md#64-when-something-breaks), FM-19).
2. A removed or compromised signing key stops being trusted without anyone restarting the
   application.
3. A refusal is recorded as carefully as an acceptance, with principal, command, contract version
   and outcome ([FM-21](../TESTING.md#authority)).
4. Community-proven libraries for the cryptography. Our own code only where a library's behaviour
   breaks a driver.
5. One dependency for the application to add, versioned with the engine it checks commands for.

## Considered options

Where the package lives:

1. **A third package in the `ehos-contract` monorepo**, next to `eh_os_contract` and
   `eh_os_contract_web`.
2. **A package in the `eh-os` repository.**
3. **A repository of its own.**

How keys are fetched and cached:

1. **`joken_jwks`** 1.8.0, Joken's JWKS strategy.
2. **A small fetcher of our own on Req**, which verifies with Joken and keeps the last good key set
   in the application's database.

## Decision outcome

Chosen: **a package `eh_os_contract_auth` in the `ehos-contract` monorepo, verifying with Joken
and keeping keys with a fetcher of its own**. An application already depends on `ehos-contract`.
The check needs the engine's command declarations, and the audit table follows the engine's
migrations the way the other five tables do. `joken_jwks` breaks two drivers, as the pros and cons
below show.

**Verification** (`EhOsContract.Auth.verify/2`). It takes a credential and the audience the
application is configured with, `<application>/<environment>`. It returns the principal and its
capabilities, or a reason:

- `:expired`;
- `:unknown_key`;
- `:bad_signature`;
- `:wrong_audience`;
- `:wrong_issuer`;
- `:no_keys`.

It accepts only `alg: "Ed25519"` ([D-33](0033-credential-format-and-keys.md)), so a token cannot
choose its own algorithm. A Plug does the same for a bearer token on HTTP.

**Authorization** (`EhOsContract.Auth.authorize/3`). It takes the principal, the contract and the
command. It succeeds when `cap` contains the command's capability, `<application>.<command>`, named
by the function [D-32](0032-application-manifest.md) proposes. Every call writes one row: time,
principal, command, contract version, outcome and the reason for a refusal. A refusal writes its
row and returns before any handler runs, so no fact reaches the log.

**The seam is a call, not a gate.** The host calls `authorize/3` at its entry point, as the sandbox
calls `entitled?` today. The engine does not refuse an `emit` that was never authorized. That would
mean every job and backfill carries a credential, which [D-07](../ADR.md#d-07) and the
`system_actor` exist to avoid. The engine cannot generate a test that drives a host's entry point
it does not know. `eh-os-contract`'s `PLAN.md` plans a generated denial test per command under
"Nowe bramki kompilacji" ("new compile gates"), and that plan assumed a gate this record does not
build. Coverage comes instead from a test helper in the package. The host maps every declared
command to a function that calls its entry point. The helper calls each one with a credential that
lacks the capability and asserts a refusal and its row. A declared command with no mapping fails the
helper, so a new command cannot be added unchecked.

`EhOsContract.Web.Resolver` stays as it is, the dashboard's own decision. D-24's sentence about the
resolver is corrected here: the seam is `authorize/3`.

**Keys.**

- **At start** the package loads the last good key set from its table in the application's
  database, then fetches `/.well-known/jwks.json`.
- **Every five minutes** it fetches again, so a key removed from the JWKS stops being trusted within
  that interval.
- **An unknown `kid`** triggers an early fetch, at most once every thirty seconds.
- **A failed fetch** changes nothing. It logs, the last good set stays in force, and it is retried
  on the next tick.
- **A successful fetch** replaces the set in memory and in the table.
- **An application that has never seen a key set** refuses every credential with `:no_keys`, and
  says so in its log and its health check. This is the only case where "EHOS is down" becomes
  "nobody gets in".

### Consequences

- Good, because the closing test of Stage 4 needs nothing from EHOS at request time, and survives a
  restart of the application while EHOS is stopped.
- Good, because a removed key stops working within five minutes without a restart.
- Good, because the audit of commands lives with the application's own log, under the retention
  that log has.
- Bad, because we own a small JWKS cache instead of using `joken_jwks`. Mitigated by keeping it to
  fetch, parse with Joken, store and serve, and by testing each branch above.
- Bad, because a host that forgets to call `authorize/3` is unprotected. The mitigation is the
  test helper, which fails on any declared command the host has not mapped. It proves that an entry
  point refuses, not that every path into the domain passes through one.
- Bad, because the application's database now holds a copy of EHOS's public keys. They are public,
  so this is a freshness concern, not a secrecy one. The five-minute refresh handles freshness.
- Bad, because a new package means a third version to release together.
- Neutral: the package's name follows `eh_os_contract_web`, and it is not published to Hex until the
  engine is.

### Confirmation

- [FM-19](../TESTING.md#authority): with EHOS stopped, an expired credential, one signed by an
  unknown key, and one for another audience are each refused.
- [FM-21](../TESTING.md#authority): every refusal leaves a row with principal, command, contract
  version and outcome.
- The closing test of Stage 4: with EHOS scaled to zero, one credential with the capability is
  accepted and one without is refused, both are recorded, and the same holds after the application
  restarts.
- Tests in the package:
  - a key removed from the JWKS is refused after the next refresh;
  - a fetch failure keeps the last set;
  - an unknown `kid` fetches at most once per interval;
  - a first start without EHOS refuses with `:no_keys`.

## Pros and cons of the options

### A package in the `ehos-contract` monorepo

- Good, because it is versioned with the command declarations it checks, and ships its migration
  beside the engine's.
- Bad, because the monorepo's release now covers three packages.

### A package in `eh-os`

- Good, because it sits beside the issuer, so a change to the credential format is one pull request.
- Bad, because every application would depend on the governance plane's repository, and the
  architecture keeps EHOS out of an application's dependencies (P-5).

### A repository of its own

- Good, because it isolates the security-sensitive code.
- Bad, because it adds a release to coordinate for about two hundred lines, and the command
  declarations it needs live in `ehos-contract` anyway.

### `joken_jwks`

- Good, because it is maintained by Joken's authors and used widely: 1.8.0, 28 August 2026, over
  four million downloads.
- Good, because it keeps the last key set when a fetch fails, and rate-limits refetching on an
  unknown `kid`. Both were checked in its source (`default_strategy_template.ex`).
- Bad, because it refetches only after an unknown `kid` or a failure, never on a schedule. A key
  removed from the JWKS stays trusted until the application restarts, which breaks driver 2.
- Bad, because its keys live in an ETS table owned by its own process, so a restart of that process
  while EHOS is down leaves the application with no keys. That breaks driver 1.

### A fetcher of our own

- Good, because it satisfies drivers 1 and 2, and still verifies through Joken, so no cryptography
  is ours.
- Bad, because it is code to own and test.

## More information

- `joken_jwks` 1.8.0, `lib/joken_jwks/default_strategy_template.ex` and `ets_cache.ex`: the
  behaviour described above.
- `eh-os-contract`, `packages/eh_os_contract/lib/eh_os_contract/migrations.ex`: the Oban-style
  migrations the audit table joins.
- Revisit if `joken_jwks` gains a scheduled refresh and a pluggable store, which would let this
  package drop its fetcher. Also revisit if hosts are found skipping `authorize/3`, since that would
  argue for making authorization a gate in the engine rather than a call.
