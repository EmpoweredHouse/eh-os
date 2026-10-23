---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-84 · `mix ehos.server up` takes the server's size in the provider's own terms, keeps it, and resizes a server in place

*Amended on 23 October 2026 ([#892](https://github.com/EmpoweredHouse/eh-os/issues/892)):* two
installations of 1 OCPU each do not fit Oracle's free tier usefully. EHOS's own pods request about
one CPU, so on a 1-OCPU server an application's grants Job and rollouts can wait for good; the free
tier is one installation of 2 OCPUs, and `ehosctl install` warns of a smaller cluster.

## Context and problem statement

[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
and [D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)
fix one size per provider: an Oracle `VM.Standard.A1.Flex` with 2 OCPUs and 12 GB, an EC2
`t4g.large`, a Compute Engine `e2-standard-2`. Each module already has the size as a variable
(`ocpus` and `memory_gbs`, `instance_type`, `machine_type`), but `mix ehos.server up` sets none of
them, so a server is always the default.

Issue #253 asks for the size to be chosen, and kept between runs as the availability domain is, so that
two installations can share one cloud account: another client's, or a test beside a trial. On
Oracle that matters most. Its Always Free tier covers 2 OCPUs and 12 GB of Ampere in all, since
June 2026 (D-77), so the default server takes all of it, and a second free installation in the
same tenancy fits only if each takes 1 OCPU and 6 GB. On AWS and GCP the size is a cost: a small
client and a large one want different machines.

Two things are open: what the options look like across three providers whose sizes are different
kinds of thing, and what `up` does when an existing server is asked for another size.

## Decision drivers

1. **No surprise for a server that exists**: what `up` refused before (removing or replacing the
   server without `--replace`) it still refuses, and running `up` without options never changes the
   size.
2. **The provider's own vocabulary**, so an operator can look a size up in the provider's price
   list and console.
3. **One source of defaults**: the modules' variables, already reviewed in D-77 and D-83.
4. **Small surface**: as few options as the providers need.

## Considered options

For the options:

1. **The provider's own terms**: `--ocpus` and `--memory-gb` on Oracle; `--instance-type` on AWS
   and GCP, which sets the EC2 instance type or the Compute Engine machine type. An option of
   another provider is refused.
2. **EHOS's own sizes**: `--size small | medium | large`, each mapped to a shape, a type and a
   machine type per provider.
3. **Raw module variables**: a `--var key=value` passed through to OpenTofu.

For another size on a server that exists:

- **A. In place**: the plan updates the instance, which each provider does by stopping and
  starting it, keeping its disk and its address; `up` lets it through as it lets a firewall change
  through, and says the server will restart.
- **B. Only with `--replace`**: treat a resize like a replacement.

## Decision outcome

Chosen options: **1 and A**, accepted by the user on 8 October 2026.

- `up --ocpus N --memory-gb N` on Oracle; `up --instance-type T` on AWS (an arm64, Graviton type,
  since the image is arm64) and on GCP (an x86 machine type, since the image is amd64). Any of them
  on another provider, or on a command other than `up`, is refused before anything runs.
- What is given is written to the installation's `server.tfvars.json`, and a later `up` without
  the option keeps it, as `--availability-domain` is kept. What was never given is left out, so
  the module's default applies: the defaults stay where D-77 and D-83 put them.
- Another size on a server that exists is an in-place update: Oracle changes a flex shape's
  OCPUs and memory and restarts the instance; the AWS provider stops the instance, changes its
  type and starts it; Compute Engine changes a machine type only on a stopped instance, which the
  module now allows (`allow_stopping_for_update`). The disk and the address (Elastic IP, static
  address, Oracle's public IP) stay. `up` says the server will restart before it applies, when the
  plan updates the instance in place.
- The plan check is unchanged: a size whose plan replaces the server is refused without
  `--replace`. That happens on AWS when the region's zones that offer the new type are not those
  that offered the old one, so the server's zone index names another zone. A plan that is refused
  or fails, a module's validation included, puts the previous variables back, so the size asked is
  not kept.
- The modules check what they can at plan time: on Oracle, whole OCPUs from 1 and 1 to 64 GB per
  OCPU; on AWS, a precondition that the type is arm64, and CPU credits set only on a burstable
  type; on GCP, a validation that admits only the x86 series that take a pd-balanced disk (E2, N1,
  N2, N2D, T2D, C2, C2D, C3, C3D), since the Arm series cannot boot the image and the newer series
  take only Hyperdisk.

### Consequences

- Good, because two installations fit one Oracle tenancy (`--ocpus 1 --memory-gb 6` each within
  the free tier), and a client's server on AWS or GCP can be sized to the client.
- Good, because a size, once given, is part of the installation, and an `up` that only renews the
  admitted SSH addresses never resizes anything.
- Bad, because a resize restarts the server, so every application on it is down for a few minutes,
  and on Oracle the restart needs Ampere capacity at that moment, as making a server does.
  Mitigation: `up` says so before it applies, and the operator chose the moment by giving the option.
- Bad, because the options differ by provider, so a size does not carry from one provider to
  another. Neither does anything else of a server's (D-83's place), so nothing is lost.
- Bad, because a type the provider refuses only once the server is stopped, such as one its zone
  does not offer, leaves it stopped. Mitigation: the modules refuse what they can at plan time,
  and `docs/INSTALLING.md` says how to start the server again.
- Bad, because on GCP `allow_stopping_for_update` lets any change that needs a stopped instance
  through, not only the machine type. What the module sets is reviewed code, and the operator's
  options reach only the size.
- Bad, because a type's name is checked only for its shape in EHOS; that it exists, and that the
  account may run it, is known only to the provider at plan or apply time.
- Neutral: Oracle's Always Free allowance covers a tenancy, not a server; EHOS does not add up the
  installations in a tenancy, and a Pay As You Go account is billed for what is beyond it.

### Confirmation

- `Ehos.Dev.Server.ProviderTest` (`size/3`): each provider's options, the recorded size kept,
  another provider's options refused, and every size variable declared by its module.
- `Ehos.Dev.ServerTest`: the size is kept between runs and a resize is announced; two
  installations in one home keep their files, state and OpenTofu data apart; a second
  installation's tunnel takes a port no other holds.
- `mix ehos.tofu.check` validates the modules' new checks.
- Not yet confirmed: a resize and two installations against a real account (#253).

## Pros and cons of the options

### 1. The provider's own terms

- Good, because a value is what the provider's price list and console call it, and any of the
  provider's sizes is reachable.
- Bad, because there are three options, and which apply depends on the provider.

### 2. EHOS's own sizes

- Good, because one option reads the same everywhere.
- Bad, because EHOS would maintain a table of shapes per provider and region, and a client who
  needs a size between two of them cannot have it. An Oracle flex shape has no fixed sizes at all.

### 3. Raw module variables

- Good, because nothing new is written in Elixir.
- Bad, because it opens every variable, the account and the region among them, which `up` holds
  to the recorded place (D-83), and an operator would need to know the modules' names.

### A. In place

- Good, because the disk, the address, and every database on the server stay.
- Bad, because the server restarts.

### B. Only with `--replace`

- Good, because every change that stops the server would be explicit.
- Bad, because replacing loses everything on the server when the provider could have kept it, and
  the operator already said what they wanted by giving a size.

## More information

Decided under #253, which holds the discussion; accepted by the user on 8 October 2026. The real run, two installations made, reached,
resized and removed in one account, is left to the user there.

- Oracle Cloud, "Compute Shapes", flexible shapes: Ampere A1 from 1 to 64 GB of memory per OCPU;
  changing a running instance's shape restarts it.
- Terraform AWS provider, `aws_instance.instance_type`: changed in place by stopping and starting
  the instance.
- Terraform Google provider, `google_compute_instance.allow_stopping_for_update`: required for a
  change of `machine_type` on a running instance.
- Revisit when an installation runs on more than one server, when sizes are chosen for clients
  often enough that named sizes earn their table, or when Oracle's free allowance changes again.
