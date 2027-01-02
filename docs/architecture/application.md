# The application

One application, from the inside: what kind of workload it is, what it owns, what it is given when it
starts, how a command runs in it, and how it is reached.

An application is the company's own software, built from its contract with ehos_contract and
deployed by EHOS. It owns a schema in each environment and keeps its own log of what happened. What it
needs is given when it starts, and EHOS's public keys are fetched at start and every five minutes, the last set kept, so a running
application checks calls without EHOS; signing in and renewing a credential still need it. It decides every call itself,
from the credential the caller carries, and records each decision. EHOS makes it reachable, keeps
what it logs, and never reads its database or decides its calls.

![Inside an application: a request with a credential is checked against EHOS's keys, the engine decides who may and records the decision, the hand-written decision checks the contract's rules, and the events are written to the application's log in one transaction; reactions run in the transaction or after it commits; numbered connectors for each step](img/command.svg)

## How it holds together

- **It owns its data.** Its schema is its own. No other application reads it, and EHOS does not read
  it. A person whom a role binding allows can read it, or write its rows, through a
  [data session](operation/data-sessions.md) ([D-116](../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md), [D-02](../ADR.md#d-02), [D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)).
- **It decides alone.** Every call is decided in the application, by the engine, from the credential:
  who may, then what the rules allow ([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **What happened is written with the change.** The events a command records and the change are one
  transaction, in the application's own log ([D-03](../ADR.md#d-03)).
- **It is given what it needs.** What it needs to run is given when it starts, and the keys it
  checks credentials with are fetched again every five minutes and the last set kept, so a running application decides calls while EHOS
  is down, until the credentials its callers carry expire ([D-56](../adr/0056-what-a-workload-is-given-at-start.md)).
- **It is reached by name, not by place.** Each public entry has one address under its environment,
  with its own certificate ([D-55](../adr/0055-operator-realises-environments-and-deployments.md), [D-62](../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)).
  In a production environment, a public entry can instead answer at a mapped domain, which a person
  makes in the console and the governance plane gives to the cluster once its DNS agrees
  ([reachability](application/reachability.md)).

## What it does not protect against

- **Its own code and image.** The engine trusts the caller the application's code hands it, and the
  image's migrations run as the schema's owner
  ([how a command runs](application/how-a-command-runs.md),
  [what it owns](application/ownership-and-schema.md)).
- **Anyone who can reach the installation.** Every public entry is open to them, and an application
  is the only thing that refuses a call ([reachability](application/reachability.md)).
- **Its neighbours.** Within an environment every workload reaches every other on the network, but
  for a utility service, which opens no connection to the others and is reached only by the
  applications whose service agreement holds, and
  applications on one database instance can stall each other ([#577](https://github.com/EmpoweredHouse/eh-os/issues/577)).
- **A copied credential**, honoured until it expires, and a copied session, honoured until the
  sign-in ends at EHOS, seen at the next renewal, or after the installation's absolute limit,
  twelve hours unless it sets another ([D-113](../adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md)).

## Concepts

<!-- generated: area application -->

| Concept | Maturity |
| --- | --- |
| [Kinds of workload](application/workload-kinds.md) | Built |
| [What a workload owns, and its schema](application/ownership-and-schema.md) | Built |
| [How a command runs](application/how-a-command-runs.md) | Built |
| [What a workload is given at start](application/given-at-start.md) | Built |
| [Reachability and exposure](application/reachability.md) | Built |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, or departs from it as a record allows, its page says how.

## Where the rest is

- The engine and its language: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).
- What a workload asks for: [`ehos.yaml`](operation/ehos-yaml.md).
- The application template: [the application template](platform/application-template.md).
- How applications talk to each other: [The system of applications](system.md).
