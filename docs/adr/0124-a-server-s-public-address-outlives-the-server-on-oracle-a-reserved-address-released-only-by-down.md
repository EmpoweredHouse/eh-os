---
status: accepted
date: 2026-10-19
decision-makers: [Emil]
consulted: []
---

# D-124 · A server's public address outlives the server: on Oracle a reserved address, attached to the server and released only by `down`

## Context and problem statement

[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
made the Oracle server with an ephemeral public address (`assign_public_ip = true`).
[D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)
asked for an address that survives a restart or a stop (its driver 3), and gave AWS an Elastic IP
and GCP a static address. Oracle needed nothing for that: an ephemeral address survives a stop
and a resize ([D-84](0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md)).
It is lost only when the instance is terminated, by `ehosctl server up --replace`, by a move to
another availability domain, or by `down`.

Two parties outside the installation now admit it by its address:

- **A mail relay.** The `taxvision` and `rehmed` installations send mail through Google Workspace's
  SMTP relay, which admits each by its IP alone, with no user or password
  ([D-36](0036-mail-over-verified-smtp.md); eh-os#250).
- **An API that binds its key to the caller's address.** TaxVision's key to GUS's REGON register
  (BIR 1.2) is bound by GUS to the addresses named in the request
  ([ehos_taxvision#3](https://github.com/EmpoweredHouse/ehos_taxvision/issues/3)).

On Oracle each of them breaks, without a word, the first time the server is made again. The
console's host and every application's are derived from the address
(`ehos.<a-b-c-d>.sslip.io`), so they change with it too. An installation then has to be told
its own new address, as it already must for the relay.

## Decision drivers

1. **The address outlives the server.** It stays the installation's across a replacement, so
   what outside the installation admits by address, and the hosts derived from it, keep working.
2. **The same on every provider.** AWS and GCP already keep an address resource of their own.
3. **Nothing new for the operator to look after.** No resource outside the installation's state,
   and nothing that outlives `down`, which removes everything `up` made.
4. **A server made before moves without being made again.** The move changes the server in place.
5. **Free.** Oracle charges nothing for a reserved address. A tenancy may hold 50 in a region;
   the one `taxvision` runs in, on 19 October 2026, held none.

## Considered options

1. **A reserved address in the module**, attached to the server's primary private address. The
   instance takes no ephemeral one. Released with the rest by `down`.
2. **Keep the ephemeral address**, and say in the guide that a replacement changes it.
3. **A reserved address that outlives `down` too**, kept outside the module's state or protected
   from destruction, so that an installation made again from nothing keeps it.
4. **A NAT gateway with a reserved address** for what the server sends, with the ephemeral address
   left for what it receives.

## Decision outcome

Chosen option: **1, a reserved address in the module**. It is the only option that keeps
drivers 1 to 4 together. 2 keeps none of the outside parties working across a replacement. 3
leaves a resource no `down` removes, which the operator must find and release by hand. 4 fixes
what leaves the server but not the console's host or anyone's bookmark, and adds a gateway.

- `oci_core_instance.server` has `create_vnic_details.assign_public_ip = false`.
- `oci_core_public_ip.server`, with `lifetime = "RESERVED"`, is attached to the instance's VNIC's
  primary private address. That address is read through `oci_core_vnic_attachments` and
  `oci_core_private_ips` once the instance's change is applied.
- The module's `public_ip` output is that address. Every other layer reads the address from that
  output, and none of them changes.

### Consequences

- Good, because `up --replace` and a move to another availability domain keep the address. The
  reserved address is regional, and is moved to the new instance's private address in place.
- Good, because an installation's address is now the same kind of thing on all three providers.
- Bad, because **a server made before this record moves to a new address once**. Oracle cannot
  turn an ephemeral address into a reserved one: the next `up` with this module deletes the
  ephemeral address and attaches a new, reserved one. Whatever was told the old address must be
  told the new one, and the console's host, which names the old one, is given again
  (`ehosctl install --host`, which issues the installation's CA again for the new host with the
  same key). Every application's address changes with it.
  Mitigation: `up` changes the server in place, never replaces it. A plan of this module against
  `taxvision`'s state on 19 October 2026 showed 1 to add, 1 to change in place and 0 to destroy.
  The guide says what to tell whom.
- Bad, because **the old address is released at once**, and Oracle may give it to someone else's
  machine. That machine then answers at every old host name, and could get a publicly trusted
  certificate for them. It could also send mail as the installation through a relay that still
  admits the old address. Mitigations:
  - the guide says to pause the pipelines that name the console before the move;
  - it says to take the old address out of the relay's rule, and out of any allow-list, at once
    after it;
  - `ehosctl server up` says the same when it sees the address change.

  The same holds today for every `down` and, on Oracle, every replacement; after the move it holds
  only for `down`.
- Bad, because between the first boot of a new server and its reserved address being attached, the
  server cannot reach the internet. That takes tens of seconds, since OpenTofu attaches it as soon
  as the instance runs, or longer when attaching it fails until `up` is run again. Mitigation: the
  first-boot document retries its first download for about fifteen minutes (#237), and the guide
  says that past them a new server is made again with `up --replace`.
- Neutral: the address is still released by `down`. An installation made again from nothing gets
  a new one, as on AWS and GCP.

### Confirmation

- `test/ehos/dev/tofu_test.exs`, "every module's address is a resource of its own that outlives
  the server", fails when a module's `public_ip` is the instance's own address, or when the Oracle
  module takes an ephemeral one.
- `mix ehos.tofu.check` validates the module against the pinned provider.
- The server check in CI ([INSTALLING.md](../INSTALLING.md#the-server-check-in-ci)) makes a server
  on Oracle with a release's module, reaches it at `public_ip` and removes it. Once a release
  carries this module, a failure to attach the address, or a server unreachable at it, fails the
  check.

## Pros and cons of the options

### A reserved address in the module

- Good, because it keeps the address across every replacement, and `down` still leaves nothing.
- Bad, because servers made before move to a new address once.

### Keep the ephemeral address

- Good, because nothing changes.
- Bad, because every replacement breaks the relay, GUS's key and every host, without a word.

### A reserved address that outlives `down`

- Good, because even an installation made again from nothing keeps its address.
- Bad, because it is a resource outside what `up` and `down` look after, which the operator must
  find and release by hand. No other provider's module does it.

### A NAT gateway with a reserved address

- Good, because what leaves the server, which the relay and GUS see, keeps one address.
- Bad, because the console's and the applications' hosts still change with every replacement.
- Bad, because it adds a gateway and a route for what a reserved address on the server does alone.

## More information

Accepted by Emil on 19 October 2026. No issue: asked for by the user that day, before GUS issues TaxVision's key against the
server's address. The relay's rule and GUS's request are the installations' own
([ehos_taxvision#3](https://github.com/EmpoweredHouse/ehos_taxvision/issues/3)).

A DNS name of the installation's own (`--host`) is a separate step, which this record does not
take. It would keep the hosts when the address changes, but not the address that outside parties
admit.

Revisit this if Oracle starts charging for a reserved address, or if an installation needs to keep
its address across `down`.
