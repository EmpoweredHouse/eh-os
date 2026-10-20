---
status: accepted
date: 2026-10-20
decision-makers: [Emil]
consulted: [D-105, D-119]
---

# D-128 · Four eyes on promotions is off unless an installation turns it on, and an installation that had it keeps it

Amends [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md),
which is accepted and is not rewritten. Its rules on who approves, what is recorded and that only
the chart sets four eyes stand; this record changes which way the chart's value points when nothing
sets it.

## Context and problem statement

D-105 turned four eyes on by default: neither the candidate's deployer nor the promotion's
requester may approve it (`self_approval`), and an installation of one person turns it off with the
chart's `governance.promotion.fourEyes: false` (`ehosctl install --no-four-eyes`).

The installations EHOS has today are run by one person. Each of them either has to know to turn
four eyes off when it is installed, or meets `self_approval` at its first promotion and has to keep
a second account bound `ehos.process_owner` only to approve its own promotions. That second account
is not a second person: it is a sign-in more, and the record calls an approval by it four eyes.
The user found this while promoting an application on 20 October 2026, and decided that four eyes
is off unless an installation turns it on.

An installation already running holds four eyes because of D-105's default, not because anyone set
it, and neither Helm nor `ehosctl upgrade` passes a value nobody set. Changing the default alone
would therefore turn four eyes off on such an installation at its next upgrade, without a word.

## Decision drivers

1. What an installation of one person needs works without a setting it has to know about.
2. An upgrade never weakens a control an installation runs with, unless someone says so.
3. Every approval still records whether four eyes held and whether it was a self-approval (D-105).
4. One rule for every way of installing: `ehosctl`, Helm by hand, and the local cluster.

## Considered options

1. **Off for a new installation; an upgrade keeps what the running server has.** When
   `governance.promotion.fourEyes` is not given, the chart reads back what the installation had
   and keeps it; it is off only where the chart sees that the installation is new, and on where it
   cannot tell.
2. **Off everywhere.** The chart's default becomes `false`, and every installation that never set
   it loses four eyes at its next upgrade.
3. **No default.** `ehosctl install` refuses to run without `--four-eyes` or `--no-four-eyes`, and
   the chart refuses to render without the value.

## Decision outcome

Chosen option: **"Off for a new installation; an upgrade keeps what the running server has"**,
because it gives an installation of one person what it needs and changes nothing an installation
already runs with. The user chose it on 20 October 2026.

- **The chart's value.** `governance.promotion.fourEyes` is `true`, `false`, or not given. Given,
  it is what the server runs with, as before.
- **A record of its own.** The chart writes what the server runs with into a ConfigMap,
  `ehos-governance-four-eyes`, kept by an uninstall (`helm.sh/resource-policy: keep`), as it keeps
  the keys it generated. Only the chart reads it.
- **Not given.** The chart asks the cluster (`lookup`), in this order:
  - its record: what the installation was last given or decided, through an upgrade or a
    reinstall alike;
  - no record, an installation from before this one: the `EHOS_PROMOTION_FOUR_EYES` its server
    runs with, or `"true"` for a server from before the setting, whose installation had four eyes
    by D-105's default;
  - neither, the cluster answering, and nothing an earlier installation keeps across an uninstall
    (its session key, or a session key of its own it names, `existingSecret`): a new
    installation, `"false"`;
  - anything else, `"true"`: a render without the cluster, or a reinstall over what an
    installation from before this one kept, where the chart cannot tell what it had. When in
    doubt, it keeps the control rather than drops it.
- **The server.** `Ehos.Promotions.four_eyes?/0` is `false` when `EHOS_PROMOTION_FOUR_EYES` is
  unset, as when the governance plane runs outside the chart.
- **`ehosctl`.** `--four-eyes` and `--no-four-eyes` stay, and say what they did; with neither, an
  installation gets the chart's answer. Its help and the golden path say four eyes is off unless
  turned on.
- **The local cluster and CI's Cluster job** install with `four_eyes: true`, since their closing
  test proves the second person.
- **Unchanged from D-105.** Who may approve when it is on, that the console and the API never
  change it, that each approval records `four_eyes` and `self_approved`, and that the console's
  promotions page says when it is off.

### Consequences

- Good, because an installation of one person promotes without a second account and without a
  setting it had to know to give; each approval is still recorded as a self-approval.
- Good, because an installation that ran with four eyes keeps them through `ehosctl upgrade` and
  `helm upgrade` alike.
- Bad, because a company that installs EHOS for several people gets no second person unless it
  asks for one. Mitigated: `ehosctl install --four-eyes`, the installing guide's "Who approves",
  and the notice on the promotions page while it is off.
- Bad, because a tool that renders the chart without reading the cluster (`helm template`,
  Argo CD) cannot look up the running setting, and renders four eyes on where the value is not
  given, a new installation included. Mitigated: the chart's README says to give the value with
  such tools, as it says of the keys; the side it errs on is the one D-105 chose.
- Good, because the record, not the server's variable, is what an upgrade reads: a change made
  to the variable by hand (`kubectl set env`) does not outlive the next upgrade.
- Bad, because an installation moved to another cluster from a backup, without its record or its
  session key, is new to the chart and runs without four eyes. Mitigated: the promotions page says
  when it is off, and every approval records it.
- Bad, because the chart reads one cluster-wide object, the namespace `kube-system`, to tell a
  render without the cluster from a new installation. Installing EHOS already needs cluster-wide
  rights (its CRDs, its roles), so no installer loses anything.
- Neutral: an installation that wants the other answer than the one it has says so with
  `ehosctl upgrade --four-eyes` or `--no-four-eyes`, as before.

### Confirmation

- The chart's unit tests (`deploy/charts/ehos/tests/four_eyes_test.yaml`): four eyes off for a
  new installation; the record kept, on or off, through an upgrade and a reinstall, and over the
  server's variable; an installation from before kept as its server runs; on for a server from
  before the setting, for a reinstall over what such an installation kept, for a session key of
  its own and for a render without the cluster; and each value given rendered and recorded as
  given.
- `test/ehos/promotions_four_eyes_test.exs`: the server's answer with the variable unset.
- The cluster test of promotion (`test/cluster/promotion_test.exs`) still refuses the requester on
  the local cluster and in CI's Cluster job, which install with four eyes on.

## Pros and cons of the options

### Off for a new installation; an upgrade keeps what the running server has

- Good, because no running installation changes.
- Bad, because the chart's answer depends on the cluster it renders into.

### Off everywhere

- Good, because the chart's answer depends on its values alone.
- Bad, because every installation that took D-105's default loses four eyes at its next upgrade,
  and nothing tells the person who upgrades it.

### No default

- Good, because every installation says what it wants.
- Bad, because it adds a question to every install and fails `helm install` without the value,
  for a setting most installations today answer the same way.

## More information

No issue: decided in the session that promoted the user's application, on 20 October 2026.

Revisit when installations run by several people outnumber those run by one, or when a
requirement (an audit, a regulation) asks for a second person by default.
