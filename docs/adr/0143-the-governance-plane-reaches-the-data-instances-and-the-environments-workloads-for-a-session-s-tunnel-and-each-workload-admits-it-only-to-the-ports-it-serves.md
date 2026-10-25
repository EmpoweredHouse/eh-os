---
status: accepted
date: 2026-10-23
decision-makers: [Emil]
consulted: ["#962", D-55, D-116, D-125, D-135, D-136, "deploy/charts/ehos/templates/governance-egress.yaml", "deploy/charts/ehos/templates/ingress-controller.yaml", "Ehos.Operator.Workload.network_policy/2", "Kubernetes NetworkPolicy semantics (networking.k8s.io/v1)"]
---

# D-143 · The governance plane reaches the data instances and the environments' workloads for a session's tunnel, and each workload admits it only to the ports it serves

Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
(the network its tunnel needs) and
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)
(what the governance plane's rule names).

## Context and problem statement

D-116, accepted on 17 October 2026, has a person reach an application's database, or a port the
application serves, through a tunnel in EHOS's API: the governance plane's server pipes each
WebSocket to the instance's read-write service on 5432, or to the application's Service on the
entry's port. Its section "The network" names the side that receives: the data instances admit the
governance plane on 5432, and an environment admits it on each port an application lists in
`serves`.

D-125, accepted two days later, gave the governance plane a rule of its own for the side that
sends. Its pods reach only what that rule names: DNS, the API server, the governance database,
OpenBao, the log store, the egress proxy and the mail relay's port, and whatever an installation
adds in `governance.egress.extraRules`
(`deploy/charts/ehos/templates/governance-egress.yaml`). Its driver 1 says "not another namespace's
pods", and `test/cluster/governance_egress_test.exs` holds it. A Kubernetes connection passes only
when the sender's rules admit it and the receiver's do too, so as the two records stand the tunnel
cannot be built: neither the data instances nor an application's pods are on the governance plane's
list.

Adding the data instances is a line. The application's ports are the question. An application's
`serves` changes with each deployment, and D-125's rule is written once, by the chart, which knows
no application. Read on 23 October 2026, EHOS already solved the same shape once: the ingress
controller's rule reaches every environment's pods on any port, and each workload's own rule,
written by the operator from its `serves` (`Ehos.Operator.Workload.network_policy/2`), admits it only
to its public entries' ports (`deploy/charts/ehos/templates/ingress-controller.yaml`).

## Decision drivers

1. A session's tunnel reaches its target and nothing else on the network: the instance on 5432, or
   a port the application serves, never its health port.
2. What the governance plane can reach stays written in one place, the chart's rule, with no rule
   in EHOS's namespace written at run time.
3. Each object keeps one writer (D-54): the chart writes the governance plane's rule, the operator
   an environment's.
4. Nothing D-136 holds the operator to changes: it still names no address and no new peer for a
   pod's way out.

## Considered options

1. **The governance plane may reach the workloads on any port, and each workload admits it only to
   the ports it serves**, as the ingress controller does today.
2. **The governance plane's rule lists ports**: every port from 1024 to 65535 on the workloads, with
   `endPort`.
3. **The operator writes the governance plane's rule** in EHOS's namespace, one peer and its ports
   per application.
4. **A workload admits the governance plane only while a port session is open**, the operator
   writing and removing the rule as sessions open and end.
5. **Database sessions only**, leaving `ehosctl tunnel` to a later decision.

## Decision outcome

Chosen option: **"The governance plane may reach the workloads on any port, and each workload admits
it only to the ports it serves"** (the user's choice on 23 October 2026, #962), because it reaches
exactly the ports D-116 allows, with each side written by the writer it already has, and it is the
pattern EHOS already runs and tests for the ingress controller.

- **The governance plane's rule** (D-125) also admits:
  - in `ehos-data`, the instances' pods (`cnpg.io/podRole: instance`), on 5432;
  - in every namespace the operator made (`app.kubernetes.io/managed-by: ehos-operator`), the pods
    labelled `app.kubernetes.io/component: workload`, on any port. Admission lets only the operator
    put that label on a namespace and only the operator and Kubernetes' controllers put that one on
    a pod there (`operator-admission.yaml`). A grants Job's pod and an egress proxy are not
    selected. A workload's migration and seed run as init containers of its own pod, so its served
    ports are admitted while they run too.
- **The data instances** admit the governance plane's pods on 5432, in one rule of the chart's
  selecting every instance, as `ehos-data-from-environments` does, as D-116 says.
- **Each workload's rule.** For each application with at least one entry in `serves`, the operator
  writes in its environment a rule admitting the governance plane's pods, in EHOS's namespace, to the
  ports of all its entries, public or not, beside the one admitting the ingress controller to the
  public ones. The health port is on no entry, so no rule admits it. The rule goes with the
  workload, as the ingress controller's does.
- **What passes** is what both sides admit: every instance's 5432, and every application's served
  ports, in every environment, at all times. The network bounds the tunnel to that class of target;
  which application, environment, instance or port a session reaches, and until when, is held by the
  governance plane's code alone, which takes the target from the session, never from the request
  (D-116).
- **Built with the steps that need it**: the data side with Stage 14's step 5, the workloads' with
  the same step, each tested as below. Until then neither rule exists.

### Consequences

- Good, because the network refuses the tunnel a health port, a port no application serves, and
  every other part of the cluster, whatever the code that picks the target does.
- Good, because both rules are of a kind EHOS already writes and tests: a chart rule naming peers by
  labels, and an operator's rule from `serves`.
- Bad, because D-125's "not another namespace's pods" no longer holds for the governance plane: it
  reaches every application's served ports in every environment, production included, and every data
  instance's PostgreSQL port.
  - For code that takes over the governance plane,
    [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
    already says it reaches every application; this is a shorter way, not a new reach.
  - For less than that, a flaw that makes it connect where it should not, such as a request to an
    address a person supplied, it is new: D-125 closed that, and now an application's served ports
    answer, silently, with no deployment and no record. An internal port that trusts the cluster's
    network and asks for no credential is then open to such a flaw. No outbound call of the
    governance plane takes an address from a person today, and every call to the internet goes
    through its proxy. Mitigation, for the template's guide to say
    ([EmpoweredHouse/ehos-tools#448](https://github.com/EmpoweredHouse/ehos-tools/issues/448)): an
    application authenticates what it serves, public or not.
  - On 5432, `pg_hba` admits a role with a password to `apps` alone, over TLS, rejects `apps_owner`,
    the database's owner, and the instance has no superuser who signs in (`data.yaml`). The governance plane holds
    no application's password and reads no Secret, so it signs in only with a credential OpenBao
    issued for a session, whose role EHOS's record names. It can still open connections without
    signing in, up to `max_connections`, and hold them until `authentication_timeout`: a way to
    deny service to every application on an instance, beside #536.
- Bad, because the side that narrows is the operator's, and D-136 holds only the rules it writes for
  a pod's way out, not those that admit connections in. A compromised operator could write a rule
  admitting the governance plane to every port of a workload. It already reaches every application's
  data itself ([the operator](../architecture/operation/operator-and-cluster-objects.md)), so this
  gives it nothing it lacked.
- Bad, because a served port that is not public, an application's internal API, becomes reachable
  from the governance plane for as long as the application serves it, not only while a session is
  open. Option 4 would narrow that in time, at a cost below.
- Bad, because, as for every NetworkPolicy, a new pod's first instant is not yet under its rules
  ([G-23](../ADR.md#g-23)).
- Neutral: the governance plane's rule still names no address but the mail relay's and those an
  installation adds in `extraRules`, and no port 443 outside the cluster; the proxy and the mail relay are unchanged.

### Confirmation

- **`test/cluster/governance_egress_test.exs`**: from a governance pod, a data instance's 5432 and a
  workload's served port are reached; refused are that workload's health port, a port it listens on
  that is not in `serves`, a pod in an environment with no `serves`, a grants Job's pod, a pod
  labelled `app.kubernetes.io/component: workload` in a namespace the operator did not make, an
  instance's port 8000, a pod in `ehos-data` that is no instance, and the ingress controller's pod.
  From another pod in EHOS's namespace, the operator's, a workload's served port is refused.
- **`test/cluster/environment_network_test.exs`**: the workload's rule admits only the governance
  plane's pods, only on its entries' ports, and goes with the workload.
- **The chart's tests** (`deploy/charts/ehos/tests/egress_test.yaml`, `data_test.yaml`): the two
  new peers and the instances' new rule.
- **Stage 14's closing test**, its sixth case: `ehosctl tunnel` reaches a port the application serves and is
  refused its health port.

## Pros and cons of the options

### The governance plane on any port, each workload narrowing

- Good, because it is exact: only the served ports pass.
- Good, because the ingress controller already works this way, tested in
  `test/cluster/ingress_controller_test.exs`.
- Bad, because the narrowing is on the operator's side, which admission does not hold.

### Ports listed in the governance plane's rule

- Good, because the chart's rule alone would bound it.
- Bad, because the only list a chart can write is every unprivileged port, which bounds nothing an
  application serves; the health port is in it.

### The operator writes the governance plane's rule

- Good, because the sender's side would be exact as well.
- Bad, because the operator would write a network rule in EHOS's own namespace, outside every
  namespace D-55 and D-136 confine it to, and could then open the governance plane's way out.
- Bad, because the governance plane's rule would have two writers, the chart and the operator.

### A rule only while a port session is open

- Good, because an internal port would be reachable only during a session.
- Bad, because the operator would have to learn of each session, through an object the governance
  plane writes, and a session would wait for the rule to be written and enforced before its first
  byte; the network rule would trail a session's end by a reconcile.
- Bad, because a session's target and end are already held by the governance plane's own check
  every fifteen seconds (D-116), which a compromised governance plane would bypass either way, by
  writing that object.

### Database sessions only

- Good, because D-125's "not another namespace's pods" would hold, but for the data instances.
- Bad, because `ehosctl tunnel` is part of the shape the user chose for Stage 14 (D-116).

## More information

Decided under [#962](https://github.com/EmpoweredHouse/eh-os/issues/962), found when Stage 14's
plan was read against what changed after D-116 was accepted.

- Stage 14's plan: [stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md).
- The ingress controller's rule, the pattern followed: `deploy/charts/ehos/templates/ingress-controller.yaml`.

Revisit if an application's internal ports must not be reachable from the governance plane outside a
session, if the governance plane comes to connect to an address a person supplies, or if admission
comes to hold the rules the operator writes for connections in.
