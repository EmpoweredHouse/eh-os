# How a command runs

<!-- generated: concept how-a-command-runs -->

**Maturity:** [Built](../../evidence/stage-4.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-03](../../ADR.md#d-03), [D-34](../../adr/0034-verifier-in-ehos-contract.md), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-204](../../adr/0204-a-domain-declares-its-seed-actor-once-which-may-issue-what-any-of-its-people-may-except-what-the-domain-names-and-no-command-names-it-in-by.md), [D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)

**Known gaps:** [G-2](../../ADR.md#g-2), [G-3](../../ADR.md#g-3), [G-9](../../ADR.md#g-9)

<!-- /generated -->

A command is decided entirely inside the application, by ehos_contract's engine, from the
credential the caller presents. EHOS issued that credential and takes no part in deciding; what the
application logs of a request reaches the log store EHOS keeps
([logs and telemetry](../operation/logs-and-telemetry.md)).

![Inside an application: a request with a credential is checked against EHOS's keys, the engine decides who may and records the decision, the hand-written decision checks the contract's rules, and the events are written to the application's log in one transaction; reactions run in the transaction or after it commits; numbered connectors for each step](../img/command.svg)

## From a request to an event

1. **It arrives** at a route derived from the contract, named by the capability, or from one of the
   application's own pages for a person signed in.
2. **Who is calling.** The credential is checked against EHOS's keys, which the application keeps,
   for its own audience, and for a lifetime it accepts. A credential that does not check is refused
   without a record ([D-34](../../adr/0034-verifier-in-ehos-contract.md); [credentials and keys](../authority/credentials-and-keys.md)).
3. **Who may.** The engine asks whether the credential grants this capability, and narrows it to
   rows where the contract says so. Every answer, allowed or refused, is a row in the application's
   own record, written by ehos_contract's verifier, which the application template makes the
   authorizer, before anything else happens ([D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md)). The engine checks an allowed answer again, so an
   authorizer an application configures instead can narrow a grant but never widen it; it records
   only what it writes itself.
4. **What the fields say.** The fields are checked against the contract; a command that creates
   something with an identity the engine generates must carry a key that makes repeating it safe,
   and a repeat of an accepted command returns its first outcome.
5. **What the rules say.** The engine reads the unit's history, folds it into its state, and calls
   the decision a person wrote. The decision returns the events it would record, or the rule that
   refuses the command. An event the command does not declare, or a rule the contract does not name, is
   a defect: nothing is appended.
6. **One transaction.** The events are appended to the application's log, each with the command that
   caused it, who acted and the contract's version, and what became of the command is recorded with
   them ([D-03](../../ADR.md#d-03)). Two commands on the same thing at once cannot both win: the second is tried again.
7. **Reactions.** Those the contract runs in the transaction run before it commits: read models
   updated, policies issuing further commands, effects whose failure undoes everything. The rest run
   after it commits: effects on outside systems retried as jobs, reactions that follow the log, and
   what the application publishes, handed to the relay.

A command refused for who is calling, or by a rule, changes nothing. A command that fails on a
defect leaves a record that it failed, never its message.

## Queries and recordings

- **A query** is checked the same way and answered from a read model; it records nothing but the
  decision. The rows it answers are held to the grant's narrowing.
- **A recording** is an event a person observed, entered with no decision of its own: who may enter it
  is checked, and it is appended.

## What the application's own code may do

A command from the application's own code, a reaction or a system the domain names, is not asked of
the credential: it is held to what the contract says that actor may issue, and a refusal leaves no
row.

The target is that the actor an application's seed acts as is held instead to its domain's list
of what it may not issue. It may issue every other command or recording a person may, in every
scope, never one kept for the person its unit names
([D-204](../../adr/0204-a-domain-declares-its-seed-actor-once-which-may-issue-what-any-of-its-people-may-except-what-the-domain-names-and-no-command-names-it-in-by.md)).
The engine refuses that actor, with no row, in any process except the seed run. The operator marks
the seed run only in the seed's container of an ephemeral environment. Outside EHOS, on a developer's
machine and in tests, the application's configuration may allow it
([D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)).

## What it does not protect against

- **The application's own code.** The engine trusts the caller the host hands it: code inside the
  application can make up any caller and pass the gate. The decision rows are the application's to
  change
  ([EmpoweredHouse/ehos_contract#334](https://github.com/EmpoweredHouse/ehos_contract/issues/334)).
- **The seed's permit.** It covers every command a person may issue that the list leaves out, one
  added later included. Only the application's own seed test keeps the
  list complete. What reactions to a seeded fact issue is not held to the list. A host that treats
  the seed as a system actor reads every tenant's rows for it
  ([D-204](../../adr/0204-a-domain-declares-its-seed-actor-once-which-may-issue-what-any-of-its-people-may-except-what-the-domain-names-and-no-command-names-it-in-by.md)).
  The mark of the seed run is a variable in the process's environment. Code inside the application
  can set it on purpose and then act as the seed, in production too. The engine stops a mistake,
  not the application's own code
  ([D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)).
- **A credential copied.** It is a bearer token: whoever holds it acts as its person, in that
  application and environment, until it expires.
- **A flood of commands.** Nothing limits how many a caller sends ([G-19](../../ADR.md#g-19)).

## Where what runs falls short

- **Narrowing to rows is refused through EHOS.** The engine enforces it, and EHOS issues no grant
  that carries it, so a narrowed command or query is refused
  ([#94](https://github.com/EmpoweredHouse/eh-os/issues/94), [G-9](../../ADR.md#g-9)).
- **No application calls another as itself**, and acting for a person in another application is
  not designed beyond pages using that person's own credential ([G-2](../../ADR.md#g-2), [G-3](../../ADR.md#g-3)).
- **The seed acts in every process.** The engine that EHOS pins has the seed actor, but EHOS gives
  no mark of the seed run and the engine does not require one. Today any of the application's code
  can act as the seed, in production too, and the seed cannot record a listed inbound fact
  ([D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)).
- **What is published reaches nowhere** outside the application yet
  ([how an event crosses a boundary](../system/event-delivery.md)).

## Where the detail is

The engine, its dispatch and its tables:
[ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract). What a
refusal says: [refusals.md](../../refusals.md).

Part of [The application](../application.md).
