---
status: accepted
date: 2026-10-07
decision-makers: [Emil]
consulted: []
---

# D-79 · EHOS is installed into any cluster from a workstation, by the code that installs the local one, through a kubeconfig context

*Extended by [D-199](0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md) (accepted, 24 November 2026, not built
yet):* each installation administrator has an SSH key of their own on the server and a cluster
certificate of their own, and `tunnel` no longer copies k3s's admin kubeconfig.

*Amended by [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) (accepted, 19 October
2026, not built yet):* an upgrade may change the server's k3s configuration, over SSH, and restart k3s.

*Amended by [D-109](0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md) (accepted, 16 October 2026):* where this record says "operator" for
a person, read "installation administrator"; "operator" names only EHOS's role.

## Context and problem statement

Installing EHOS is two steps, the prerequisite releases and then the distribution chart
([ARCHITECTURE.md §5.8](../architecture/platform/installation-and-upgrade.md),
[D-30](0030-distribution-chart-waits-and-encrypts.md)), and `Ehos.Dev.Cluster` performs both, but
only into the k3d cluster it has just created: `mix ehos.cluster up` creates the cluster, installs
CloudNativePG, cert-manager and trust-manager at pinned versions, makes the cluster's CA and names
EHOS inside the cluster; `deploy` builds the image on the developer's machine, pushes it to k3d's
registry and installs the chart. That code is what CI's Cluster job exercises on every ready pull
request ([D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md)).

Stage 10 ([plan](../plans/stage-10-first-installation-outside-the-local-cluster.md)) installs EHOS
on a server that OpenTofu created and whose k3s cloud-init installed
([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).
Something must put layer 1 on it, and do it again on the next server and at every upgrade. A
partner must eventually be able to do the same ([ROADMAP.md, "Running without us"](../ROADMAP.md#after-that-in-rough-order)).

## Decision drivers

1. **One installation path, tested.** What installs a server is what CI's Cluster job runs, so a
   difference between the local cluster and a server is a parameter, not a second implementation.
2. **Mix is the only entry point** ([D-27](0027-local-toolchain-and-cluster.md)).
3. **The API server stays private** (D-77): the path reaches it through SSH.
4. **The image installed is one CI published**, by digest ([D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md)),
   never one built on the operator's machine.
5. Few moving parts on a one-server installation for 10–15 people.

## Considered options

1. **A Mix task on the operator's workstation**, installing into a kubeconfig context through an SSH
   tunnel, with the code `mix ehos.cluster` already uses.
2. **cloud-init installs layer 1 as well**: the server installs EHOS itself on first boot.
3. **A GitOps controller** (Flux or Argo CD) on the server, which pulls the chart and its values from
   a repository and reconciles them.
4. **Plain `helm` commands in a runbook.**

## Decision outcome

Chosen option: **"A Mix task on the workstation, through a kubeconfig context"**, because it reuses
the installation code that is tested on every pull request, and keeps the order of the two steps,
the waits between them and their pinned versions in one place.

- **The split.** `Ehos.Dev.Cluster` separates creating a k3d cluster from installing into a cluster.
  The installation takes a kubeconfig context and the installation's settings: the console's host,
  the image's digest, where the image is pulled from and with what credential, and how its
  certificates are issued. `mix ehos.cluster up` becomes "create k3d, then install"; a new task,
  `mix ehos.install`, runs the second half against a context it is given.
- **The context.** For a server made by D-77 it is the one `mix ehos.server tunnel` writes, pointing
  at the API server through an SSH tunnel. Every `helm` and `kubectl` call names the context, as
  `Ehos.Dev.Cluster` does today, so no other cluster is touched.
- **The image.** On a server, the task installs the digest it is given from GHCR, with a pull
  credential the operator provides as a Secret, while the package is private. It never builds.
- **Names inside the cluster.** The CoreDNS rule that sends the console's name, and every name under
  it, to Traefik ([D-45](0045-local-cluster-serves-ehos-over-tls.md), [D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md))
  is written for the installation's host, so pods reach the console and applications without
  leaving the server, whatever the provider's network does with traffic to its own public address.
- **Certificates, for Stage 10.** The installation makes its own CA, as the local cluster does
  (D-45, D-62), and the console's host is a name derived from the server's address
  (`ehos.<address>.sslip.io`), so no domain is needed to try EHOS. A browser warns until the CA's
  certificate is trusted. Public certificates from an ACME issuer are a separate record, made before
  a client's installation.
- **Upgrades** are the same task with a new digest: the chart's upgrade path ([D-30](0030-distribution-chart-waits-and-encrypts.md)).

### Consequences

- Good, because a server and the local cluster are installed by the same functions, so the Cluster
  job keeps testing the server's path, minus creating k3d.
- Good, because nothing new runs on the server: no controller, no agent, no stored Git credential.
- Good, because the operator's SSH access is the only door, which is already how a server is
  administered.
- Bad, because the installation's desired state lives in the command the operator ran, not in a
  repository the server watches. Mitigation: the task's settings come from a file per installation,
  kept outside the repository with its secrets referenced, not copied; a GitOps controller is
  revisited when installations multiply or a partner runs them.
- Bad, because the installation needs the operator's workstation with the repository's toolchain.
  Mitigation: acceptable while we operate the installations; `ehosctl` (Stage 7) is where an
  installer for people without the toolchain belongs.
- Bad, because the self-made CA means a warning in every browser that has not trusted it. Accepted
  for a trial installation, and the reason a public issuer comes before a client's.

### Confirmation

- The Cluster job, after the split, still runs `mix ehos.cluster up` and passes, which shows the
  install half works unchanged in a k3d context.
- Stage 10's evidence: `mix ehos.install` against the server's context brings the console up at its
  host, the installed digest is the index CI published, and running it again with the same digest
  changes nothing.
- A unit test of the split asserts every `helm` and `kubectl` call it makes names the context it was
  given (with `Ehos.Dev.CommandRunner` replaced, as the existing tests of `Ehos.Dev.Cluster` do).

## Pros and cons of the options

### A Mix task on the workstation

- Good, because it is the tested path, parameterised.
- Bad, because it depends on the operator's machine at install and upgrade time.

### cloud-init installs layer 1 too

- Good, because a server comes up with EHOS on it and nothing else to run.
- Bad, because cloud-init runs once: upgrades need another path anyway, so there would be two.
- Bad, because the server would need the pull credential and every setting at first boot, in the
  instance's metadata, which the provider stores and any process on the server can read.

### A GitOps controller

- Good, because the installation's desired state is in a repository and drift is undone.
- Bad, because it adds a controller with cluster-wide permissions to a one-server installation, and
  a credential to a repository on the server.
- Bad, because ordering prerequisites before the chart, with waits, is expressed in the controller's
  own dependency language, a second copy of what `Ehos.Dev.Cluster` already does.

### `helm` commands in a runbook

- Good, because it needs no code.
- Bad, because it is a second, untested copy of the installation, and fails drivers 1 and 2.

## More information

- Decided with the user in conversation on 7 October 2026, before the stage's issues were opened;
  the stage's step 4 issue cites it.
- `sslip.io` resolves `<anything>.<a-b-c-d>.sslip.io` to `a.b.c.d`; relying on it is acceptable for
  a trial installation and not for a client's.
- Revisit when a partner installs EHOS without us, or when one operator looks after several
  installations: both favour a GitOps controller.
