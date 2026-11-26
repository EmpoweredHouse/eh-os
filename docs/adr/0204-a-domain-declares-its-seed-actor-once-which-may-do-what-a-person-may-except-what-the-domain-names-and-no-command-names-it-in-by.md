---
status: proposed
date: 2026-11-26
decision-makers: []
consulted: ["EmpoweredHouse/ehos_contract#683", "EmpoweredHouse/ehos-tools#631", "EmpoweredHouse/ehos-tools#476", D-43, D-73, D-98, D-118, D-134]
---

# D-204 · A domain declares its seed actor once, which may do what a person may except what the domain names, and no command names it in `by:`

Amends [D-43](0043-verifier-as-built-authorizes-in-the-engine.md) on one point: what the
application's own code issues is checked against the contract's `by:` or `recorded_by:`, and, for
a seed actor, against the domain's list of what the seed may not do.

## Context and problem statement

An ephemeral environment seeds itself ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
with no secret of its own ([D-118](0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md)).
An application's data is its contracts' events, and only a command records one, so the seed that
ehos_app's template writes records sample facts through `EhOsContract.dispatch/3`
([ehos-tools#631](https://github.com/EmpoweredHouse/ehos-tools/issues/631)). It acts as a
`:system` actor of the domain, `:sample_data`. The engine lets a `:system` actor issue a command
only where the command names it in `by:` (D-43, point 1; `EhOsContract.Dispatcher.named/3`), so
every command the seed issues reads `by: [:clerk, :sample_data]`.

That costs two things. The contract graph draws one edge for each name in `by:`, and the console
draws an application's domain from that graph ([D-134](0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)):
an actor that exists only for previews shows as a participant of the business, with an edge to
nearly every command, and on a small domain it is most of the picture's edges. And `by:` no longer
answers "who does this in the business", in the source or on the contract's pages.

What the seed must not issue (an approval, a payment, a grant: a command whose authority must hold
even against the application's own code) is the seed module's `@not_seeded`. The engine never reads
that list. Today the only thing that keeps an application's code from issuing an approval as
`:sample_data` is that nobody added the name to that command's `by:`.

## Decision drivers

1. Nothing the engine permits today becomes possible without the contract saying so: a wider
   permit comes with its limit, which the engine enforces and the contract's pages show.
2. `by:` and the graph say who acts in the business, and nothing else.
3. A fact the seed wrote stays told apart from a person's, in the log, forever.
4. No credential EHOS never issued, and no write around the contract (the seed skill's rules).
5. One change for an application to make, which a check can hold.

## Considered options

1. **A seed actor, a third kind, declared once in the domain** with what it may not do, which the
   engine permits for what a person may do, and no `by:` names.
2. **`:sample_data` stays in `by:`, and the graph hides it**, by an option on the actor.
3. **`:sample_data` stays in `by:`, as today.**

The seed skill already rules out the seed acting as a person through
`EhOsContract.Actor.credential/3` (a credential EHOS never issued, written into the log as someone)
and the seed writing the engine's tables (a write around the contract). Neither is considered again.

## Decision outcome

Chosen option: **1, a seed actor declared once in the domain**, because it is the only option that
takes the actor out of `by:` and the graph and also makes the engine, not the seed module, refuse
what the seed must not do.

1. **The kind.** `actor` takes a third kind beside `:human` and `:system`:
   `actor :sample_data, :seed, "Sample data", not_seeded: [approve_payment: "<why>"]`. A domain
   declares at most one. `not_seeded` names commands and recorded events of the domain's
   contracts, each with why; the exact shape of the option is the library's to settle in
   [ehos_contract#683](https://github.com/EmpoweredHouse/ehos_contract/issues/683).
2. **What dispatch permits.** `EhOsContract.Actor.seed/1` builds the actor. `dispatch/3` permits
   it for a command, and `record/3` for an event, that a `:human` actor of the domain may use (it
   has a capability, [D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md)) and
   that `not_seeded` does not name. Never a query, never a declaration only `:system` actors use,
   and never a credential's `Authorizer` check: like a `:system` actor, it is the application's
   own code (D-43).
3. **What the log holds.** The actor is recorded as `seed:<name>` (`Actor.label/1`).
4. **What the check holds.** `mix eh_os_contract.check` refuses a seed actor named in `by:` or
   `recorded_by:`, a second seed actor, and a `not_seeded` name that is no declaration of the
   domain.
5. **What the graph draws.** No edge from the seed actor. The domain's panel names it once, with
   its `not_seeded` list and the reasons; a command's panel says whether the seed may issue it.
   The graph document gives the actor `actor_kind: "seed"`.
6. **The seed's own guard stays.** EHOS runs the seed only in an ephemeral environment (D-98), and
   the seed module refuses where `EHOS_ENVIRONMENT` names a production environment. The engine does
   not learn about environments for this.

### Consequences

- Good, because `by:` and the graph show the business again: in a domain of four commands, four
  edges and the actor with the most crossings go.
- Good, because what the seed may not do moves from a module the engine never reads into the
  contract, where the engine refuses it and the process owner sees it on one panel.
- Good, because a new command a person may issue is seeded with no change to the contract, and the
  seed's test (every command seeded or in `not_seeded`) reads the list from the domain.
- Bad, because the permit is wider than today's. A command nobody thought to list in `not_seeded`
  can be issued as the seed by any of the application's code, in production too, where today it
  needs `:sample_data` in its `by:`. Mitigated by the check and the seed's test, which make
  every person's command either seeded or listed with why, and by the domain's panel, which puts
  the list in front of the process owner. The trust is D-43's: the engine trusts the actor its
  host builds, so a host that builds a seed actor for a call from outside passes it, as it would a
  `:system` actor.
- Bad, because the graph document gains a value, `actor_kind: "seed"`. A renderer that does not know
  it draws the actor among the people. Mitigated by eh-os taking the `eh_os_contract_graph` that
  knows it before an application that declares a seed actor deploys to it, which the library's
  changelog says.
- Bad, because every application made before moves once: the actor's kind, `:sample_data` out of
  each `by:` and `recorded_by:`, `@not_seeded` into the domain. The check names each place to change.
- Neutral: a contract's version changes, as for any change to `by:`; its pages and graph change with
  it.

### Confirmation

None exists yet; eh-os-contract writes, in ehos_contract#683:

- dispatch tests: a seed actor issues a command a `:human` actor may issue; it is refused
  `:not_declared` for a command `not_seeded` names, for a command only `:system` actors issue, and
  for a query; its event's actor reads `seed:<name>`;
- check tests: a seed actor in `by:`, a second seed actor, and an unknown `not_seeded` name are each
  a finding;
- a graph test: no edge leaves a seed actor, and the domain's panel lists `not_seeded`.

ehos-tools then changes the seed's test in the template to read `not_seeded` from the domain, so a
new command that is neither seeded nor listed fails it.

## Pros and cons of the options

### 1. A seed actor declared once in the domain

- Good, because it meets every driver: the limit is in the contract and enforced, `by:` is the
  business, the log tells the seed apart.
- Bad, because it is a change to the library's model, its check, its graph document and every
  application's seed, and the permit is wider (above).

### 2. `:sample_data` in `by:`, hidden by the graph

- Good, because it is cheap and changes no permit: one option on the actor, one filter in the
  renderer.
- Bad, because the contract's source and its pages still carry the actor on every command, and the
  graph would hide what the code says.
- Bad, because what the seed must not do stays in the seed module, unseen by the engine.

### 3. As today

- Good, because nothing changes, and each command's `by:` says on its own whether the seed may issue
  it.
- Bad, because the graph and `by:` keep showing an actor that is no part of the business, which is
  what the issue reports.

## More information

Decided under [ehos_contract#683](https://github.com/EmpoweredHouse/ehos_contract/issues/683),
which holds the discussion and the ehos-tools part that follows a release of the library.

Revisit if an application needs a second actor of the same sort (an import that loads a client's
existing data, say): the kind would then be "data the application's own code loads", with one
`not_seeded` list each, and this record is superseded.
