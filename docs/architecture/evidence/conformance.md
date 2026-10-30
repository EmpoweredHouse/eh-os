# Declared against observed

<!-- generated: concept conformance -->

**Maturity:** [Open](../../ADR.md#g-18) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-05](../../ADR.md#d-05), [D-06](../../ADR.md#d-06), [D-09](../../ADR.md#d-09), [D-13](../../ADR.md#d-13), [D-21](../../ADR.md#d-21)

**Known gaps:** [G-7](../../ADR.md#g-7), [G-12](../../ADR.md#g-12), [G-18](../../ADR.md#g-18)

<!-- /generated -->

**Conformance** is the comparison of what a contract declared with what the application's log shows
happened. It is the product: nothing reads the implementation, only the contract and the record of
what was done ([D-05](../../ADR.md#d-05)). A breach found at run time is a finding for a person, never a red build
([D-06](../../ADR.md#d-06)).

It is also what a certification would rest on. The ambition is an environment that a
certification body certifies once, whose applications are shown to meet the same standard through
the rules their contracts inherit ([D-21](../../ADR.md#d-21)), with EHOS producing the evidence an
auditor asks for and never the certification itself. Whether a certification body accepts that an
application inherits the environment's standing is not known ([D-09](../../ADR.md#d-09)).

What runs today: eh-os-contract computes the comparison inside an application, when someone asks
for it. Nothing in EHOS asks, keeps or shows it.

## What the comparison says

For a contract or a process, over a period, from the application's own database:

- **what happened as agreed**: each path through the contract, and how often it was taken;
- **what never happened**, kept apart from **what has not happened yet**, because work is still
  waiting, and from **what was tried and failed** ([D-13](../../ADR.md#d-13)). An empty period lists nothing as never
  taken;
- **what happened that was never agreed**: an event no declared command records. Most of it never
  happens, because the engine refuses at the moment of acting an event its command does not declare;
- **the states things moved through**, against the transitions declared;
- **for a process**: each run, how long it took against its deadline, and each promise as kept,
  broken, still open, or suspended because an outside system it depends on was down.

Each report says which version of the engine computed it, and a contract's report the contract's
version in force and how many of its events came from earlier versions, so two reports can be told
apart ([G-12](../../ADR.md#g-12)).

## Where it runs

Inside the application, in its own runtime, reading only its own database: a developer's command prints
it, and eh-os-contract's web package can serve it from the running application. Nothing schedules it or keeps a report.

## Where what runs falls short

- **EHOS has no part of it.** No application on EHOS serves the report, and the console neither
  reads nor draws it
  ([#567](https://github.com/EmpoweredHouse/eh-os/issues/567),
  [#202](https://github.com/EmpoweredHouse/eh-os/issues/202)).
- **One report per contract or process, at its application's engine's version.** A view across a company's
  applications would need their versions reconciled, and an engine inside EHOS would need their data
  to cross to it, which it must not ([G-18](../../ADR.md#g-18)).
- **What never started cannot be seen.** The application's log cannot say which runs should exist; something
  outside the application would have to ([G-7](../../ADR.md#g-7)).
- **How often it raises a false alarm** has not been measured on a real log.

The word is used for one more thing, the OpenID conformance suite that tests EHOS's sign-in
([signing in to an application](../authority/application-sign-in.md)); it is always named so.

## Where the detail is

The report and its states: [eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract). The drift it is meant to catch:
[TESTING.md](../../TESTING.md).

Part of [Evidence](../evidence.md).
