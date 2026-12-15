---
status: accepted
date: 2026-10-22
decision-makers: [Emil]
consulted: ["#910", "#912", D-55, D-93, D-104, D-115, D-125, D-135, "Kubernetes NetworkPolicy semantics (networking.k8s.io/v1)", "ValidatingAdmissionPolicy (admissionregistration.k8s.io/v1)"]
---

# D-136 · Admission holds the network rules the operator writes in an environment to the peers EHOS names, and runs no pod there without its deny-by-default

*Amended by [D-213](0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md) (accepted, 15 December 2026, not built yet):* the peers a network rule the
operator writes may name gain OpenBao's pods, only for a rule that selects the pods of an
application that declares a signing key, told by a label that admission holds.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* a rule in an environment may hold an `ipBlock` for the IPv4 ranges the chart lists for a resource outside the installation, on its port, and for nothing else. Once that is built, the first consequence below has one more exception: a pod of an environment opens a connection to a listed range, on that port, and reaches whatever else answers there. Admission holds the rule to the chart's list and not to the environments bound to the resource, so a compromised operator can open a listed range in any environment, and no other address outside.

## Context and problem statement

A compromised operator reads every secret and every application's database password
([D-55](0055-operator-realises-environments-and-deployments.md);
[the operator](../architecture/operation/operator-and-cluster-objects.md)). What keeps that inside
the installation is the network. Since #910 the operator's own pods connect only to DNS, the
cluster's API and OpenBao. But in every environment's namespace it writes the network rules, the
Deployments and the Jobs, and admission holds none of them
([#912](https://github.com/EmpoweredHouse/eh-os/issues/912)): code run in the operator can write an
egress rule that admits any address, and start there a pod of an allowed image, EHOS's own among
them, with a command of its own, which sends what the operator read to a host of the attacker's.
The pod is restricted (no host network, no host port), but restricted pods reach whatever the
namespace's rules admit.

The operator's code itself never needs that. Read on 22 October 2026, every rule it writes in an
environment (`lib/ehos/operator/environment.ex`, `workload.ex`, `binding.ex`) names, as an egress
peer, only the environment's own pods, the cluster's DNS pods, the ingress controller's pods, the
log collector's pods, and a data resource's instances in `ehos-data`; none names an address block.
And every pod there is selected by the namespace's `ehos-default-deny`, which admits nothing, so a
pod reaches only the union of what the other rules admit.

## Decision drivers

- No pod the operator makes opens a connection outside the installation with what it read,
  even when its code is not the code EHOS ships: the same aim as D-125 for the governance plane, and #910 for the operator's own pods.
- Hold the one thing every way out passes through. A pod's image and command are many and change
  with each application; the network rules the operator writes are few and fixed by its code.
- Enforced by the API server, whatever the operator's code does, as D-55's other policies are.
- No new component that would itself be trusted.

## Considered options

1. Admission holds the network rules the operator writes in an environment: each egress peer one
   EHOS names, never an address; the namespace's deny-by-default never deleted or changed.
2. Admission holds the pods the operator makes in an environment: their image and command.
3. Keep it as one of a compromised operator's known reaches, and say so.
4. Have something other than the operator write an environment's network rules.

## Decision outcome

Chosen option: **"1. Admission holds the network rules the operator writes in an environment"**,
because every connection a pod opens to an address passes through those
rules, there are few of them, and the
operator's code already writes nothing else.

Two ValidatingAdmissionPolicies, beside D-55's. The first matches the operator's account writing a
`NetworkPolicy` in a namespace the operator made:

- **Each egress peer is one EHOS names**: the environment's own pods (a `podSelector` alone), or a
  `namespaceSelector` naming exactly one namespace by `kubernetes.io/metadata.name` together with a
  `podSelector` from a list the chart writes from its own values: the DNS pods, the ingress
  controller's pods and the log collector's pods as `environments` and `telemetry` name them, and a
  data resource's instances in `ehos-data` (`cnpg.io/podRole: instance` and a `cnpg.io/cluster`).
  Never an `ipBlock`, never an empty selector, never a rule with no peer, which would admit every
  address.
- **The deny-by-default stays**: the operator may not delete `ehos-default-deny` or change it from
  selecting every pod for both directions with nothing admitted. The namespace's own deletion, by
  Kubernetes' namespace controller, is not the operator's request.
- **No pod runs without it.** The second matches any account creating a pod in such a namespace,
  since pods are made by the ReplicaSet and Job controllers, not the operator: a pod is admitted
  only once the namespace's `ehos-default-deny` is there, as written, read from the pod's own
  namespace, so a namespace the operator makes and leaves without it, or makes again, runs nothing.
- **Ingress is not held.** A rule admitting connections in opens no connection out.

When D-135's proxies come, the list gains `ehos-egress` and each proxy's pods, the one peer through
which a workload reaches outside, by the names its proxy admits.

### Consequences

- Good, because no pod the operator makes in an environment, whatever its image, command or
  variables, opens a connection to an address outside the installation or the cluster's API, but
  through DNS, the log collector and a new pod's first moment below: #912 is closed for the network
  rules it writes there.
- Good, because the policy holds the operator to what its code already writes: nothing it makes
  today is refused, and the existing cluster tests of environments, workloads and bindings show it.
- Bad, because each new kind of peer the operator's code makes has to be added to the policy's list
  too, or the operator's writes are refused and the environment stops being made. Mitigation: the
  list comes from the same values the operator's settings do, and the cluster tests that make an
  environment fail at once.
- Bad, because three ways out stay. DNS, which every pod reaches and which answers by asking
  outside, and the log collector, which exports to a destination the installation names, are the
  same for every pod. A new pod's first moment, before kube-router puts its rules in place
  ([G-23](../ADR.md#g-23)), is a working way out for a compromised operator, not an incidental
  one: it chooses the command of the pods it makes, so each can send what it was given in that
  moment, and it can make them again and again.
- Bad, because the operator still publishes workloads: it can make an address for a pod it made
  and serve what it read to whoever asks, with no connection out
  ([#915](https://github.com/EmpoweredHouse/eh-os/issues/915)). Who makes addresses is a decision
  of its own; this record holds what leaves, not what is served.
- Bad, because inside the installation the operator still reaches what it reached: every
  application's data, through a pod it makes with a database password it read. This record keeps
  that inside; it does not contain the operator.
- Bad, because D-135's proxies will be the operator's to configure: a compromised operator could
  make one admit any host. Holding a proxy's admitted names to its deployment's is the proxies'
  step to decide ([reaching hosts outside the installation](../plans/reaching-hosts-outside-the-installation.md)),
  and this record does not settle it.
- Neutral: a compromised governance plane is unchanged by this: what it deploys goes through the
  operator's code, which writes only these rules, and its way to a host outside is to name one in
  `ehos.yaml`, as authority ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).

### Confirmation

A cluster test, as the operator's account: an environment's rule with an `ipBlock` egress peer, one
with a rule and no peer, one with an empty `namespaceSelector`, one naming a namespace or pods not on
the list, deleting `ehos-default-deny` and changing it are each refused, and a pod in an
environment namespace with no `ehos-default-deny` is refused, by the policy's own message;
the rules the operator makes are accepted, as the cluster tests that make environments, workloads and
bindings already show. A helm-unittest suite for the list the chart writes. Each refusal is shown to
pass without the policy first, so the test proves the policy and not another refusal.

## Pros and cons of the options

### 1. Admission holds the network rules

- Good, because it holds every way out at once, whatever runs in the pod.
- Good, because the rules are few and their shape is the operator's code's, so the policy is short
  and exact.
- Bad, because its list must follow the operator's code, as above.

### 2. Admission holds the pods

- Good, because it would also keep the operator from running code of its own in an environment.
- Bad, because an application's image is the application's, from the allowed registries, and its
  migration and seed commands are the deployment's: a CEL expression cannot read the deployment to
  compare, and an allowed image with a shell runs anything. EHOS's own image is allowed for the
  grants and reclaim Jobs and carries a shell too.
- Bad, because a workload's own code is not the operator's to hold, and the network would still
  admit what it sends.

### 3. Keep it as a known reach

- Good, because it costs nothing now, and the pages already say a compromised operator reaches every
  application's data.
- Bad, because #910 then holds the operator's pods and leaves the same data one Job away from
  outside: the rule would protect little.

### 4. Something else writes the rules

- Good, because the operator would then have no right to network rules at all.
- Bad, because environments are made at run time, so the chart cannot write their rules; a second
  controller is another part to trust, with the same rights, and the operator would still make the
  pods.

## More information

Decided under [#912](https://github.com/EmpoweredHouse/eh-os/issues/912), found by the review of
[#913](https://github.com/EmpoweredHouse/eh-os/pull/913), which gave the operator's own pods a
network rule ([#910](https://github.com/EmpoweredHouse/eh-os/issues/910)). Revisit when D-135's
proxies are built, and if the operator ever has to write a rule naming an address.
