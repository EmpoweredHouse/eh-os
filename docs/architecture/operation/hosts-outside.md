# Reaching a host outside the installation

<!-- generated: concept hosts-outside -->

**Maturity:** [Building](../../plans/reaching-hosts-outside-the-installation.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)

**Known gaps:** [G-1](../../ADR.md#g-1)

<!-- /generated -->

The target is that a workload reaches a host outside the installation only by naming it, and only
through a proxy of its own that admits the names it named and no other
([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)):

- **Named, as authority.** `ehos.yaml` names each host and its port. The hosts are part of what the
  application may do, so a deployment or a promotion that adds, removes or changes one needs the
  right to change that, and its review names the hosts added and removed
  ([what a workload asks for](ehos-yaml.md)).
- **A proxy of its own.** Each application and environment that names a host gets a proxy in a
  namespace the chart makes for proxies alone. It admits only that application's pods, and only the
  names its deployment carries, checking each in the TLS handshake as well as in the request, so a
  name in the request cannot carry the connection to another host.
- **From the server's address.** What leaves through the proxy leaves from the installation's
  public address, so the host outside can admit that address.

The governance plane already reaches outside this way, through a proxy of its own that admits the
hosts it needs and no other
([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md);
[the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).

What runs today: `ehos.yaml/v5` names the hosts, and EHOS reads them, refuses an address, a
pattern and a name only a network inside answers, and counts them in the application's authority
([#896](https://github.com/EmpoweredHouse/eh-os/pull/896)). No proxy is made for an application yet,
so a workload reaches no host outside, named or not ([G-1](../../ADR.md#g-1)); the rest is the
plan's ([reaching hosts outside the installation](../../plans/reaching-hosts-outside-the-installation.md)).

## Where what runs falls short

- **No workload reaches outside.** A system an application needs outside the installation cannot
  be reached at all until its proxy is made ([G-1](../../ADR.md#g-1)).
- **The governance plane's proxy checks the name in the request only.** A tunnel to the host it
  admits can carry a TLS session to another name behind the same address, GitHub's API behind its
  token host among them ([#692](https://github.com/EmpoweredHouse/eh-os/issues/692)).
- **The operator has no network rule of its own**, so nothing limits what it reaches outside
  ([#128](https://github.com/EmpoweredHouse/eh-os/issues/128)).

## Where the detail is

What else crosses the cluster's network, and what has no rule:
[the operator and EHOS's cluster objects](operator-and-cluster-objects.md#the-network). Who
reaches a workload from outside: [reachability and exposure](../application/reachability.md).

Part of [Operation](../operation.md).
