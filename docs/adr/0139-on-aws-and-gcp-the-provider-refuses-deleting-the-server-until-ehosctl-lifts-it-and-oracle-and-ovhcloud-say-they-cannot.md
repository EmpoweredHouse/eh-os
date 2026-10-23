---
status: accepted
date: 2026-10-23
decision-makers: [Emil]
consulted: []
---

# D-139 · On AWS and GCP the provider refuses deleting the server until `ehosctl` lifts it, and Oracle and OVHcloud say they cannot

## Context and problem statement

`ehosctl server down` removes an installation's server, its network and its disk, with EHOS's
database and every application's on it, and releases its address. There are no backups yet
([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)), so nothing removed can be brought
back. Until ehosctl 0.25 a single `y` confirmed it, the installation could come from
`ehosctl login`'s current context, and nothing at the provider stopped the server being deleted,
from `ehosctl`, from the provider's console or CLI, or from a `tofu destroy` run by hand.

ehosctl 0.25 makes `down` ask for the installation's name and say what is lost
([ehos-tools#435](https://github.com/EmpoweredHouse/ehos-tools/pull/435)). That guards only
`ehosctl`. The server is described by eh-os's OpenTofu modules, one per provider (`deploy/tofu/`,
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
[D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md),
[D-127](0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md)),
and taken from EHOS's release by `ehosctl`
([D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
Whether the provider itself should refuse, and how `down` then gets past it, is a choice between
options with different costs, and the four providers do not offer the same thing.

## Decision drivers

1. A server is not deleted by a mistake made anywhere: the console, the provider's API or CLI,
   OpenTofu, `ehosctl`.
2. `ehosctl server down` and `up --replace` still work in one command, with no step in a console.
3. The protection says what it guards, and where a provider has none the module says so rather
   than pretend.
4. A destroy that stops halfway does not leave a server running, billed and unreachable.
5. A server made by an earlier release gets the same protection without being made again.

## Considered options

1. **The provider's own deletion protection, on by default where it exists, lifted by the tools
   that remove the server.**
2. **OpenTofu's `lifecycle { prevent_destroy = true }`** on the instance.
3. **No protection at the provider**: only `ehosctl`'s typed confirmation.
4. **A protection on every provider**, with an IAM policy on Oracle and a Nova lock on OVHcloud.

## Decision outcome

Chosen option: **1, the provider's own protection**. It is the only option that keeps drivers 1,
2 and 3 together. 2 stops only OpenTofu, and `down` with it; 3 leaves the console and the CLI
open; 4 needs what the modules cannot reach.

- **AWS**: `aws_instance.server` sets `disable_api_termination` from a `deletion_protection`
  variable, `true` by default, and `force_destroy = true`. `force_destroy` lives in OpenTofu's state
  alone: hashicorp/aws (6.66.0, `resourceInstanceDelete`) turns termination protection off before
  it terminates the instance only when it is set. So the console, the API and the CLI are refused,
  and OpenTofu, `down` included, lifts it as it destroys.
- **GCP**: `google_compute_instance.server` sets `deletion_protection` from the same variable,
  `true` by default. OpenTofu is refused too, so `ehosctl server down`, and `up --replace` when it
  replaces the server, first apply a plan targeted at the instance with the variable `false`,
  applied only when that plan changes that one attribute from true to false and nothing else
  (`EhosPlatform.Server`, ehos_platform 0.11.0). Should they stop after the lift, they say so, and
  the next `up` turns it back on.
- **Oracle and OVHcloud**: no protection. Their modules say why: Oracle has none on an instance,
  only an IAM policy denying `INSTANCE_DELETE`; OVHcloud's Nova lock is not exposed by the
  OpenStack provider, so `down` could not lift it.
- A server made by an earlier release is protected once `ehosctl server up --version` moves it to
  these modules, an in-place change.

### Consequences

- Good, because on AWS and GCP a server cannot be deleted from the provider's console, API or CLI
  by someone who has not first turned the protection off.
- Good, because `down` and `up --replace` stay one command each.
- Bad, because **an `ehosctl` older than 0.25 cannot remove a server on GCP**: its `down` removes
  the firewall rules, then stops at the server, which keeps running, unreachable and billed.
  Mitigation: the changelog marks the change breaking and says to move to 0.25 first; eh-os pins
  ehosctl 0.25.0 for its own server check.
- Bad, because **a `tofu destroy` run by hand on GCP stops halfway** for the same reason. That is
  the protection working, but it leaves the server without its rules. Mitigation:
  `docs/INSTALLING.md` says so, and that `down` is the way to remove it.
- Bad, because **on AWS a `tofu destroy` run by hand is not stopped**: `force_destroy` lifts the
  protection for any OpenTofu run, not only `down`'s. The alternative, `down` lifting it on AWS as
  on GCP, would have needed `force_destroy = false` and a lift in `ehosctl` for a guard against a
  person already running OpenTofu against the installation's state.
- Bad, because **the protection guards against a mistake, not against a person**: whoever may
  change the instance may turn it off. A deliberate deletion is a matter of who holds the
  provider's rights.
- Bad, because **Oracle and OVHcloud are not protected** by the module. Mitigation: their modules
  and `docs/INSTALLING.md` say so, and name Oracle's IAM policy as what an operator can add.
- Neutral: OpenTofu loads `*.auto.tfvars` from the module's directory, which could set the
  variable to `false`. Writing there needs write access to the modules, which could change
  anything else as well.

### Confirmation

- `test/ehos/dev/tofu_modules_test.exs`, "the providers with deletion protection set it from the
  variable down lifts": AWS's `disable_api_termination` and `force_destroy = true`, GCP's
  `deletion_protection`, and the variable's `default = true`. Removing `force_destroy`, or setting
  GCP's default to `false`, turns it red.
- In ehos-tools, ehos_platform's tests of the lift, and ehosctl's of `down` refusing anything but the
  installation's name.
- `mix ehos.tofu.check`: the four modules formatted and valid.

## Pros and cons of the options

### 1. The provider's own deletion protection

- Good, because it guards every path to the provider, not only OpenTofu or `ehosctl`.
- Good, because a variable switches it, so `down` can lift it with a plan of one attribute.
- Bad, because each provider's protection behaves differently towards OpenTofu, so the lift
  differs too (AWS through `force_destroy`, GCP through a targeted apply).
- Bad, because two providers have none.

### 2. `lifecycle { prevent_destroy = true }`

- Good, because it is the same on every provider.
- Bad, because it stops only OpenTofu: the console and the CLI are open.
- Bad, because it cannot be switched by a variable, so `down` could not lift it without editing
  the module.

### 3. No protection at the provider

- Good, because nothing changes for an older `ehosctl` or a hand-run `tofu destroy`.
- Bad, because the console, the API and the CLI delete the server with nothing to stop them.

### 4. A protection on every provider

- Good, because all four providers would be alike.
- Bad, because Oracle's only guard, an IAM policy, is the tenancy administrator's, outside what the
  module may write, and must allow `down`.
- Bad, because the OpenStack provider does not expose Nova's lock, so `down` could not remove a
  locked server.

## More information

Decided under [ehos-tools#430](https://github.com/EmpoweredHouse/ehos-tools/issues/430), whose
comments hold the discussion, including the correction that AWS lifts termination protection only
through `force_destroy`. Built in [ehos-tools#435](https://github.com/EmpoweredHouse/ehos-tools/pull/435)
(ehosctl 0.25.0, ehos_platform 0.11.0) and [#946](https://github.com/EmpoweredHouse/eh-os/pull/946).

Revisit when backups exist ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)), which
change what a mistaken deletion costs, or when Oracle or the OpenStack provider gains a protection
OpenTofu can switch.
