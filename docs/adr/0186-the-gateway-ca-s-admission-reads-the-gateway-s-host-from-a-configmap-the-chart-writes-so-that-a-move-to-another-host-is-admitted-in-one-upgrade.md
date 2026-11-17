---
status: accepted
date: 2026-11-17
decision-makers: [Emil]
consulted: [D-158, D-181, "#1623", "#1673"]
---

# D-186 · The gateway CA's admission reads the gateway's host from a ConfigMap the chart writes, so that a move to another host is admitted in one upgrade

Amends [D-181](0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md)
("The gateway CA": how admission holds the gateway's certificate to `data.<host>`).

## Context and problem statement

D-181 issues the data gateway's certificate, for `data.<host>` alone, from a CA the chart makes.
Step 5 of Stage 14 (#1623) holds that with a `ValidatingAdmissionPolicy`,
`ehos-gateway-ca-issuance`, whose expression names the host:
`dnsNames == ['data.<host>']`.

A move to another host
([D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md))
changes the policy and the Certificate `ehos-gateway-tls` in the same `helm upgrade`, and the
upgrade fails (#1673; CI run 44117221488, shard "public certificates",
`Ehos.Cluster.MoveTest`):

```text
certificates.cert-manager.io "ehos-gateway-tls" is forbidden: ValidatingAdmissionPolicy
'ehos-gateway-ca-issuance' with binding 'ehos-gateway-ca-issuance' denied request
```

The order is Helm's, not chance. Helm 4.3.0 sorts a release's objects by kind
(`pkg/release/v1/util/kind_sorter.go`, `InstallOrder`), puts the kinds it does not know last in
alphabetical order, and an upgrade patches them one at a time in that order
(`pkg/kube/client.go`, `update`). `Certificate` sorts before `ValidatingAdmissionPolicy`, so the
new Certificate always meets the policy that names the old host. `helm template` shows the same
order. A rollback across a move fails the same way, in the other direction.

The console's ACME issuers' policy, `ehos-acme-issuers`, names the host too, and a move passes it
because the installer's move (`EhosPlatform.Move.issuers/2`, ehos-tools) applies that policy and
waits until it admits the new host before the chart is upgraded.

## Decision drivers

1. D-181's property stays whole: the gateway CA issues the gateway's certificate for the gateway's
   host and the internal listener's certificate, and nothing else.
2. A change of host passes in one `helm upgrade`, and so does `helm rollback`, whoever runs it.
3. A missing or broken part fails closed, and fails in EHOS's own namespace, not in the cluster.
4. Nothing more in another repository for a defect of the chart.

## Considered options

1. **A ConfigMap parameter**: a second policy reads the host from a ConfigMap the chart writes
   (`paramKind`), which Helm applies before every kind it does not know.
2. **The installer applies the policy first**, as `EhosPlatform.Move.issuers/2` does for
   `ehos-acme-issuers`, and waits until it admits the new host.
3. **A Helm hook**: the policy is a `pre-upgrade` and `pre-rollback` hook.
4. **A constraint that names no host**: one name, that starts with `data.`.

## Decision outcome

Chosen option: **"A ConfigMap parameter"**, because it is the only option in which every upgrade and
every rollback, by the installer or by hand, applies the allowed host before the certificate,
from the chart alone, without weakening D-181.

- **The ConfigMap.** `ehos-gateway-host` in `ehos-system` holds `host: data.<host>`.
- **The policy that reads it.** `ehos-gateway-ca-host`, with `paramKind: v1/ConfigMap`, matches
  the Certificate `ehos-gateway-tls` in `ehos-system` alone (`resourceNames`, and a
  `namespaceSelector` on `kubernetes.io/metadata.name`), and refuses it, when it names the
  gateway's issuer, unless its `dnsNames` are exactly the ConfigMap's host. Its binding names the
  ConfigMap with `parameterNotFoundAction: Deny`.
- **The policy that stays.** `ehos-gateway-ca-issuance` keeps everything else of D-181: only the
  two Certificates, one name each, the internal listener's name, a gateway's name that starts with
  `data.`, no CA, TLS alone; a CertificateRequest from cert-manager's controller alone; no
  `CertificateSigningRequest`. Its text names no host.

### Consequences

- Good, because a move and a rollback change the ConfigMap dozens of objects before the
  Certificate, in the same upgrade, and need nothing of the installer.
- Good, because a missing ConfigMap fails closed: Kubernetes 1.37 applies the policy's
  `failurePolicy: Fail` before any expression
  (`staging/src/k8s.io/apiserver/pkg/admission/plugin/policy/validating/dispatcher.go`), and the
  policy matches the gateway's certificate alone, so that certificate waits and no other does.
  That is why the host has a policy of its own: in the first policy, which matches every
  `CertificateSigningRequest` and every cert-manager object, a missing ConfigMap would stop
  certificates across the cluster.
- Bad, because whoever can write ConfigMaps and the gateway's Certificate in `ehos-system` can now
  choose the gateway's name, where before they also had to write the policy. The name still starts
  with `data.`, so it is never the internal listener's, which the gateway verifies against the
  same CA; and a name of another installation gains nothing, since `ehosctl` keeps the gateway CA
  of each installation and trusts it, and no other CA, for that installation's `data.<host>` alone
  (D-181). Who can write
  ConfigMaps there: no account of EHOS's chart (the operator's namespace role is bound only in the
  namespaces it made, and `ehos-operator-writes` holds it to EHOS's own groups in `ehos-system`);
  trust-manager, for a Bundle's target, by the Bundle's name, and no Bundle is named so;
  controllers the installation brings with a cluster-wide role over ConfigMaps, such as
  CloudNativePG's operator, which can already read the gateway CA's key in its Secret; and a
  cluster administrator, who could rewrite the policy anyway.
- Bad, because Kubernetes reads a parameter from an informer's cache
  (`.../policy/generic/policy_dispatcher.go`, `CollectParams`), so a ConfigMap written a moment
  before the Certificate may in theory not be read yet. The upgrade patches dozens of objects
  between the two; the upgrade fails if it happens, and runs again.
- Bad, because a ConfigMap is deleted before the policies when the gateway is turned off or EHOS is
  uninstalled: for that moment, the gateway's certificate cannot be changed, which nobody does then.
- Neutral: no release of EHOS has had the gateway, so no installation upgrades from the policy
  that named the host; a development cluster that did upgrades with the same host, which that
  policy still admits, and the new policy is made after the Certificate.

### Confirmation

- `deploy/charts/ehos/tests/gateway_test.yaml`: no admission policy of the gateway names the host;
  the ConfigMap holds it; `ehos-gateway-ca-host` reads it for the gateway's certificate alone, and
  its binding refuses when it is missing; the gateway's one name starts with `data.`. These tests
  fail on the chart before this record.
- `test/cluster/move_test.exs` (`Ehos.Cluster.MoveTest`), in the full tier's shard
  "public certificates": a move to another host upgrades the chart.
- `test/cluster/data_gateway_test.exs`: the gateway serves its certificate from the gateway CA.

## Pros and cons of the options

### A ConfigMap parameter

- Good, because the chart alone fixes it, for every way the host changes.
- Bad, because one more object holds the gateway's name, and a parameter is read from a cache.

### The installer applies the policy first

- Good, because it follows what `ehos-acme-issuers` already does, and keeps the host in one
  object.
- Bad, because a change of host by `helm upgrade` or `helm rollback` without the installer still
  fails, and it needs a release of ehos-tools and a new pin before Stage 14 can close.

### A Helm hook

- Good, because Helm applies the policy before the release's objects.
- Bad, because a hook is not part of the release: the upgrade that makes it a hook deletes the
  policy of the same name at its end, `helm uninstall` leaves it, and a rollback runs the hooks of
  the revision it goes back to, which have none.

### A constraint that names no host

- Good, because nothing changes with the host.
- Bad, because the CA could then issue for `data.` and any name, against D-181.

## More information

Decided under [#1673](https://github.com/EmpoweredHouse/eh-os/issues/1673), which a full run of
the Cluster tests on Stage 14's step 8 found
([#1669](https://github.com/EmpoweredHouse/eh-os/pull/1669)).

Revisit if Helm applies a kind it does not know in the order of the chart's own files, or if the
installer's move takes over every change of host.
