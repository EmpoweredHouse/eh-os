---
status: accepted
date: 2026-11-26
decision-makers: [Emil]
consulted: ["EmpoweredHouse/ehos_contract#683", "EmpoweredHouse/ehos-tools#631", "EmpoweredHouse/ehos-tools#476", D-43, D-73, D-98, D-118, D-134]
---

# D-204 · A domain declares its seed actor once, which may issue what any of its people may except what the domain names, and no command names it in `by:`

Amends [D-43](0043-verifier-as-built-authorizes-in-the-engine.md) on one point: what the
application's own code issues is checked against the contract's `by:` or `recorded_by:`, and, for
a seed actor, against the domain's list of what the seed may not do.

## Context and problem statement

An ephemeral environment seeds itself ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
with no secret of its own ([D-118](0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md)).
An application's data is its contracts' events, and only a command or a recording (`record/3`)
writes one, so the seed that ehos_app's template writes records sample facts through
`EhosContract.dispatch/3` ([ehos-tools#631](https://github.com/EmpoweredHouse/ehos-tools/issues/631)).
It acts as a `:system` actor of the domain, `:sample_data`. The engine lets a `:system` actor issue
a command only where the command names it in `by:` (D-43, point 1; `named/3` in
`EhosContract.Dispatcher`), so every command the seed issues reads `by: [:clerk, :sample_data]`.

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

1. What the seed may issue is said in the contract, where its process owner sees it, and what it
   may never issue is refused by the engine, not by the seed module.
2. `by:` and the graph say who acts in the business, and nothing else.
3. A fact the seed wrote stays told apart from a person's.
4. No credential EHOS never issued, and no write around the contract (the seed skill's rules).
5. One change for an application to make, which a check can hold.

## Considered options

1. **A seed actor, a third kind, declared once in the domain** with what it may not do, which the
   engine permits for what a person may do, and no `by:` names.
2. **`:sample_data` stays in `by:`, and the graph hides it**, by an option on the actor.
3. **`:sample_data` stays in `by:`, as today.**

The seed skill already rules out the seed acting as a person through
`EhosContract.Actor.credential/3` (a credential EHOS never issued, written into the log as someone)
and the seed writing the engine's tables (a write around the contract). Neither is considered again.

## Decision outcome

Chosen option: **1, a seed actor declared once in the domain**, because it is the only option that
takes the actor out of `by:` and the graph and also makes the engine, not the seed module, refuse
what the seed must not do. It pays for that with a wider standing permit, below.

1. **The kind.** `actor` takes a third kind beside `:human` and `:system`:
   `actor :sample_data, :seed, "Sample data", not_seeded: [approve_payment: "<why>"]`. A domain
   declares at most one. `not_seeded` names commands and recorded events of the domain's
   contracts, each with why; the exact shape of the option is the library's to settle in
   [ehos_contract#683](https://github.com/EmpoweredHouse/ehos_contract/issues/683).
2. **What dispatch permits.** `EhosContract.Actor.seed/1` builds the actor. `dispatch/3` permits
   it for a command, and `record/3` for an event, that some `:human` actor of the domain may use
   (it has a capability, [D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md)) and
   that `not_seeded` does not name. That is more than any one person may: no credential is asked,
   so no scope narrows it, and it acts in every scope, as a `:system` actor does. It is refused
   `:not_declared`, before the dispatch's transaction and with no row, as a declaration it may not
   use:
   - a query, and a declaration only `:system` actors use;
   - a command whose `actor_is:` keeps it for the person its unit names: the seed is nobody,
     where a `:system` actor passes that check today. Such a command counts as not seeded with no
     entry in `not_seeded`, so the list and the engine cannot disagree.
3. **What the log holds.** The actor's label stays `system:<name>` (`Actor.label/1`), so a seed
   that ran before the move finds its earlier commands by the same idempotency key and label, and
   a replay adds nothing. The seed's facts are told apart by the actor's name, as the domain
   declares it `:seed` in the contract's version each event carries. A domain that drops or
   renames its seed actor leaves its earlier facts marked only by that version. An event the seed
   recorded before the move carries a version that declares the actor `:system`, and is not marked
   as the seed's; no mapping marks it later. The seed's facts exist only where the seed ran, in an
   ephemeral environment or on a developer's database.
4. **What the host receives.** `Supplier.supply/2` and `Entities.fetch/4` receive the seed actor
   as they do any other. Each host says what it supplies and reads for it; the template's
   implementations and both behaviours' documentation say so.
5. **What the check holds.** `mix ehos_contract.check` refuses a seed actor named in any `by:` (a
   command's or a query's) or `recorded_by:`, a second seed actor, and a `not_seeded` name that is
   no declaration of the domain.
6. **What the graph draws.** No edge from the seed actor. The domain's panel names it once, with
   its `not_seeded` list and the reasons, and says that what reactions issue after a seeded fact
   is not held to the list; a command's panel says whether the seed may issue it.
   The graph document gives the actor `actor_kind: "seed"`, a value the format's schema gains.
7. **The seed's own guard stays.** EHOS runs the seed only in an ephemeral environment (D-98), and
   the seed module refuses where `EHOS_ENVIRONMENT` names a production environment. The engine does
   not learn about environments for this; that is a trade-off, below.

### Consequences

- Good, because `by:` and the graph show the business again: in a domain of four commands, four
  edges and the actor with the most crossings go.
- Good, because what the seed may never issue moves from a module the engine never reads into the
  contract, where the engine refuses it and the process owner sees it on one panel.
- Good, because a new command a person may issue is seeded with no change to the contract.
- Bad, because that is a standing permit. A command nobody thought to list in `not_seeded`, today's
  or one added later, can be issued as the seed by any of the application's code, in production
  too, where today it needs `:sample_data` in its `by:`. Nothing at run time keeps code other than
  the seed from building a seed actor: the trust is D-43's, as for a `:system` actor, and code
  inside the application can already make up any caller
  ([how a command runs](../architecture/application/how-a-command-runs.md)). What holds the list
  current is the template's seed test, which fails a person's command that is neither seeded nor
  listed; it is the application's own test, which it can change. The check holds only the seed's
  place in the contract, not the list.
- Bad, because the permit ignores scope: a scoped command can be issued as the seed in any scope.
  Commands kept for one named person are refused (point 2).
- Bad, because `not_seeded` limits what the seed issues, not what follows its facts: a policy or a
  process manager that reacts to a seeded event issues what it declares, a listed command
  included. The same holds today. The domain's panel says so beside the list (point 6).
- Bad, because every `Supplier` and `Entities` implementation receives a kind it was not written
  for. One whose catch-all treats it as `:system` reads every tenant's rows for it; one with no
  matching clause raises. Mitigated by the template's implementations and the library's
  changelog, which name the new kind.
- Bad, because the graph document gains a value, `actor_kind: "seed"`. An eh-os pinned to an older
  schema drops the actor's node and its relations (`Ehos.Landscape.Document`, step 6), which hides
  it, as wanted; an older renderer in an application's own pages draws it among the people.
  Mitigated by eh-os and the application taking the `ehos_contract_graph` that knows it.
- Bad, because every application made before moves once: the actor's kind, `:sample_data` out of
  each `by:` and `recorded_by:`, `@not_seeded` into the domain, and every seed step that issues a
  command with `actor_is:` out of the seed, since the engine now refuses it. Once the actor's kind
  is `:seed`, the check names each `by:` and `recorded_by:` to change; the list and the steps are
  moved by hand, and the seed's test fails a step left behind.
- Neutral: a contract's version changes, as for any change to `by:`; its pages and graph change with
  it.

### Confirmation

None exists yet; eh-os-contract writes, in ehos_contract#683:

- dispatch tests: a seed actor issues a command a `:human` actor may issue, in any scope; it is
  refused `:not_declared` for a command `not_seeded` names, for a command only `:system` actors
  issue, for a command whose `actor_is:` names a person, and for a query; its label is
  `system:<name>`, and a step seeded as a `:system` actor of the same name is not issued again once
  the kind is `:seed`;
- check tests: a seed actor in a command's or a query's `by:`, in `recorded_by:`, a second seed
  actor, and an unknown `not_seeded` name are each a finding;
- a graph test: no edge leaves a seed actor, and the domain's panel lists `not_seeded` and says
  that reactions to seeded facts are not held to it.

ehos-tools then changes the seed's test in the template to read `not_seeded` from the domain, so a
new command that is neither seeded nor listed fails it. A command whose `actor_is:` names a person
counts as named in `not_seeded`, as point 2 says, so the test passes it with no entry in the list.

## Pros and cons of the options

### 1. A seed actor declared once in the domain

- Good, because what the seed may never do is in the contract and refused by the engine, `by:` is
  the business, and the seed's facts are told apart by the actor the contract declares.
- Bad, because it is a change to the library's model, its check, its graph document, its hosts'
  callbacks and every application's seed, and the permit is wider and standing (above).

### 2. `:sample_data` in `by:`, hidden by the graph

- Good, because it is cheap and changes no permit: one option on the actor, one filter in the
  renderer.
- Bad, because the contract's source and its pages still carry the actor on every command, and the
  graph would hide what the code says.
- Bad, because what the seed must not do stays in the seed module, unseen by the engine.

### 3. As today

- Good, because nothing changes, and each command's `by:` says on its own whether the seed may issue
  it: no command is seeded unless its contract says so.
- Bad, because the graph and `by:` keep showing an actor that is no part of the business, which is
  what the issue reports.

## More information

Decided under [ehos_contract#683](https://github.com/EmpoweredHouse/ehos_contract/issues/683),
which holds the discussion and the ehos-tools part that follows a release of the library.

Revisit if an application needs a second actor of the same sort (an import that loads a client's
existing data, say): the kind would then be "data the application's own code loads", with one
`not_seeded` list each, and this record is superseded. Revisit too if the engine learns which
environment it runs in: a seed actor refused in production would remove most of the standing
permit's cost.
