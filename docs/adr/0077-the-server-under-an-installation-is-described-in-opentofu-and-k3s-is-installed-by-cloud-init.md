---
status: accepted
date: 2026-10-07
decision-makers: [Emil]
consulted: []
---

# D-77 · The server under an installation is described in OpenTofu, k3s is installed on it by cloud-init, and Mix runs both

*Extended by [D-199](0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md) (accepted, 24 November 2026, not built
yet):* each installation administrator has an SSH key of their own on the server and a cluster
certificate of their own, and `tunnel` no longer copies k3s's admin kubeconfig.

*Amended by [D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)
(accepted, 4 November 2026, not built yet):* a server with public certificates opens port 53 over
UDP and TCP, for the installation's DNS server.

*Amended by [D-148](0148-ehos-runs-on-kubernetes-1-37-a-new-server-gets-it-from-the-modules-and-the-servers-made-before-are-moved-by-hand-once.md) (accepted, 28 October 2026):* k3s is
Kubernetes 1.37, and the servers made before it are moved to it by hand once.

*Amended by [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) (accepted, 19 October
2026, not built yet):* k3s is configured with its bundled Traefik disabled; EHOS installs its own.

## Context and problem statement

[ARCHITECTURE.md §5.8](../architecture/platform/installation-and-upgrade.md) delivers EHOS in three
layers: the cluster (layer 0, installed once per server), the EHOS distribution (layer 1), and the
client's applications, which arrive through EHOS (layer 2). Layers 1 and 2 have a mechanism: the
chart ([D-30](0030-distribution-chart-waits-and-encrypts.md)) and the operator
([D-55](0055-operator-realises-environments-and-deployments.md)). Layer 0 has one only on a
developer's machine: `mix ehos.cluster up` creates a k3d cluster ([D-27](0027-local-toolchain-and-cluster.md)).

Stage 10 ([plan](../plans/stage-10-first-installation-outside-the-local-cluster.md)) installs EHOS
on a server for the first time, and nothing yet says how that server, its network and its k3s come
into being. The first target is a virtual machine in Oracle Cloud's Always Free tier, chosen by the
user on 7 October 2026 because it costs nothing to run while EHOS is tried outside the local
cluster. The first client installation, on another provider, follows the same path. The server will
be created, destroyed and created again many times while the installation is tried, and a partner
must one day do it without us ([ROADMAP.md, "Running without us"](../ROADMAP.md#after-that-in-rough-order)).

## Decision drivers

1. **Repeatable from nothing.** A server, its network rules and its k3s come from files in the
   repository and one command, never from clicks someone remembers.
2. **The same shape on every provider.** Moving from Oracle to Hetzner, AWS or GCP changes the
   provider's resources, not the way the server is made or what is installed on it.
3. **A standard, community-proven tool with an open licence**, as EHOS will be open source.
4. **Mix is the only entry point** ([D-27](0027-local-toolchain-and-cluster.md)), and tool versions
   are pinned with asdf.
5. **The API server is never open to the internet.** Whoever operates the installation reaches it
   through SSH; only HTTPS (and HTTP, for redirects and certificate challenges) is public.
6. **Secrets stay out of the repository**, including those the tool's state records.

## Considered options

1. **OpenTofu**, with k3s installed by cloud-init, both run through a Mix task.
2. **Terraform**, the same way.
3. **Pulumi**, with the infrastructure written in a general-purpose language.
4. **The provider's console and a written runbook**, with k3s installed by hand over SSH.
5. **OpenTofu for the server, and Ansible to install k3s and configure the host.**

## Decision outcome

Chosen option: **"OpenTofu, with k3s installed by cloud-init, both run through a Mix task"**,
because it is the de-facto standard for describing cloud infrastructure, has an open licence, has
an official provider for every cloud EHOS is likely to run on, and cloud-init is what every one of
them runs on a new server's first boot.

- **Where.** One OpenTofu root module per provider under `deploy/tofu/`, starting with
  `deploy/tofu/oci`. What does not depend on the provider, the cloud-init document above all, is
  shared, so a second provider adds its resources and nothing else.
- **What the module makes.** A network with a public subnet, firewall rules admitting 80 and 443
  from anywhere and 22 only from the addresses the operator names, one virtual machine, and its
  first-boot document. Its outputs are the server's address and what the next layer needs.
- **What cloud-init does.** It installs k3s at the version the local cluster pins
  (`deploy/k3d/ehos.yaml`), with secrets encrypted at rest (`--secrets-encryption`) and the
  server's public name in the API server's certificate, and opens the host's own firewall where the
  provider's image closes it: Oracle's Ubuntu images reject 80 and 443 in `iptables` whatever the
  cloud's rules say.
- **Port 6443 is never opened.** The Mix task reaches the API server through an SSH tunnel and
  writes a kubeconfig context pointing at it. Layer 1 is installed through that context
  ([D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).
- **Mix runs it.** A task, `mix ehos.server` (`up`, `down`, `tunnel`, `status`), calls `tofu`
  through `Ehos.Dev.CommandRunner`, as `Ehos.Dev.Cluster` calls `helm` and `kubectl`. OpenTofu is
  pinned in `.tool-versions`.
- **State.** OpenTofu's state is kept on the operator's machine, outside the repository, and
  encrypted with OpenTofu's own state encryption (since 1.7) under a passphrase the operator holds.
  A test server whose state is lost is deleted in the provider's console; a remote, shared backend
  is decided before the first client's installation, when more than one person operates it.
- **Credentials.** The provider's API key stays where the provider's own tools keep it
  (`~/.oci/config` for Oracle). The module reads it from there and it is never passed on a command
  line, written to the repository, or shown in the output.

### Consequences

- Good, because `mix ehos.server down` followed by `up` gives a clean server in minutes, which the
  stage needs many times and a partner needs once.
- Good, because the same module, with the provider swapped, is the first client's installation; and
  Oracle's Resource Manager runs an OpenTofu-compatible configuration from a repository, so a
  "Deploy to Oracle Cloud" button for people trying EHOS is within reach later.
- Good, because the operator's path to the cluster is SSH, which is already how a server is
  administered, and nothing about Kubernetes is reachable from the internet.
- Bad, because it adds a tool to `.tool-versions` and a language (HCL) to the repository. Mitigation:
  the modules stay small, one per provider, and `tofu validate` and `tofu fmt -check` run in CI.
- Bad, because cloud-init runs once, at first boot, so a change to it reaches a server only when the
  server is created again. That is the intended way to change layer 0; nothing is patched in place.
- Bad, because local, encrypted state does not let two people operate the same server. Mitigation:
  the remote backend is decided before an installation has two operators.
- Neutral: the Oracle module needs an account in the Always Free tier, which the user creates and
  upgrades to Pay As You Go. Oracle reclaims Always Free instances that stay idle for seven days by
  CPU, network and memory alike; an installation running EHOS uses more than 20% of 12 GB, so the
  memory condition does not hold, but the risk is named in the plan.

### Confirmation

- CI runs `tofu fmt -check` and `tofu validate` over `deploy/tofu/`; they are written with the
  first module.
- The stage's closing walkthrough destroys the server and creates it again from nothing with the
  documented commands, and the installation comes back; its evidence records how long it took.
- The installation's port 6443 refuses a connection from outside, and the stage's evidence records
  the check.

## Pros and cons of the options

### OpenTofu, with k3s by cloud-init

- Good, because it is the Linux Foundation's open-licence fork of Terraform, compatible with its
  language and providers, including `oracle/oci`, `hetznercloud/hcloud`, `hashicorp/aws` and
  `hashicorp/google`.
- Good, because it encrypts its own state, which records secrets in plain text otherwise.
- Good, because cloud-init needs nothing installed on the server beforehand and no connection from
  the operator during the first boot.
- Bad, because cloud-init's result is seen only by logging in and reading its log.

### Terraform

- Good, because it is the most widely known tool of its kind.
- Bad, because its licence since 2023 (BSL 1.1) is not an open-source licence, which an open-source
  EHOS would then require its users to accept.
- Neutral: everything written for OpenTofu here also runs on Terraform today, except state
  encryption.

### Pulumi

- Good, because the infrastructure is code in a language with tests.
- Bad, because none of its languages is Elixir, so it adds a runtime (Node, Python or Go) as well as
  a tool, and its smaller community for Oracle Cloud means fewer worked examples.

### The provider's console and a runbook

- Good, because nothing new is learnt or installed.
- Bad, because it is not repeatable: the stage recreates the server many times, and every recreation
  is a chance to forget a rule. It fails driver 1.

### OpenTofu for the server, Ansible for the host

- Good, because Ansible can change a running server again, which cloud-init cannot.
- Bad, because it adds a second tool and a Python runtime, and the host needs almost no
  configuration beyond k3s, which a single cloud-init document holds. Worth revisiting if a host
  ever needs ongoing configuration management.

## More information

- Decided with the user in conversation on 7 October 2026, before the stage's issues were opened;
  the stage's step 3 issue cites it.
- Oracle Cloud, "Always Free Resources" (read 7 October 2026): Ampere A1 at 1,500 OCPU hours and
  9,000 GB hours a month, that is 2 OCPUs and 12 GB, reduced from 4 and 24 in June 2026; 200 GB of
  block volume; the idle rule over seven days of CPU, network and memory (A1 only) below 20%.
- OpenTofu, "State and plan encryption" (`opentofu.org/docs/language/state/encryption`).
- Revisit when a second person operates an installation (the backend), or when a client's
  installation runs on servers EHOS does not create (layer 0 is then theirs, and only D-79 applies).
