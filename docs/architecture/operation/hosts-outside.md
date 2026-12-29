# Reaching a host outside the installation

<!-- generated: concept hosts-outside -->

**Maturity:** [Built](https://github.com/EmpoweredHouse/eh-os/pull/950) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-23](../../ADR.md#g-23)

<!-- /generated -->

The target is that a workload reaches a host outside the installation only by naming it, and only
through a proxy of its own that admits the names it named and no other
([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
One path is apart: a workload bound to a database outside the installation connects to it directly,
at the address ranges the chart lists ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md),
[the network](../cross-cutting/network.md#inside-the-cluster)). For every other host:

- **Named, as authority.** `ehos.yaml` names each host and its port. The hosts are part of what the
  application may do, so a deployment or a promotion that adds, removes or changes one needs the
  right to change that, and its review names the hosts added and removed
  ([what a workload asks for](ehos-yaml.md)). Only a deployment changes the hosts in force, as it
  alone puts a version in force, and a secret's rotation keeps those of the deployment it replaces.
- **A proxy of its own.** Each application and environment that names a host gets a proxy in a
  namespace the chart makes for proxies alone. It admits only that application's pods, and only the
  names its deployment carries, checking each in the TLS handshake as well as in the `CONNECT`
  line, so the name in that line cannot carry the connection to another host.
- **Lines for each request.** The proxy writes a line when the workload asks for a host, and another
  when a connection it let through ends. A line has the host and port, the name in the TLS
  handshake, the address reached, the bytes sent and received, and what the proxy decided. A
  refused host has `TCP_DENIED`, and a connection ended for the name in its handshake has
  `tls=terminate`. A line has no path and no content. EHOS keeps these lines
  in the logs of the application in that environment, and attributes them from the proxy's pod
  ([logs and telemetry](logs-and-telemetry.md), `test/cluster/application_egress_test.exs`).
  Whoever may read those logs sees them. The name of the pod tells such a line from a line that the
  workload wrote itself, which can copy its text. The logs of one deployment do not have them: a
  proxy serves the application, not one deployment.
- **For a utility service, its callers agree too.** A utility service names hosts as an application
  does, and gets a proxy of its own. What an application sends the service can reach those hosts,
  though the application's own authority does not name them. So a service agreement for a service
  that names a host holds only once the application's side agrees, with the hosts shown, and a
  promotion of the service that adds a host is approved only by someone who may approve for each
  application that calls it there; that approval is each caller's agreement
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
  [kinds of workload](../application/workload-kinds.md)).
- **From the server's address.** On a server of one node, what leaves through the proxy leaves
  from the server's public address, so the host outside can admit that address; an installation of
  several nodes gives no single address. Whatever else leaves the server leaves from that address
  too, so the address does not say which application called.

The governance plane reaches the internet through a proxy of its own too, the same Squid, which
admits the hosts it is given by the name in the request and in the TLS handshake; its own network
rule leaves the mail relay's port, DNS, port 53 of every public address where public
certificates are on ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)), and what the installation adds open beside it
([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md);
[the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).

What runs: `ehos.yaml/v5` names the hosts, EHOS counts them in the application's authority, and
the operator gives each application and environment that names one its proxy in `ehos-egress`, its
workload the proxy's address and a rule to it alone
([`EgressProxy`](../../../lib/ehos/operator/egress_proxy.ex),
`test/cluster/application_egress_test.exs`). A utility service gets its proxy the same way, and
the operator admits a caller to the service only while both sides of the service agreement agree
(`test/cluster/utility_service_test.exs`). While a stalled rollout's last spec is put back, the
proxy admits only the hosts both specs name. An application made
from the template since `ehos_app` 0.20.0 has `EhosContract.Auth.Egress` (`EhOsContract.Auth.Egress`
before `ehos_contract_auth` 0.17.0), which a Req client
attaches to use the proxy. On a server of one node on Oracle Cloud, a production workload reached
its host through its proxy, and the proxy refused two other hosts. A request from the proxy's pod
left from the server's reserved address
([#883](https://github.com/EmpoweredHouse/eh-os/issues/883)). Nobody has checked the address on the
other providers yet.

## Where what runs falls short

- **A name is not the only way out.** The cluster's DNS answers every pod by asking outside
  ([G-1](../../ADR.md#g-1)), and a new pod is unconfined for a moment
  ([G-23](../../ADR.md#g-23)). The log collector takes what a workload sends it, and exports it to
  the destination the installation names ([logs and telemetry](logs-and-telemetry.md)).
- **A proxy's rule admits the nodes' own public addresses**
  ([#920](https://github.com/EmpoweredHouse/eh-os/issues/920)).
- **The proxy's lines are in the logs of the application they are about.** A compromised workload
  that logs a lot can push them out of the store before anyone reads them, as it can its own lines.
  The line that says how much a connection carried is written when the connection ends.
- **A check of the name does not separate the sites of one front end.** Inside a tunnel to an
  admitted host, an HTTP request can name another site on the same front end in its `Host`. With
  ECH, the proxy checks only the name in the outer hello, not the one encrypted inside it
  ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
  A malformed client hello can name one host to the proxy and another to a server that accepts such
  a hello ([#897](https://github.com/EmpoweredHouse/eh-os/issues/897)).
- **More than the operator may write in `ehos-egress`.** Every service account in `kube-system`
  may, so a pod one of them makes can fall under a proxy's rule; pod security and the image policy
  still hold that pod ([#921](https://github.com/EmpoweredHouse/eh-os/issues/921)).
- **After a failed deployment, EHOS measures the hosts a deployment adds and removes against the
  version in force, not against what runs.** So a deployment can put back hosts that a holder of the
  right approved for the failed one, without that right. A deployment that restores the hosts that
  run asks for the right, which it does not need ([#931](https://github.com/EmpoweredHouse/eh-os/issues/931)).

- **A utility service's proxy bounds where, not what.** It holds the service to the hosts and ports
  it names; what the service sends there of what a caller gave it is bounded by the service's code
  alone, and the host sees the service's credentials and address, not the caller's
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).

## Where the detail is

What else crosses the cluster's network, and what has no rule:
[the operator and EHOS's cluster objects](operator-and-cluster-objects.md#the-network). Who
reaches a workload from outside: [reachability and exposure](../application/reachability.md).

Part of [Operation](../operation.md).
