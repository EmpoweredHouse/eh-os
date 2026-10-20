---
status: accepted
date: 2026-10-20
decision-makers: [Emil]
consulted: []
---

# D-127 · A server on OVHcloud is a Public Cloud instance, described with the OpenStack provider, behind a floating IP

Extends [D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)
with a fourth provider, `ovh`.

## Context and problem statement

An installation's server is made in Oracle Cloud, AWS or GCP
([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
D-83). Emil asked for OVHcloud as well: a European provider, priced below AWS and GCP for the same
size, that some companies prefer to keep their data with. A provider has to meet what the other
three meet: a virtual machine with cloud-init on which the shared first-boot document installs
k3s; SSH admitted only from the operator's addresses; HTTP and HTTPS from anywhere; an address
that outlives the server
([D-124](0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md));
a size changed in place
([D-84](0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md));
credentials where the provider's own tools keep them; and an OpenTofu provider pinned by a lock
file.

OVHcloud sells several products that run a server. Public Cloud instances are OpenStack: Nova
machines, Neutron networks, security groups and floating IPs. VPS are monthly products with no
security groups or floating IPs of that kind. Managed Kubernetes replaces k3s and cloud-init, so
it would be an installation into an existing cluster
([D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)),
not a server EHOS makes. Two OpenTofu providers describe Public Cloud: OVHcloud's own `ovh/ovh`,
and OpenStack's `terraform-provider-openstack/openstack`.

## Decision drivers

1. The same contract as the other modules: k3s by the shared cloud-init, SSH only from the
   operator, an address that outlives the server, a resize in place.
2. Credentials where the provider's tools keep them, never in the installation's files.
3. A provider whose resources and behaviour are documented and pinned.
4. Low cost for a first installation.

## Considered options

1. **Public Cloud with the `openstack` provider**, the server behind a floating IP on a network of
   the installation's own
2. Public Cloud with the `ovh/ovh` provider
3. A VPS
4. Managed Kubernetes

## Decision outcome

Chosen option: **"Public Cloud with the `openstack` provider"**, because it is the only one that
meets every driver: `openstack_compute_instance_v2` resizes the server it has when its flavor
changes, where `ovh/ovh`'s `ovh_cloud_project_instance` makes a new one, and security groups and
floating IPs are resources of their own.

- **The module**, `deploy/tofu/ovh`: a network, a subnet and a router to `Ext-Net` of the
  installation's own; a security group admitting 22 from `ssh_from`, 80 and 443 from anywhere and
  ICMP's fragmentation-needed, with OpenStack's default egress; a port in that group; the
  operator's key pair; an Ubuntu 24.04 instance on that port, its user-data the shared
  `k3s.yaml.tftpl`; and a floating IP from `Ext-Net`, associated with the port, which is
  `public_ip`. The image and the user-data are ignored after creation, as on the other three.
- **The size** is a flavor, `--instance-type` as on AWS and GCP. The default is **`d2-8`**
  (4 vCores, 8 GB, 50 GB disk), the discovery line's, Emil's choice for its price. Classic flavors
  resize up only: OpenStack refuses a flavor with a smaller disk before it stops anything. That is
  said in INSTALLING.md, not worked around.
- **The region** defaults to **`GRA11`** (Gravelines), the largest Public Cloud region; `--region`
  names another, such as `SBG5`. These regions have one availability zone, so
  `--availability-domain` takes only 0 there.
- **The credentials** are a `clouds.yaml` entry, as OpenStack's own client reads it
  (`~/.config/openstack/clouds.yaml`), named by `--os-cloud`, else `OS_CLOUD`, else `ovh`. Every
  other `OS_*` variable is taken out of OpenTofu's environment, so the entry is the only source.
- **The identity** of the server's place is the project and the region. The project's ID is read
  from the authentication's scope after the first apply and recorded, as AWS's account is. The
  provider takes the project from the `clouds.yaml` entry alone, so the module holds the scope to
  the recorded project in a postcondition, which every plan evaluates; and since a destroy and a
  targeted refresh read no data source, `ehosctl server` runs a plan that changes nothing before
  `down`, `tunnel` and `status`. Credentials that scope another project are refused before
  anything is read into the state or removed.
- **The architecture** is amd64: no Arm flavor was found in Public Cloud. The image's amd64 leg
  ([D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md))
  runs there, as on GCP.

### Consequences

- Good, because a company that wants its server with a European provider has one, at about €26 a
  month for `d2-8`, below AWS and GCP.
- Good, because nothing above the module changes: the cloud-init, the tunnel, the install and the
  upgrade are the same as on the other providers.
- Bad, because the floating IP needs a router to `Ext-Net`, a little more to make and to pay for
  (a few euros a month) than an Elastic IP.
- Bad, because the project cannot be pinned in the provider, as AWS's account is: `down`,
  `tunnel` and `status` pay for one more plan, a few seconds, to check it.
- Bad, because a server cannot be made smaller in place on a classic flavor. Mitigation: OpenStack
  refuses it before it stops the server, and INSTALLING.md says so.
- Bad, because the discovery line shares its vCores and promises no sustained performance.
  Mitigation: `--instance-type b3-8` names a general-purpose flavor of the same memory.
- Bad, because the module is not yet run against OVHcloud, as AWS's and GCP's were not when they
  were added: the image's name, the router and the floating IP's survival across `--replace` are
  read from documentation, not seen. Mitigation: the module says it is a draft, as theirs do, and
  its real run waits with theirs, in #273, by Emil's choice.
- Neutral: the server check's CI workflow stays on Oracle; OVHcloud offers no GitHub OIDC, so a
  run there would need a long-lived application credential in the protected environment, like
  Oracle's ([D-85](0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md)).

### Confirmation

- `mix ehos.tofu.check` formats and validates `deploy/tofu/ovh` against its lock file.
- `Ehos.Dev.TofuTest`, "every module's address is a resource of its own that outlives the server",
  holds the module's `public_ip` to the floating IP.
- `mix ehos.release.file` refuses a release whose modules lack `deploy/tofu/ovh/main.tf`.
- In ehos-tools, `EhosPlatform.Server.ProviderTest` and `EhosPlatform.ServerTest` hold the
  provider's variables, credentials, identity, size and environment.
- The real run, `up`, `install`, `down` on an OVHcloud project, with AWS's and GCP's in #273, is
  what makes the module more than a draft.

## Pros and cons of the options

### Public Cloud with the `openstack` provider

- Good, because the flavor changes in place, and security groups and floating IPs are resources
  of their own.
- Good, because `clouds.yaml` is where OpenStack's client keeps credentials.
- Bad, because not OVHcloud's own provider, though the one OpenStack maintains.

### Public Cloud with the `ovh/ovh` provider

- Good, because OVHcloud's own, with its API keys or OAuth2.
- Bad, because a flavor change replaces the instance, against D-84, and its instance resource
  takes no security group.

### A VPS

- Good, because the cheapest.
- Bad, because ordered monthly, with no security groups or floating IP in Public Cloud's sense,
  and a weaker API to describe it with.

### Managed Kubernetes

- Good, because OVHcloud runs the cluster.
- Bad, because it is not a server EHOS makes: k3s and cloud-init go, and it belongs with
  installing into an existing cluster (D-79), a decision of its own.

## More information

Decided under [#742](https://github.com/EmpoweredHouse/eh-os/issues/742); the plan is
[a-server-on-ovhcloud.md](../plans/a-server-on-ovhcloud.md). Sources: the OpenStack provider's
[`openstack_compute_instance_v2`](https://registry.terraform.io/providers/terraform-provider-openstack/openstack/latest/docs/resources/compute_instance_v2)
(a flavor change resizes the server); `ovh/ovh`'s
[`ovh_cloud_project_instance`](https://registry.terraform.io/providers/ovh/ovh/latest/docs/resources/cloud_project_instance)
(the flavor forces a new resource); OVHcloud on
[floating IPs](https://docs.ovhcloud.com/en/guides/public-cloud/network-services/attach-floating-ip-to-instance)
and [prices](https://www.ovhcloud.com/en/public-cloud/prices/).

Revisit when OVHcloud offers Arm flavors, or GitHub OIDC for its projects.
