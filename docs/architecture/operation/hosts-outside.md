# Reaching a host outside the installation

<!-- generated: concept hosts-outside -->

**Maturity:** [Built](https://github.com/EmpoweredHouse/eh-os/pull/950) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-23](../../ADR.md#g-23)

<!-- /generated -->

The target is that a workload reaches a host outside the installation only by naming it, and only
through a proxy of its own that admits the names it named and no other
([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)):

- **Named, as authority.** `ehos.yaml` names each host and its port. The hosts are part of what the
  application may do, so a deployment or a promotion that adds, removes or changes one needs the
  right to change that, and its review names the hosts added and removed
  ([what a workload asks for](ehos-yaml.md)). Only a deployment changes the hosts in force: an
  activation of a version that names others is refused, and a secret's rotation keeps those of the
  deployment it replaces.
- **A proxy of its own.** Each application and environment that names a host gets a proxy in a
  namespace the chart makes for proxies alone. It admits only that application's pods, and only the
  names its deployment carries, checking each in the TLS handshake as well as in the request, so a
  name in the request cannot carry the connection to another host.
- **From the server's address.** On a server of one node, what leaves through the proxy leaves
  from the server's public address, so the host outside can admit that address; an installation of
  several nodes gives no single address.

The governance plane reaches the internet through a proxy of its own too, the same Squid, which
admits the hosts it is given by the name in the request and in the TLS handshake; its own network
rule leaves the mail relay's port, DNS and what the installation adds open beside it
([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md);
[the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).

What runs: `ehos.yaml/v5` names the hosts, EHOS counts them in the application's authority, and
the operator gives each application and environment that names one its proxy in `ehos-egress`, its
workload the proxy's address and a rule to it alone
([`EgressProxy`](../../../lib/ehos/operator/egress_proxy.ex),
`test/cluster/application_egress_test.exs`). While a stalled rollout's last spec is put back, the
proxy admits only the hosts both specs name, and an activation that would change the hosts is
refused ([#902](https://github.com/EmpoweredHouse/eh-os/issues/902)). An application made
from the template since `ehos_app` 0.20.0 has `EhOsContract.Auth.Egress`, which a Req client
attaches to use the proxy. On a server of one node, a production workload reached its host through
its proxy, which refused two others, and the proxy's connections left from the server's reserved
address ([#883](https://github.com/EmpoweredHouse/eh-os/issues/883)), the address
`docs/INSTALLING.md` says a service outside can admit. Where it falls short: a proxy's rule admits
the nodes' own public addresses ([#920](https://github.com/EmpoweredHouse/eh-os/issues/920)).

## Where the detail is

What else crosses the cluster's network, and what has no rule:
[the operator and EHOS's cluster objects](operator-and-cluster-objects.md#the-network). Who
reaches a workload from outside: [reachability and exposure](../application/reachability.md).

Part of [Operation](../operation.md).
