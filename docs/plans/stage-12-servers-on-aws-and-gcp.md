# Stage 12 · Servers on AWS and GCP

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens is under the [Stage 12 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/4);
a step's issue is opened when the step starts.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, D-83, the stage in ROADMAP.md and TESTING.md | ☑ merged on 8 October 2026 (`cc87d24`), D-83 accepted | [#264](https://github.com/EmpoweredHouse/eh-os/issues/264); PR #265 |
| 1 · `mix ehos.server` names the provider (D-83) | ☑ merged on 8 October 2026 (`ff77413`) | [#267](https://github.com/EmpoweredHouse/eh-os/issues/267); PR #268 |
| 2 · `deploy/tofu/aws` (D-83) | ☑ merged on 8 October 2026 (`4395bd7`), untested against AWS | [#269](https://github.com/EmpoweredHouse/eh-os/issues/269); PR #272 |
| 3 · `deploy/tofu/gcp` (D-83) | ☑ merged on 8 October 2026 (`4395bd7`), untested against GCP | [#270](https://github.com/EmpoweredHouse/eh-os/issues/270); PR #272 |
| 4 · INSTALLING.md for each provider, and the real runs as an issue | ☑ merged on 8 October 2026 (`3244278`) | [#276](https://github.com/EmpoweredHouse/eh-os/issues/276); PR #277; real runs [#273](https://github.com/EmpoweredHouse/eh-os/issues/273) |
| 5 · Close the stage | ☑ closed on the merge of `docs/evidence/stage-12.md` | [#279](https://github.com/EmpoweredHouse/eh-os/issues/279) |

**Current:** the stage is closed. Its record is [evidence/stage-12.md](../evidence/stage-12.md);
the runs on AWS and GCP stay open in issue #273 under the milestone.

**Next:** none in this stage; issue #273 once an account exists.

## Context

Stage 10 made an installation's server in Oracle Cloud with OpenTofu, installed EHOS on it, and
measured the path from nothing to an application serving
([evidence](../evidence/stage-10.md)). [D-77](../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
already says one root module per provider, and Stage 10's plan worked out what a second provider
changes ("The next provider"): `mix ehos.server` learns the provider, and each provider gets a
module with the same variables and outputs. Everything above the server, cloud-init and k3s, `mix
ehos.install`, the image and every deployment, stays as it is.

The first client may run on AWS or GCP. The user asked on 8 October 2026 for both to be built now,
before a client names one, and before any account exists to try them: **both are built untested**,
marked so where an operator would read it, and the real runs are an issue filed at the end of the
stage, so they are not forgotten. What each server is, and its cost, is
[D-83](../adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md):
an EC2 `t4g.large` with an Elastic IP in `eu-central-1`, and a Compute Engine `e2-standard-2` with
a static address in `europe-west3`.

## What the user does

- Accepts or amends D-83 (step 0).
- Merges each step's pull request.
- Later, outside this stage: an AWS account with a profile in `~/.aws`, and a GCP project with
  billing and `gcloud auth application-default login`, for the runs the closing issue asks for.

## The steps

### 0 · This plan, D-83, the stage in ROADMAP.md and TESTING.md

**Done when** D-83 is accepted by the user and this pull request is merged.

### 1 · `mix ehos.server` names the provider (D-83)

`up --provider oci | aws | gcp`, Oracle by default. Where `up` made the server, the provider, the
account and the region, is written to `~/.ehos/<name>/installation.json` just before the first
apply (not to `server.tfvars.json`, which OpenTofu reads as the module's variables), and read from
there by every command. Another provider, account or region is refused: OpenTofu would refresh
the state against a place where nothing is, drop every resource and make them again, leaving the
first server running where no command reaches it. Each
provider is a small description, not a code path: its module (`deploy/tofu/<provider>`), how its
credentials are found (`~/.oci/config`; an AWS profile, `AWS_PROFILE` or `--aws-profile`; a GCP
project, `--gcp-project`, with Application Default Credentials), its server's resource address for
the plan check that refuses to replace a server, and whether the capacity hint applies. The
availability domain becomes the zone on AWS and GCP. An installation made before this step, with
no provider written, is Oracle's.

**Done when** unit tests show each provider's module, variables and resource address reaching
`tofu`, a replacing plan refused on each, and an existing Oracle installation read unchanged; `mix
precommit` passes.

### 2 · `deploy/tofu/aws` (D-83)

A VPC with one public subnet, an internet gateway and its route, a security group (22 from
`ssh_from`, 80 and 443 from anywhere), an EC2 `t4g.large` on Canonical's Ubuntu 24.04 for arm64
(AMI from Canonical's SSM parameter), a 30 GB gp3 root volume, IMDSv2 required with a hop limit of
1, the shared cloud-init document as `user_data`, and an Elastic IP. Outputs `public_ip` and
`ssh_user`. The provider `hashicorp/aws`, pinned in a lock file for both workstation platforms and
CI's, and validated by `mix ehos.tofu.check`. Marked untested in its own README until the closing
issue's run.

**Done when** `mix ehos.tofu.check` validates it in CI, and `tofu plan` with sample variables
renders the resources without credentials where the provider allows it.

### 3 · `deploy/tofu/gcp` (D-83)

A VPC network with one subnet, firewall rules (as on AWS), a static external address, and an
`e2-standard-2` on `ubuntu-os-cloud`'s `ubuntu-2404-lts-amd64` with a 30 GB balanced disk, the SSH
key and the cloud-init document in its metadata, project-wide keys blocked and OS Login off on the
instance, and no service account roles. Outputs as on AWS. The provider `hashicorp/google`, pinned
and validated the same way. Marked untested likewise.

**Done when** as step 2.

### 4 · INSTALLING.md for each provider, and the real runs as an issue

`docs/INSTALLING.md` gains, per provider, what account and credentials it needs and its one `up`
line, under a plain warning that the module has not run against the provider yet. The issue the
user asked for is filed under this milestone and left open when the stage closes: on each of AWS
and GCP, Stage 10's step 3 checks (made from nothing, tunnel and a ready node, 6443 closed, 80 and
443 open, `mix ehos.install`, an application serving, `down` leaving nothing), with the time from
nothing.

**Done when** the guide's sections are merged and the issue is open.

### 5 · Close the stage

`docs/evidence/stage-12.md`, the roadmap's status line, the milestone closed with the real-runs
issue left open under it.

## Not in this stage

- **Running on AWS or GCP.** No account exists yet; the issue filed in step 4 carries it.
- **Managed services** (Artifact Registry, Secret Manager, Cloud SQL, GKE: #254 to #257), a
  shared state backend (#251), backups (#249) and a client's domain (#248).
- **Lightsail, x86 on AWS, Ampere on GCP**: considered in D-83, each a module of its own later.

## Risks

- **A module that never ran can be wrong in ways validation does not see**: an image filter that
  matches nothing, a quota, an organisation policy that refuses an external address or metadata
  keys. The issue's real run is what finds them; until then, the guide says so.
- **Cost**: unlike Oracle's free tier, both providers charge from the first minute, about 2 USD a
  day per server. `down` removes everything, the addresses included.
