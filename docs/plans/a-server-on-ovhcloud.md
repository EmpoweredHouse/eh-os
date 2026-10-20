# A server on OVHcloud (D-127)

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on [#742](https://github.com/EmpoweredHouse/eh-os/issues/742), the issue D-127 is
decided under (`CONTRIBUTING.md`, "Where the work is recorded").

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · D-127 and this plan | ☑ merged 2026-10-20 | [#742](https://github.com/EmpoweredHouse/eh-os/issues/742); [#743](https://github.com/EmpoweredHouse/eh-os/pull/743) |
| 2 · `deploy/tofu/ovh` | ☑ merged 2026-10-20 | [#742](https://github.com/EmpoweredHouse/eh-os/issues/742); [#743](https://github.com/EmpoweredHouse/eh-os/pull/743) |
| 3 · `--provider ovh` in ehos-tools | ☑ merged 2026-10-20 | [#742](https://github.com/EmpoweredHouse/eh-os/issues/742); EmpoweredHouse/ehos-tools#349 |
| 4 · The real run on an OVHcloud project | deferred | with AWS's and GCP's, in [#273](https://github.com/EmpoweredHouse/eh-os/issues/273) |

**Current:** done. Steps 1 to 3 are merged (#743, EmpoweredHouse/ehos-tools#349); `--provider ovh`
reaches operators with the next releases of EHOS and `ehosctl` (0.19.0). Step 4, the real run, is
deferred by Emil's choice to #273, with AWS's and GCP's first runs.

## Context

[D-127](../adr/0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md)
adds OVHcloud's Public Cloud as a fourth place for an installation's server, beside Oracle, AWS and
GCP ([D-83](../adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)):
an OpenStack instance described with the `openstack` OpenTofu provider, `d2-8` in `GRA11` by
default, behind a floating IP that outlives it. Emil chose these on 20 October 2026, without an
OVHcloud account yet, so the module is built and checked without one and stays a draft, as AWS's
and GCP's did ([Stage 12](stage-12-servers-on-aws-and-gcp.md)), until step 4.

## Steps

### 1 · D-127 and this plan

eh-os. The record, its index row, this plan, and Installation and upgrade's records in
`maturity.yml`. Emil accepted D-127 on 20 October 2026.

### 2 · `deploy/tofu/ovh`

eh-os, in the same pull request as step 1.

- The module: provider `openstack` pinned, with the lock file for the platforms the others lock;
  a network, subnet and router to `Ext-Net`; a security group (22 from `ssh_from`, 80 and 443,
  ICMP type 3 code 4); a port in it; the key pair; an Ubuntu 24.04 instance with the shared
  cloud-init, the image and user-data ignored after creation; a floating IP associated with the
  port. Outputs `public_ip`, `ssh_user` and `project_id`, which `up` records; a postcondition on
  the authentication's scope holds every plan to it, and ehosctl plans before `down`, `tunnel` and
  `status`, which would otherwise read no data source.
- `mix ehos.release.file` requires `deploy/tofu/ovh/main.tf`; `Ehos.Dev.TofuTest`'s D-124 test
  holds `public_ip` to the floating IP; `mix ehos.tofu.check` validates the module.
- INSTALLING.md's providers, with what OVHcloud needs; CHANGELOG.

### 3 · `--provider ovh` in ehos-tools

`EhosPlatform.Server.Provider`'s `:ovh`: variables (`os_cloud`, `region`, `project_id`), the
instance's address, console and capacity hints, `--instance-type` as `flavor_name`, identity
(project and region), the pinned project, `OS_*` out of OpenTofu's environment. `ehosctl server`
takes `--os-cloud`; `ehosctl doctor` reports the `clouds.yaml` entry. README, golden path,
changelogs. Built on EmpoweredHouse/ehos-tools#346.

### 4 · The real run on an OVHcloud project

Deferred: Emil chose on 20 October 2026 to run it later, with AWS's and GCP's, in #273. Emil's account and a `clouds.yaml` entry. `ehosctl server up --provider ovh`, `install`, an
application serving, `up --instance-type` to a larger flavor keeping the address, `up --replace`
keeping the address, `down` removing everything. What it shows goes on #742; the module's draft
note goes once it passes.

## Not in this plan

- The server check's CI workflow on OVHcloud: it needs a long-lived application credential in the
  protected environment (D-85), Emil's to decide once the real run has passed.
- Managed Kubernetes on OVHcloud: an installation into an existing cluster (D-79), not a server.

## Risks

- The image's name (`Ubuntu 24.04`), `Ext-Net`, the router and the floating IP behaving as
  OpenStack's documentation says are read, not seen, until step 4.
- The subnet names OVHcloud's resolver (`213.186.33.99`); whether the first boot resolves through
  it from behind the router is seen only in step 4.
- A `secure.yaml` beside `clouds.yaml`, which OpenStack's client merges into the entry, is not
  read by ehosctl; the scope check still holds the project, whatever it adds.
- A smaller classic flavor is refused by OpenStack; a flex flavor may behave otherwise.
