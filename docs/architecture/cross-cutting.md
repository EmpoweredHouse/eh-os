# Across the areas

What holds across the seven other areas: where state lives, what has a lifecycle, the properties no
part may break and where each is enforced, what must stay replaceable, and how far the governance
plane is trusted.

Each area describes its own parts. A few questions have no single area for an answer: where a
company's data is kept and what is lost with a server, which rules EHOS never breaks, which parts
could be swapped for a company's own, and what someone who takes over the part of EHOS facing the
internet can reach. This area answers them by linking the areas, not by repeating them.

![The governance plane writes EHOS's objects, writes secrets' values to OpenBao without reading them, signs every credential, reads the logs, and adds to its own audit record; the operator reads the objects and the values and makes each workload, held by admission; numbered connectors for what a compromised governance plane reaches through each](img/trust.svg)

## How it holds together

- **Decisions and data are kept apart.** EHOS keeps decisions and the record of them in its own
  database; each application keeps its data and what happened in it in its own schema; secrets'
  values and logs each have a store of their own. No application reads another's store, and EHOS
  reads none of an application's
  ([where the state lives](cross-cutting/where-state-lives.md)).
- **Decided, then made.** A deployment and its promotion, an environment and a role binding each
  move from state to state in EHOS's database, a decision recorded with its move;
  what the cluster does is the operator's report, read back, never assumed
  ([the things with a lifecycle](cross-cutting/lifecycles.md)).
- **Nine properties.** A change and its event are written together, nothing is declared twice, no
  application reads another's data, and six more; for each, what enforces it, what tests it and
  where it does not hold yet ([what holds everywhere](cross-cutting/properties.md)).
- **What an application depends on is its contract, its `ehos.yaml` and its credentials**, never
  the implementation behind them, so the parts EHOS runs on are meant to be swapped without touching
  an application ([what must stay replaceable](cross-cutting/replaceable-seams.md)).
- **The part facing the world changes nothing itself.** The governance plane writes EHOS's objects
  and secrets' values, reads no secret but those given to its own pods and nothing in OpenBao, and
  returns no value through any interface ([its trust
  boundary](cross-cutting/governance-plane-trust.md)).
- **Every path in, inside and out, on one map.** The provider's firewall admits SSH from the
  installation administrator, HTTP and HTTPS from anyone, and DNS with public certificates; network
  rules and proxies hold what crosses inside and what leaves, and the page names the paths that
  nothing holds ([the network and its boundaries](cross-cutting/network.md)).
- **Each trust boundary, from the attacker's side.** What EHOS protects, who could attack it, and
  for each boundary what crosses it, what guards it and which test shows the guard holds, or that
  none does. A change that touches a boundary is reviewed against its row. An audit of the whole
  model on a schedule waits for its procedure ([the threat model](cross-cutting/threat-model.md)).

## What it does not protect against

- **A compromised governance plane.** It signs every credential and writes what the operator makes,
  so it reaches every application's data and secrets, reads every log, pushes the oldest out by
  filling the disk, and adds rows to its own record under any person's name. What it writes to the
  cluster is recorded nowhere but in logs it can flood ([its trust boundary](cross-cutting/governance-plane-trust.md)).
  Nothing contains it yet ([containing it](cross-cutting/governance-plane-containment.md)).
- **Those who reach as far**: a compromised operator; cert-manager, its cainjector and
  CloudNativePG's operator, which read every secret in the cluster; an ingress controller not yet
  confined to its own namespace and the addresses'; and the installation administrator ([others who
  reach as far](cross-cutting/governance-plane-trust.md#others-who-reach-as-far)).
- **Losing the server.** Nothing backs up an application's database that EHOS runs. EHOS's own
  database is copied, and OpenBao backed up, only by hand, and no command restores the copy yet. An
  application's data on a [database outside the installation](operation/resources-and-schemas.md#a-database-outside-the-installation) is not on the
  server, and its provider backs it up, as the company sets it. An uninstall keeps EHOS's database, the databases of applications that EHOS runs and
  OpenBao; deleting them after it is a deliberate act
  ([where the state lives](cross-cutting/where-state-lives.md#what-is-lost-with-what)).
- **A property claimed but not tried.** Most of the nine are tested more narrowly than the test plan
  says, and two hold only in part
  ([what holds everywhere](cross-cutting/properties.md)).

## Concepts

<!-- generated: area cross-cutting -->

| Concept | Maturity |
| --- | --- |
| [Where the state lives](cross-cutting/where-state-lives.md) | Built |
| [The things with a lifecycle](cross-cutting/lifecycles.md) | Built |
| [What holds everywhere, and where it is enforced](cross-cutting/properties.md) | Built |
| [What must stay replaceable](cross-cutting/replaceable-seams.md) | Decided |
| [The governance plane's trust boundary](cross-cutting/governance-plane-trust.md) | Built |
| [Containing a compromised governance plane](cross-cutting/governance-plane-containment.md) | Idea |
| [The network and its boundaries](cross-cutting/network.md) | Built |
| [The threat model](cross-cutting/threat-model.md) | Decided |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, or departs from it as a record allows, its page says how.

## Where the rest is

- How each property and failure is tested, and what no test tries yet:
  [TESTING.md, A.1](../TESTING.md#a1-the-nine-properties).
- What is still undecided, and what it blocks: [ADR.md](../ADR.md#known-gaps).
- What the chart installs, and what it keeps on uninstall: the chart's
  [README](../../deploy/charts/ehos/README.md).
- Backing up and restoring an installation: [INSTALLING.md](../INSTALLING.md).
