# What a contract declares

<!-- generated: concept contract-declarations -->

**Maturity:** [Built](../../evidence/stage-6.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-15](../../ADR.md#d-15), [D-18](../../ADR.md#d-18), [D-21](../../ADR.md#d-21), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md), [D-204](../../adr/0204-a-domain-declares-its-seed-actor-once-which-may-issue-what-any-of-its-people-may-except-what-the-domain-names-and-no-command-names-it-in-by.md), [D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)

**Known gaps:** [G-9](../../ADR.md#g-9), [G-15](../../ADR.md#g-15)

<!-- /generated -->

A contract is written in ehos_contract's language, inside the application, and says what the
business agreed in a form code can be held to. EHOS reads one thing from it: what may be granted.

## What it says

- **The domain**: its parts, the people and systems that act in it, the personal data it holds, the
  outside systems it depends on. An application has one domain or several; one of them has the
  application's name in EHOS, and only that one publishes (ehos_contract's `EhosContract.Auth`
  refuses to start otherwise).
- **What decides.** Units that hold state and the rules that guard it: each **command** a unit
  accepts, who may issue it, the **events** it records, and the reasons it refuses; the invariants
  that must always hold, each with an example of a refusal; the states a thing moves through.
- **What reacts.** Policies, effects on outside systems, and longer-running reactions to events.
- **What is read.** Read models and the **queries** over them, with who may ask.
- **What is observed.** A **recording**: an event a person observed rather than decided, and who may
  enter it ([D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)).
- **What crosses to another application.** Integration events published under the domain's name, and
  the subscribed events it takes from another application, by their published names.
- **Examples**: scenarios, each a history and the outcome it must give, which become tests.

A **process** is declared in a module of its own: the stages it runs through, across one or several
contracts, the promises it keeps and by when, and the role accountable for it
([who gets told](../evidence/who-gets-told.md)).

The target is that the domain declares once the actor its seed acts as, and what it may not
issue, so that no command names that actor among who may issue it. It adds no capability. It lets
the seed issue every other command or recording a person may, in every scope. It never lets the seed
issue a command kept for the person its unit names. What reactions to its facts issue is not held to
the list
([D-204](../../adr/0204-a-domain-declares-its-seed-actor-once-which-may-issue-what-any-of-its-people-may-except-what-the-domain-names-and-no-command-names-it-in-by.md)).
The same declaration lists the events only a system records that the seed may record, each with a
reason. The check accepts only an event that rests on a system the domain declares inbound. It
trusts that declaration
([D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)).

## What EHOS takes from it

EHOS takes the **capabilities** and **roles**, through the
[application manifest](application-manifest.md):

- **A capability for each declaration a person may act on**: a command, a query or a recording whose
  declaration names a human actor, named `<application>.<declaration>` ([D-15](../../ADR.md#d-15), [D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). It is
  derived, never written by hand.
- **A role for each human actor**, holding the capabilities that actor may use.
- **Only under its own name.** An application declares only within its own namespace; the engine
  refuses anything else when it compiles, and EHOS refuses a manifest whose names are not the
  application's.

Who may then use them is decided in EHOS, by role bindings, and enforced in the application, by the
engine, from the credential ([where a permission stops something](../authority/enforcement-points.md),
[D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).

## What EHOS does not check

- **That a capability stands for a real declaration.** EHOS checks a manifest's names and shape,
  not that a contract declares them; that rests on the generator
  ([roles and capabilities](../authority/roles-and-capabilities.md)).
- **Which kind of principal a declaration names.** A capability says which kinds of actor may use it;
  EHOS shows that and enforces nothing of it.

## Where what runs falls short

- **Narrowing to rows is declared but not granted.** A command or query a contract narrows to some
  rows is refused through EHOS, because EHOS issues no grant that carries the narrowing
  ([#94](https://github.com/EmpoweredHouse/eh-os/issues/94), [G-9](../../ADR.md#g-9)).
- **The seed's list of inbound facts is not built.** The engine that EHOS pins lets a domain declare
  its seed actor and what it may not issue. It does not let the domain list the events only a
  system records that the seed may record
  ([D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)).
- **No rule comes from the company.** The target is a layer of rules a company sets once, above
  every contract and owned by whoever is accountable for the standard, that each contract inherits
  rather than restates ([D-21](../../ADR.md#d-21)). Nothing implements it, and its shape is not
  designed ([G-15](../../ADR.md#g-15)).

## Where the detail is

The contract's language: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract). The manifest it becomes:
[manifest.md](../../manifest.md).

Part of [The agreement](../agreement.md).
