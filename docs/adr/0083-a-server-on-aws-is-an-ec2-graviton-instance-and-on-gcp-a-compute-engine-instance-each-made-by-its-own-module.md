---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-83 · A server on AWS is an EC2 Graviton instance and on GCP a Compute Engine instance, each made by its own module, and `mix ehos.server` names the provider

## Context and problem statement

[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
describes an installation's server in OpenTofu, one root module per provider, with k3s from a
shared cloud-init document, and made by `mix ehos.server`. Stage 10 built and proved that path on
Oracle Cloud's Always Free tier alone
([evidence](../evidence/stage-10.md)): from nothing to an application serving in 23.4 minutes.
The first client's installation will run where the client accepts, which may be AWS or GCP, and
the user asked on 8 October 2026 for both to be built now rather than when a client names one.

Two things are not decided by D-77. One is what the server is on each of AWS and GCP: there is more
than one reasonable shape on each, at different costs. The other is how `mix ehos.server`, which
assumes Oracle in five places (the module's path, `~/.oci/config`, the server's resource address in
its plan check, its capacity hint and its SSH user), learns which provider an installation is on.

## Decision drivers

1. **Everything above the server stays as it is** on every provider: cloud-init and k3s, `mix
   ehos.install` ([D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)),
   the image for both architectures ([D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md)),
   the encrypted state, the SSH tunnel, the refusal to replace a server.
2. **A small client's cost**: 10 to 15 people, so one machine of 2 vCPUs and 8 GB, as Stage 10
   measured EHOS and one application at 2.7 GB and 13% of 2 OCPUs.
3. **A stable address**: a server keeps its address across a restart or a stop, since the console's
   host and every application's are derived from it.
4. **No long-lived key of the operator in files EHOS writes**: the provider's own tools hold the
   credentials, as `~/.oci/config` does for Oracle.
5. **Room for the provider's managed services later** (#254 to #257): the server lives in a
   network of the installation's own, not a provider's simplified product.

## Considered options

For AWS:

- **A1. EC2 `t4g.large` (Graviton, arm64, 2 vCPUs, 8 GB) in its own VPC, with an Elastic IP**, in
  `eu-central-1`.
- **A2. Lightsail**, an instance of 8 GB with its open ports.
- **A3. EC2 `t3.large` (x86, 2 vCPUs, 8 GB)**, otherwise as A1.

For GCP:

- **G1. Compute Engine `e2-standard-2` (x86, 2 vCPUs, 8 GB) in its own VPC network, with a static
  external address**, in `europe-west3`.
- **G2. Compute Engine `t2a-standard-2` (Ampere, arm64, 2 vCPUs, 8 GB)**, which `europe-west3` does
  not offer, so in `europe-west4`.

For how `mix ehos.server` learns the provider:

- **P1. `--provider oci | aws | gcp` on `up`, kept with the installation's other settings**, each
  provider's credentials read where its own tools keep them.
- **P2. A task per provider** (`mix ehos.server.aws`, …).

## Decision outcome

Chosen options: **A1, G1 and P1**, chosen by the user on 8 October 2026.

- **AWS**: `deploy/tofu/aws` makes a VPC with one public subnet, an internet gateway and its
  route, a security group (22 from the operator's addresses, 80 and 443 from anywhere, everything
  out), an EC2 `t4g.large` on Canonical's Ubuntu 24.04 for arm64 (its AMI found through
  Canonical's public SSM parameter, so it is Canonical's and current), a 30 GB gp3 root volume,
  and an Elastic IP. The instance's metadata service asks for IMDSv2 tokens with a hop limit of 1,
  so a pod, one hop further than the host, cannot read the instance's credentials (#215's question,
  answered on AWS by the provider's own setting). The credentials are an AWS profile: `~/.aws`,
  SSO included, named by `AWS_PROFILE` or `--aws-profile`. About 60 USD a month.
- **GCP**: `deploy/tofu/gcp` makes a VPC network with one subnet, firewall rules (as on AWS), a
  static external address, and an `e2-standard-2` on Canonical's Ubuntu 24.04 for amd64
  (`ubuntu-os-cloud`, family `ubuntu-2404-lts-amd64`) with a 30 GB balanced disk. Its SSH key and
  cloud-init document go in the instance's metadata (`ssh-keys`, `user-data`), with project-wide
  keys blocked and OS Login off on this instance. The credentials are Application Default
  Credentials (`gcloud auth application-default login`) and a project, named by `--gcp-project`.
  About 60–70 USD a month. It is x86, so the image's amd64 leg runs on a server too.
- **`mix ehos.server`**: `up --provider aws` (Oracle by default, as today) writes the provider
  with the installation's other settings in `~/.ehos/<name>`, and every later command reads it from
  there. The provider decides the module (`deploy/tofu/<provider>`), where its credentials come
  from, and its server's resource address (`oci_core_instance.server`, `aws_instance.server`,
  `google_compute_instance.server`) for the plan check that refuses to replace a server unless
  `--replace` says so. Every module has the same outputs: `public_ip` and `ssh_user` (`ubuntu`
  on all three). The capacity hint stays Oracle's; the availability domain becomes the zone on AWS
  and GCP, kept as Oracle's is.

### Consequences

- Good, because a client on AWS or GCP gets the same installation, by the same commands, as the
  one Stage 10 measured, and `docs/INSTALLING.md` gains a section per provider and nothing else.
- Good, because the server runs in a network of the installation's own on both, where a managed
  database, a bucket for backups (#249) or a registry (#254) can be added as resources of the same
  module.
- Good, because GCP's server is x86 and AWS's is arm64: between them and Oracle, both legs of the
  image run on a real server.
- Bad, because each provider's module and credentials are one more thing to keep working, and a
  module not run for months may break on a provider's change. Mitigation: `mix ehos.tofu.check`
  validates every module in CI, and #259 proposes a CI job that makes a server from nothing.
- Bad, because both cost money from the first minute, unlike Oracle's free tier: a trial left
  running costs about 2 USD a day. Mitigation: `down` removes everything a module made, and the
  Elastic IP and static address are released with it.
- Bad, because GCP's pods can reach the metadata server, as Oracle's can (#215). Mitigation: the
  instance has no service account, so the metadata server holds no token; #215's network rule
  closes the rest on every provider.
- Neutral: GCP's firewall cannot narrow ICMP to the one type path MTU discovery needs, as AWS's
  and Oracle's can, so every ICMP type is admitted there.
- Neutral: Lightsail and the `t2a` machines stay possible later as other modules, each its own
  record.

### Confirmation

- `mix ehos.tofu.check` finds and validates `deploy/tofu/aws` and `deploy/tofu/gcp` in CI, as it
  does `deploy/tofu/oci`.
- Unit tests of `Ehos.Dev.Server` show each provider's module, credentials and resource address
  reaching `tofu`, and a plan that would replace the server refused on each.
- On each provider, by the same checks as Stage 10's step 3: made from nothing, `tunnel` and one
  ready node, 6443 closed from outside, 80 and 443 open, `mix ehos.install`, an application
  serving, and `down` leaving nothing behind. **Not run when this record was written**: the user
  chose on 8 October 2026 to build both modules before any account exists, marked untested in
  `docs/INSTALLING.md` and in each module, with the real runs an issue of their own. Until they
  pass, this record is confirmed only as far as CI's checks go.

## Pros and cons of the options

### EC2 `t4g.large` with an Elastic IP (AWS)

- Good, because Graviton is the cheapest of AWS's general-purpose machines of that size, and arm64
  is what Oracle's server already runs.
- Good, because a VPC and a security group are where AWS's other services attach.
- Bad, because a VPC, its subnet, gateway, route and Elastic IP are more resources than Lightsail's
  one.

### Lightsail

- Good, because it is the simplest: one instance, its ports and a static address, at about 44 USD
  for 8 GB.
- Bad, because it sits outside the account's VPCs (peering aside), so the managed services a client
  may ask for later do not attach to it as they do to EC2. It fails driver 5.

### EC2 `t3.large` (x86)

- Good, because it would match GCP's architecture.
- Bad, because it costs more than Graviton for the same size, for no gain: the image runs on both.

### `e2-standard-2` in `europe-west3` (GCP)

- Good, because it is offered in every region, Frankfurt included, next to the Oracle and AWS
  servers.
- Good, because it runs the image's amd64 leg on a real server.
- Bad, because it costs somewhat more than an Ampere machine of the same size.

### `t2a-standard-2` (GCP)

- Good, because it is cheaper, and arm64 as the other two.
- Bad, because only some regions offer it, not Frankfurt, so a client's region could rule it out.

### `--provider` on `up`, kept with the installation

- Good, because every other command and option stays as it is, and the installation's directory
  already holds its settings.
- Bad, because the task grows a branch per provider. Mitigation: each provider is a small module of
  data (path, credentials, resource address), not a code path through every command.

### A task per provider

- Good, because each task is simple.
- Bad, because `tunnel`, `status` and `down` would be written three times or behind a shared module
  anyway, and an operator would have to know which task made an installation.

## More information

Decided under #264, the step that writes Stage 12's plan.

Revisit when a client needs high availability (more than one machine), when a provider's
Kubernetes is asked for (#257 for GKE), or when a machine of this size no longer fits what the
installation runs.
