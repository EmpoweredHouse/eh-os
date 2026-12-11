---
status: accepted
date: 2026-12-10
decision-makers: [Emil]
consulted: [D-204, D-98, D-118, D-73, D-43, "EmpoweredHouse/ehos_contract#683"]
---

# D-221 · The seed actor acts only in the seed run EHOS starts, and may also record the inbound facts its declaration lists

Amends [D-204](0204-a-domain-declares-its-seed-actor-once-which-may-issue-what-any-of-its-people-may-except-what-the-domain-names-and-no-command-names-it-in-by.md)
on two points, which D-204 keeps accepted and does not rewrite:

- point 2 refuses the seed "a declaration only `:system` actors use". This record lets the seed
  record such an event when its own declaration lists it and the event rests on an inbound external
  system;
- point 7 and the first "Bad" consequence leave the seed's permit standing in production, held by
  trust and the seed module's own guard. This record has the engine refuse the seed actor in any
  process that is not the seed run EHOS starts, which D-204's "More information" names as the
  condition to revisit it.

## Context and problem statement

D-204 took the seed out of `by:` and `recorded_by:` so the contract graph shows the business. Two
gaps remain, and a first application found both when it planned its move to the seed actor.

**The seed cannot record an inbound fact.** The seed may issue a command, and record an event, that
a person of the domain may use (it has a capability,
[D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md)). An event that only `:system`
actors record has no capability, so the seed is refused it (`seeded/4` in
`EhosContract.Dispatcher`). That was on purpose: such an event is often the outcome of an effect,
and a seed that may record "mail sent" writes a fact with no send behind it (the comment on
`Model.capabilities/1`). But some of these events are the facts an ephemeral environment needs
most. An application that receives invoices from a national e-invoicing system records each one as
an event that only its fetch job records (`recorded_by: [:fetch]`, `depends_on:` the external
system). A preview
([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md))
reaches no such system, so the seed must make the invoices up, and every later step of the sample
starts from them. Under D-204 the application keeps a `:system` actor for previews in that event's
`recorded_by:`, which is the edge D-204 removed. In the first application, 26 of the 27 places that
name its sample actor are commands a person may issue, and one is an inbound fact of this kind.

**The seed's permit is not limited to the seed.** The seed acts in every scope, with no
`Authorizer`, for every command a person may issue that `not_seeded` does not list. Any of the
application's code can build `EhosContract.Actor.seed/1`, in production too: a controller, a job,
a mistaken refactor. What keeps it to the seed today is the seed module's own refusal of a
production environment, a convention in the application's guidelines, and review. The operator
already runs the seed only in an ephemeral environment (`Ehos.Operator.DeploymentController.Target`,
D-98's second check), as an init container named `seed`, but nothing tells the engine which process
that is. EHOS gives that container `EHOS_SEED_PROFILE` only when its template names a profile
(`Ehos.Operator.Workload`), so no setting today marks every seed run.

## Decision drivers

1. The seed actor writes sample data in the seed run and nowhere else: not in production, not in
   the application's serving processes of an ephemeral environment.
2. No edge on the graph from an actor that exists only for previews (D-204, driver 2).
3. The seed never writes a fact that a step of the application itself should have caused: no "mail
   sent" with no send, no "document read" with no read.
4. What the seed may record beyond a person's permit is said in the contract, one name at a time,
   where the process owner sees it.
5. A seed that ran before the change replays to the same commands and events (D-204, point 3).
6. A check or the engine, not a convention, holds drivers 1 and 3. A developer adds one line to the
   domain and nothing else to seed.

## Considered options

For the inbound facts:

1. **The seed's declaration lists the inbound facts it may record**, each with why, and the check
   holds each to an event that rests on an inbound external system.
2. **The seed may record every event that only `:system` actors record and that rests on an
   external system**, unless `not_seeded` names it.
3. **As D-204: the application keeps a `:system` actor for previews** in those events'
   `recorded_by:`.

For where the seed may act:

A. **EHOS marks every seed run, and the engine refuses the seed actor in a process without the
   mark**, unless the application's configuration allows it outside EHOS (a developer's machine,
   the test suite).
B. **The engine refuses the seed where `EHOS_ENVIRONMENT` names a production environment**, as the
   seed module does today.
C. **As D-204: trust and the seed module's own guard.**

## Decision outcome

Chosen options: **1, an explicit list on the seed's declaration**, because it is the only option
that removes the last edge and still refuses, by a check, the facts the seed must never make up; and
**A, a mark on the seed run that the engine requires**, because it is the only option that also
keeps the seed out of an ephemeral environment's serving processes, and it needs no list of
production environments that the application keeps.

1. **The list.** The seed actor takes a second list beside `not_seeded`:
   `actor :sample_data, :seed, "Sample data", records: [invoice_received: "<why>"]`. Each name is a
   recorded event of the domain's contracts, with why the seed stands in for its source. The exact
   name of the option is the library's to settle, as D-204 left `not_seeded`. A domain with no such
   fact writes nothing more than D-204 asks.
2. **What the check refuses in the list.** `mix ehos_contract.check` refuses a name that:
   - is no recorded event of the domain (a typo, or a rename);
   - is a command, or an event a person may record (the seed may already record it, D-204 point 2);
   - names no `depends_on:` external system, or one whose `direction` is not `:inbound`;
   - is also in `not_seeded`.

   The third rule keeps out the systems the domain declares as sending or both ways, where the
   outcome of an effect comes from (a mail sent, a document read) (driver 3). It trusts that
   declaration, which the domain already must give, and it does not tell an inbound fact from the
   outcome of an effect that calls an inbound system: the list, one name at a time, does.
3. **The mark.** The operator gives the `seed` container of a workload, and no other container, a
   variable set to `true` that says it is the seed run, whether or not its template names a
   profile. The mark is that value alone: the variable unset, `false` or any other value is no
   mark. Every other container that runs the application's image gets the variable as `false`,
   so an `ENV` that the image sets cannot mark a serving process or a migration. It covers
   the whole process of that container, and anything its command starts. Its name starts with
   `EHOS_`, so that no secret an application declares can carry it into a serving container:
   `Ehos.Cluster.SecretStore.name?/1` refuses a secret's name under that prefix. The rest of the
   name is `EHOS_SEED_RUN` (EmpoweredHouse/eh-os#2328); `EHOS_SEED_PROFILE` stays as it is. The operator
   already refuses a seed outside an ephemeral environment, so the mark exists only there.
4. **What the engine refuses.** `dispatch/3` and `record/3` refuse the seed actor, before the
   transaction and with no row, in a process that has no mark, with a refusal of its own that says
   the seed acts only in the seed run. The application's configuration may allow the seed outside
   EHOS, for `mix ecto.setup` on a developer's machine and for its tests; ehos_app's template allows
   it in `config/dev.exs` and `config/test.exs` only, and its production configuration never.
   Where EHOS runs the application, the mark decides, whatever the configuration says. The engine
   knows that EHOS runs it by `EHOS_ISSUER`, which the operator gives every container of a workload
   (`Ehos.Operator.Workload`) and a developer does not set. It is not `EHOS_ENVIRONMENT`, which a
   developer sets to run the seed on their own machine (the sample-data skill of ehos-tools). The
   engine reads both variables from the operating system's environment of the process, never
   through the application's configuration, so a configuration cannot hide them; the library tests
   this through a seam of its own, without changing the process environment of its tests.
5. **What the list permits.** In the seed run, `record/3` permits the seed an event its list names,
   in every scope and with no `Authorizer`, as D-204 point 2 does for a person's. A command still
   needs a capability, and a query is still refused.
6. **What the log holds.** The label stays `system:<name>`, so a seed that recorded these events as
   a `:system` actor of the same name replays to the same rows (driver 5).
7. **What the graph draws.** Still no edge from the seed. An event's panel says the seed may record
   it, with the reason from the list; the seed's panel lists them beside `not_seeded`, and says the
   seed acts only in the seed run of an ephemeral environment. The graph document gives the event a
   key that says so, and `graph.v1.json` gains it.

### Consequences

- Good, because the seed's permit no longer stands in production: code that builds a seed actor
  outside the seed run is refused by the engine, not by convention. D-204's first "Bad"
  consequence shrinks to what a command left out of `not_seeded` lets the seed run itself do in an
  ephemeral environment.
- Good, because the last edge of a preview actor goes: the graph of a domain with a seed draws no
  actor that exists only for previews.
- Good, because an application keeps one name for its sample data in the log, the seed's, so a move
  to the seed actor relabels nothing and no preview records a fact twice.
- Good, because every fact the seed makes up beyond a person's permit is listed with why, on the
  seed's panel and on the event's.
- Bad, because the mark is a variable in the process's environment, and code inside the application
  can set one. The engine guards against a mistake, not against the application's own code acting
  on purpose; that trust is D-43's, as for any actor the application builds
  ([how a command runs](../architecture/application/how-a-command-runs.md)).
- Bad, because the configuration that allows the seed outside EHOS is one more setting to keep out
  of production. Mitigated by the mark deciding wherever EHOS runs the application, and by the
  template placing the setting in the development and test configuration only.
- Bad, because the permit of the list grows: in the seed run, the seed may record a fact that no
  person may record. It is bounded by the list, which the application writes, and by the inbound
  rule, which the check holds.
- Bad, because the inbound rule trusts the external's `direction`. A system declared `:inbound`
  whose events an effect also records would let the seed make up those outcomes. Mitigated by the
  direction being part of the domain the process owner reviews, and by the list naming each event.
- Bad, because an inbound fact from a `:bidirectional` system (a bank whose API both sends and
  receives) cannot be listed. The application then keeps option 3 for that event, or the rule is
  revisited (below).
- Bad, because three repositories change in order: eh-os gives the mark, ehos_contract refuses
  without it and gains the list, and ehos_app's template sets the development and test
  configuration. An application that takes the library before its EHOS gives the mark has its seed
  refused in every ephemeral environment. Mitigated by the library's changelog naming the eh-os
  version that gives it, and by eh-os releasing first.
- Bad, because the graph format changes again. An eh-os pinned to an older `graph.v1.json` drops
  the keys it does not know (`Ehos.Landscape.Document`, step 6), so its console shows the seed with
  no listed facts and no event says the seed may record it. Nothing is refused and no edge appears.
  Mitigated by eh-os moving its pin of `ehos_contract_graph` when the library is released.
- Bad, because a scenario still cannot act as the seed: rule S7 and `ScenarioCase` accept only an
  actor a declaration names, and this record names none. The application's seed test, a run against
  a database, remains the proof of what the seed may do. A scenario for the seed is a separate
  change to ehos_contract.
- Neutral: a domain's version changes when its seed's list changes, as for `not_seeded`.

### Confirmation

None exists yet; each repository writes its part under the issue that builds this:

- eh-os: an operator test that the `seed` container of a seeded workload carries the mark with
  and without a profile, and that the migration and serving containers do not;
- ehos_contract, dispatch tests: the seed is refused, with no row, in a process with no mark and no
  configuration that allows it, and in a process that EHOS runs (`EHOS_ISSUER` set) with no mark,
  even where the configuration allows it, the mark set to `false` included; it is allowed where only `EHOS_ENVIRONMENT` is set and the
  configuration allows it, as on a developer's machine; in the seed run it records an event its list names
  that only a `:system` actor records, and is refused `:not_declared` for such an event the list
  does not name; its label is `system:<name>`, and an event recorded as a `:system` actor of the
  same name is not recorded again once the kind is `:seed`;
- ehos_contract, check tests: each of the four refusals in point 2 is a finding, among them an
  event that rests on a `:bidirectional` external;
- ehos_contract, a graph test: no edge leaves the seed, and the event's panel and the seed's panel
  show the listed fact with its reason;
- ehos-tools: the template's seed test reads the list, the template's production
  configuration does not allow the seed, and the sample-data skill and the template's `run/0` run
  the seed on a developer's machine with the development configuration, and do not set the mark.

## Pros and cons of the options

### 1. An explicit list on the seed's declaration

- Good, because nothing is permitted that the contract does not name, and the check refuses an
  effect's outcome by the external's direction.
- Bad, because it is another change to the library's model, check, dispatch and graph format, and a
  second list on the seed to keep current.

### 2. Every system-only event that rests on an external, unless `not_seeded` names it

- Good, because the application lists nothing: the facts are seeded by default.
- Bad, because the default includes an effect's outcome. In the first application that is five
  events (two mails sent or failed, a digest sent or failed, a document read), each a fact with no
  act behind it unless someone remembers `not_seeded`. It reverses D-204 point 2 instead of
  amending it.
- Bad, because the graph would show none of it: the seed's permit for events appears nowhere.

### 3. A `:system` actor for previews in the event's `recorded_by:`

- Good, because it needs no change to the library.
- Bad, because it keeps the edge D-204 removed, for the facts a preview needs most.
- Bad, because the application's sample data acts under two names in the log, and moving a recording
  from the old `:system` actor to the new one relabels it: a preview seeded before the move records
  its sample facts a second time on its next start.

### A. A mark on the seed run that the engine requires

- Good, because the seed acts only where EHOS runs the seed: not in production, and not in an
  ephemeral environment's serving processes, whose pods take requests.
- Good, because the application keeps no list of environments, and the developer writes nothing
  for it beyond what the template gives.
- Bad, because it needs a change in eh-os and a configuration for running outside EHOS.

### B. The engine refuses the seed where `EHOS_ENVIRONMENT` names a production environment

- Good, because it needs no change in eh-os.
- Bad, because the engine must learn which environments are production, from a list the
  application keeps, as the seed module does today; a new production environment left off that
  list is unguarded.
- Bad, because the seed stays allowed in every process of an ephemeral environment, the serving
  ones included.

### C. As D-204

- Good, because nothing changes.
- Bad, because the permit stands in production, held by convention and review, which is what the
  first application's owner asked to remove.

## More information

No issue yet: ehos_contract opens one to build this once the record is accepted, and links it here;
the eh-os and ehos-tools parts follow it.

The review that found the inbound-fact gap ran two read-only reviewers against each other over the
first application's move to the seed actor: one hunted defects, one defended the design, and every
finding that survived was checked in the code. It found that a move under D-204 alone relabels the
inbound facts (`idempotent/2` in `EhosContract.Dispatcher` matches the key with the actor's label),
that option 2 would let the seed record an effect's outcome, and that no scenario can act as the
seed. The standing permit was raised by the application's owner afterwards, as a requirement: the
seed provides sample data in an ephemeral environment and nothing else.

Revisit if an application needs to seed an inbound fact from a `:bidirectional` system: the rule
would then need a declaration that marks an event as received rather than caused, which the
contract does not have today. Revisit the mark if EHOS gives the seed run an identity of its own
(a credential for the run), which would replace a variable with something the application's code
cannot set.
