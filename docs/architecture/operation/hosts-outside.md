# Reaching a host outside the installation

<!-- generated: concept hosts-outside -->

**Maturity:** [Decided](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-23](../../ADR.md#g-23)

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
- **From the server's address.** On a server of one node, what leaves through the proxy leaves
  from the server's public address, so the host outside can admit that address; an installation of
  several nodes gives no single address.

The governance plane reaches the internet through a proxy of its own too, which admits the hosts it
is given by the name in the request; its own network rule leaves the mail relay's port, DNS and
what the installation adds open beside it
([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md);
[the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)). That proxy
is to check the name in the TLS handshake as well, which an application's will from the start
([#692](https://github.com/EmpoweredHouse/eh-os/issues/692)).

What runs today: `ehos.yaml/v5` names the hosts, and EHOS reads them, refuses an address, a
pattern and a name only a network inside answers, and counts them in the application's authority
([#896](https://github.com/EmpoweredHouse/eh-os/pull/896)). No proxy is made for an application yet,
so a workload reaches no host outside, named or not, but through the cluster's DNS, which
answers by asking outside, and for a moment after a pod starts, before its network rules hold
([G-1](../../ADR.md#g-1), [G-23](../../ADR.md#g-23)); the rest is the plan's
([reaching hosts outside the installation](../../plans/reaching-hosts-outside-the-installation.md)).

## Where the detail is

What else crosses the cluster's network, and what has no rule:
[the operator and EHOS's cluster objects](operator-and-cluster-objects.md#the-network). Who
reaches a workload from outside: [reachability and exposure](../application/reachability.md).

Part of [Operation](../operation.md).
