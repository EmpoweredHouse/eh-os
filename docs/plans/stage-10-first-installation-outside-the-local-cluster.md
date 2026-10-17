# Stage 10 · The first installation outside the local cluster

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens is under the [Stage 10 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/2);
a step's issue is opened when the step starts.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md and TESTING.md, D-77 to D-79 | ☑ merged on 7 October 2026 (`4031d6c`), D-77, D-78 and D-79 accepted by the user | PR #207 |
| 1 · The EHOS image for amd64 and arm64 (D-78) | ☑ merged on 7 October 2026 (`da7f458`) | [#208](https://github.com/EmpoweredHouse/eh-os/issues/208); PR #209; follow-ups #210, #211 |
| 2 · The application's image for both architectures | ☑ appunite-equipment#3 merged on 8 October 2026 (`004a034`); its index published by `appunite-equipment`'s CI | [#222](https://github.com/EmpoweredHouse/eh-os/issues/222); [appunite-equipment#3](https://github.com/EmpoweredHouse/appunite-equipment/pull/3) |
| 3 · The server, by OpenTofu and cloud-init (D-77) | ☑ merged on 7 October 2026 (`f89d41c`); `down` is checked in step 6 (the user's choice) | [#212](https://github.com/EmpoweredHouse/eh-os/issues/212); PR #216; follow-ups #214, #215 |
| 4 · `mix ehos.install` into a context (D-79) | ☑ merged on 8 October 2026 (`6ea38db`) | [#218](https://github.com/EmpoweredHouse/eh-os/issues/218); PR #221; follow-ups #219, #220 |
| 5 · The application deployed through EHOS on the server | ☑ done on 8 October 2026: `appunite-equipment` 0.2.0 deployed over the first index, data kept | [#223](https://github.com/EmpoweredHouse/eh-os/issues/223); PR #226, which also closes #224; follow-up #225 |
| 6 · The checks on the installation | ☑ done on 8 October 2026 | [#233](https://github.com/EmpoweredHouse/eh-os/issues/233); PR #241, which also closes #237 |
| 7 · Close the stage | ☑ closed on the merge of `docs/evidence/stage-10.md` | [#245](https://github.com/EmpoweredHouse/eh-os/issues/245); PR #246 |

**Current:** the stage is closed. Its record is [evidence/stage-10.md](../evidence/stage-10.md);
its open follow-ups stay under the milestone. The trial server keeps running EHOS and
`appunite-equipment` at `https://ehos.92-5-148-138.sslip.io`.

**Next:** none in this stage.

## Context

Every installation of EHOS so far is the k3d cluster on a developer's machine or in CI's Cluster
job. Stage 5 ended with "**Not yet:** … exposure outside the installation beyond the local
cluster", and two gaps name the first installation elsewhere as their trigger: [G-23](../ADR.md#g-23)
(a new pod is unconfined for a moment on k3s's network policy controller) and, through D-23's
consequence, whether looking after a cluster is a cost a partner accepts ([D-23](../ADR.md#d-23)).

The first client is small, 10 to 15 people, and cost matters. The user and an agent compared the
options on 6 and 7 October 2026: Cloud Run cannot host EHOS, which is a Kubernetes operator
([D-23](../ADR.md#d-23)) whose every object (namespaces, network policies, CloudNativePG's
databases and roles, the admission policies) has no Cloud Run equivalent; managed Kubernetes
(GKE, EKS) costs more than one server and adds nothing a 15-person client needs. One server with
k3s, as in CI, is the shape. This stage builds it first on Oracle Cloud's Always Free tier, because
it costs nothing while it is tried, and the first client's installation follows on whichever
provider the client accepts, by the same path.

**Why it is numbered 10, and runs beside Stage 9.** It needs only Stage 5, as Stage 9 does, and
touches different code: CI's image jobs, `Ehos.Dev.Cluster`, and new files under `deploy/tofu/`.
Stage 9 changes the governance plane and the operator. The two meet only in step 5, where the
application signs people in the way Stage 9 makes possible if it is merged by then, and as Stage 5
defined it otherwise.

## What the user does

Not done by an agent, because it creates an account and handles payment details and keys:

1. Create an Oracle Cloud account and choose its **home region** (Frankfurt or Amsterdam); Always
   Free resources exist only there, and it cannot be changed.
2. Upgrade the account to **Pay As You Go**. Within the Always Free limits it still costs nothing,
   and Ampere capacity is easier to get.
3. Set a **budget alert** at 1 USD.
4. Create an **API signing key** (profile → API keys) and let the console write it to
   `~/.oci/config` on the workstation. It is never pasted into a conversation or a file in the
   repository.

## The steps

### 0 · This plan, the stage in ROADMAP.md and TESTING.md, D-77 to D-79

This file; Stage 10 in `docs/ROADMAP.md` and its row in `docs/TESTING.md` ("What closes each
stage"); the records:

- [D-77](../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md):
  the server is described in OpenTofu, k3s is installed by cloud-init, Mix runs both, and port 6443
  is never public.
- [D-78](../adr/0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md):
  the EHOS image is published for amd64 and arm64 under one index digest, each built natively.
- [D-79](../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md):
  EHOS is installed into any cluster from a workstation by the code `mix ehos.cluster` uses, through
  a kubeconfig context.

**Done when** the three records are accepted by the user and this pull request is merged.

### 1 · The EHOS image for amd64 and arm64 (D-78)

The Image job runs per architecture, on `ubuntu-24.04` and `ubuntu-24.04-arm`: build, each role
starts alone, scan. On `main`, Publish pushes each by digest and a merge job creates the index,
tags it, checks it lists exactly the two platforms, and writes its digest to the summary.

**Done when** a run on `main` publishes an index whose `imagetools inspect` lists `linux/amd64` and
`linux/arm64`, and both legs passed their role checks and scans.

### 2 · The application's image for both architectures

The application deployed in step 5 is AppUnite's equipment app, `appunite-equipment`, built on the
template (the user's choice on 8 October, in place of `ehos-ledger`, which stays the cluster tests'
application). Its CI already builds natively for both architectures and publishes one index with
the manifest. It is first brought to eh-os-contract `main` (appunite-equipment#3), in its own
repository, with an issue here that is closed by hand when that is merged.

**Done when** `appunite-equipment`'s `main` publishes an index listing both platforms, which step 5
deploys.

### 3 · The server, by OpenTofu and cloud-init (D-77)

`deploy/tofu/oci`: a network, a public subnet, firewall rules (80 and 443 from anywhere, 22 from the
operator's addresses), one `VM.Standard.A1.Flex` with 2 OCPUs and 12 GB, Ubuntu 24.04 for aarch64,
and the cloud-init document: the host's `iptables` opened for 80 and 443, k3s at
`v1.36.4+k3s1` with `--secrets-encryption` and the public name in its certificate. OpenTofu in
`.tool-versions`; `mix ehos.server up | down | tunnel | status`; state encrypted on the workstation;
`tofu fmt -check` and `tofu validate` in CI.

**Done when** `mix ehos.server up` creates the server from nothing, `mix ehos.server tunnel` gives
a context in which `kubectl get nodes` shows one ready arm64 node, port 6443 refuses a connection
from outside, and `down` removes everything it made.

### 4 · `mix ehos.install` into a context (D-79)

`Ehos.Dev.Cluster` split into creating k3d and installing into a context; `mix ehos.cluster up`
keeps working on top of the split; `mix ehos.install` takes a context, the host, the image's index
digest and the pull credential's Secret. On the server the host is `ehos.<address>.sslip.io`, its
certificates come from the installation's own CA, and the in-cluster naming rule is written for that
host.

**Done when** the Cluster job passes after the split, and on the server `mix ehos.install` brings
the console up at `https://ehos.<address>.sslip.io`, with the published index digest running on the
arm64 node, and a second run with the same digest changes nothing.

### 5 · The application deployed through EHOS on the server

The first person invited with the release command; the production environment created and the
shared data resource bound; `appunite-equipment` deployed from the console, from the index and the
manifest its `main` publishes (a pull request's CI builds the image but publishes nothing), then a
later index deployed over it. Nothing about the application is installed by hand.

**Done when** the deployment is `active`, the application answers at the address EHOS gave it, a
person signs in to it through EHOS in a browser, as Stage 9 makes possible if it is merged and as
Stage 5 defined otherwise, and uses it, and a later index is deployed over the first with the
application's data kept.

### 6 · The checks on the installation

On the server, recorded on the issue with the build and the time:

- **P-7 and FM-11:** the governance plane scaled to zero, the application keeps serving and verifies
  credentials locally.
- A killed pod comes back; a change made with `kubectl` in the application's namespace is undone.
- The server restarted: k3s, CloudNativePG, EHOS and the application come back without a hand on
  them ([D-14](../ADR.md#d-14)).
- [G-23](../ADR.md#g-23) measured on this node: how long a new pod is unconfined, by the same probe
  as `Ehos.ClusterCase.probe/4`.
- `mix ehos.server down`, then `up`, `mix ehos.install` and step 5's deployment of
  `appunite-equipment` again: the time from nothing to the application serving at its address.
  It erases what the server holds, step 5's data included, so it runs last, with the user's
  consent, as the restart does.

P-7's check needs a person signed in to the application in a browser, the user; the others run
from the workstation through the tunnel.

**Done when** each check has a result on the issue — pass, fail, blocked or unrun, each unrun one
explained, with what the check did not verify — and a failure has its own issue.

### 7 · Close the stage

`docs/evidence/stage-10.md`, the ROADMAP's status line, the milestone closed.

## Not in this stage

Each is needed before a client's installation, and each gets its own record or issue:

- public certificates from an ACME issuer (Let's Encrypt), and the client's own domain;
- the governance database backed up to object storage, and a restore tried;
- mail through a real SMTP server (D-36), so invitations are sent rather than printed;
- a shared, remote OpenTofu backend, once two people operate one installation;
- a module for the client's provider (AWS, GCP or Hetzner), which D-77 makes a second root module:
  see "The next provider" below;
- the GHCR packages made public when EHOS is opened, which removes the pull credential;
- removing untagged versions of the `ehos` package from GHCR. Each architecture's image is pushed
  untagged and reached only through the index, and an index whose tags moved on stays pinned by
  the installations that recorded its digest, so a cleanup must keep every index an installation
  or a release records and every image such an index lists; a rule that deletes untagged versions
  blindly would break installations (#208).

## The next provider

Stage 10 stays on Oracle Cloud's free tier (the user, 7 October 2026). The first client's
installation will run where the client accepts, which may be AWS or GCP, and that is the condition
for this work: it starts once the client's provider is known, as its own step or stage, before that
installation. It needs no new record; D-77 already says one root module per provider. Estimated at
half a day once, then about a day per provider, a real run included.

What stays as it is, on every provider:

- the cloud-init document, k3s and everything above Kubernetes: EHOS's installation (step 4),
  deployments, the image for amd64 and arm64 (D-78);
- the encrypted state, the plan read before it is applied and the refusal to replace a server, the
  SSH tunnel and its kubeconfig.

What changes:

1. **`mix ehos.server` learns its provider** (half a day, once). Today it assumes Oracle in five
   places: the module (`deploy/tofu/oci`), where the account and region come from
   (`~/.oci/config`), the server's resource address in the plan check
   (`oci_core_instance.server`), the capacity hint, and the SSH user. The provider becomes part of
   the installation, written by `up` with its other variables; each module names its server's
   address and SSH user in its outputs, and `up` reads them from there.
2. **A root module per provider** (about a day each), beside `deploy/tofu/oci`, with the same
   variables and outputs:
   - **AWS**: a VPC with one public subnet, a security group (SSH from the operator's addresses,
     HTTP and HTTPS), an EC2 instance on Ubuntu 24.04 (Graviton or x86) with an EBS volume, and an
     Elastic IP, since a stopped and started instance otherwise changes address. Lightsail is the
     simpler and cheaper alternative (one instance and its open ports, about 44 USD a month for
     8 GB). Credentials: a profile in `~/.aws`.
   - **GCP**: a network, firewall rules, a Compute Engine instance (e2-standard-2, or Tau T2A on
     ARM where the region has it) and a static address; the instance can run on a start and stop
     schedule to cost less. Credentials: `gcloud auth application-default login` and a project.
3. **The same checks as on Oracle**, on a real server: made from nothing, `tunnel` and
   `kubectl get nodes`, 6443 closed from outside, 80 and 443 open, the refusal to replace, `down`.
   `mix check` validates every module.

### Managed services on GCP

A virtual machine on AWS or GCP is still one server, with k3s and everything EHOS needs running on
it: PostgreSQL through CloudNativePG, Kubernetes Secrets, cert-manager, Traefik. The architecture
also allows a cloud's managed services in their place ([D-23](../ADR.md#d-23): "a managed cluster
in a cloud"; [ARCHITECTURE.md](../architecture/cross-cutting/replaceable-seams.md), the runtime provider "differing only in
bindings"), one at a time, each a resource of the same OpenTofu module. For GCP, which the user
knows best (7 October 2026), how far each is today:

| Service | In place of | Today | What it takes |
| --- | --- | --- | --- |
| Artifact Registry | GHCR | Configuration | The chart's `image.repository` and `environments.allowedImagePrefixes`. A private repository needs a pull credential, as GHCR's private packages do now (step 4, #218): on a virtual machine with k3s, a Secret `mix ehos.install` writes from a key of a service account that may only read the repository, given to EHOS's own pods (`imagePullSecrets`) and to environments (`environments.imagePullSecret`); on GKE, the nodes' own service account, which needs no Secret |
| Cloud Storage | Nothing yet | Configuration | CloudNativePG backs up to a bucket natively; the backups this plan leaves out land there |
| Cloud SQL, for EHOS's own database | CloudNativePG's `Cluster` | Configuration, untried | The chart's external database (`governance.database.cloudnativepg.enabled: false` and the secrets naming its URLs, TLS verified against its CA); the installer creates the runtime role `ehos_app` that D-39 needs |
| Secret Manager, for EHOS's own secrets | Secrets the chart or the operator writes | Configuration and a record | The chart takes the session key, the signing keys and the SMTP password from `existingSecret`s, so External Secrets Operator can fill them from Secret Manager without code; it is a new component in the security model, so it gets a record first |
| GKE | k3s on the machine | Work and a record | The chart is tied to Traefik (the unavailable page, the environments' egress rule to its pods, `ingressClassName`), and NetworkPolicy needs Dataplane V2; never run. Access comes from `gcloud get-credentials`, so the SSH tunnel goes. Several days |
| Cloud SQL, for applications' data | CloudNativePG's `Database` and `DatabaseRole`, made by the operator ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-57](../adr/0057-several-production-environments-and-resources-apart.md)) | Not yet | "An external, platform-unmanaged database bound to an application" is a later stage in ARCHITECTURE.md; a design of its own |
| Secret Manager, for applications' secrets | — | Not yet | Applications' secrets are Stage 8, not yet designed; Secret Manager could be one of its backends then |

What it costs a client of 10 to 15 people, a month, roughly: a virtual machine with k3s, 50–60 USD
(25–35 on a start and stop schedule); with Artifact Registry, Cloud Storage and Secret Manager
added, a few dollars more; GKE with Cloud SQL and a load balancer, about 100–150 USD.

**The recommendation recorded with the user:** for a small client, the virtual machine with k3s,
plus the managed services that take work off us for almost no cost (Artifact Registry, backups in
Cloud Storage, Secret Manager through External Secrets once its record is accepted). GKE and Cloud
SQL double the cost for high availability and scaling one application does not need; they are for
a larger client, or one whose policy requires them.

## Risks

- **Oracle reclaims idle Always Free instances** whose CPU (95th percentile), network and memory
  all stay under 20% for seven days. Measured on 7 October 2026 with EHOS installed and no
  application: 2015 MiB of 12 GB, 16%, and 15% of the CPU, so all three can be under the line.
  The plan assumed memory would keep it above; it does not. A Pay As You Go account is not
  documented as exempt. Step 5's application adds some; step 6 measures again, and the
  installation can be recreated from nothing by steps 3 and 4 if it is reclaimed. Whether to keep
  it above the line deliberately is the user's choice, not a workaround to slip in.
- **Ampere capacity** in the home region may be exhausted when the server is created. A Pay As You
  Go account makes it rarer; `mix ehos.server up` is simply run again.
- **The Always Free allowance already halved once** (4 OCPUs and 24 GB until June 2026, 2 and 12
  now). The stage needs about 6 GB, so it fits, but nothing guarantees the next change.
