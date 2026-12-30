# The network and its boundaries

<!-- generated: concept network -->

**Maturity:** [Built](../../evidence/stage-10.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md), [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-127](../../adr/0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md), [D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md), [D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md), [D-229](../../adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md), [D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-2](../../ADR.md#g-2), [G-23](../../ADR.md#g-23)

<!-- /generated -->

This page is the map of the network of an installation. It shows what reaches the server, what
reaches what inside the cluster, and what leaves the server. For each path, it names what holds it
and what it leaves open. The other pages give each part in detail, and this page links them. The
[glossary](../glossary.md) defines the words of this page.

The target is that EHOS names every path into, inside and out of an installation. Something other
than the code of the part that uses a path holds it: the provider's firewall, a network rule, an
admission policy or a proxy. What runs holds most paths so. Where it does not, the sections below
say so.

## From the internet to the server

![What reaches the server from the internet: the installation administrator's workstation connects over SSH and tunnels to the Kubernetes API; anyone reaches the ingress controller and, with public certificates, acme-dns](../img/server-ingress.svg)

The provider's firewall is the first boundary. Each OpenTofu module that makes a server writes the
same rules, on Oracle Cloud, AWS, Google Cloud and OVHcloud
([D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
[`deploy/tofu/oci/main.tf`](../../../deploy/tofu/oci/main.tf)). It admits SSH from the installation
administrator, HTTP and HTTPS from anyone, and, with public certificates, DNS from anyone. It also
admits ICMP for the path's packet size. It admits no other connection in:

1. **SSH, from the installation's SSH entries alone.** Port 22 is open only to the addresses of
   the installation's SSH entries. The first `ehosctl server up` writes the entry of the first
   installation administrator, and `ehosctl server allow` adds, changes or removes one. A later
   `up` keeps every entry, except that its deprecated `--ssh-from` replaces the entries without a
   name. SSH is the only way to administer the server
   ([installation and upgrade](../platform/installation-and-upgrade.md)). The modules and
   `ehosctl` refuse a block wider than `/16`, 65,536 addresses.
2. **The Kubernetes API, through SSH alone.** No firewall rule admits the API server's port. The
   workstation reaches it through a tunnel over SSH, on its own loopback address.
3. **Ports 80 and 443, from anyone.** They reach the ingress controller, which serves the console,
   EHOS's API, the data gateway and each public entry of an application
   ([reachability](../application/reachability.md),
   [data sessions](../operation/data-sessions.md)). As the installer sets it, port 80 only
   redirects to HTTPS, except for the challenges below.
4. **Port 53, from anyone, to acme-dns**, on an installation with public certificates only. There
   Let's Encrypt checks the console's address over DNS, at acme-dns, and an application's address
   over HTTP, through the ingress controller
   ([certificates](../operation/certificates.md),
   [D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)).

The ICMP rule admits the message that a path with a smaller packet size sends, so that TLS
connections do not stall. On Google Cloud, it admits every ICMP type, as that firewall cannot admit
one type alone.

acme-dns answers anyone who asks on port 53, over UDP and TCP. It takes port 53 of the node's own
addresses only, not of its loopback, where the node's own resolver listens. Its network rule admits
DNS from anywhere. It admits the API from a pod with the labels of cert-manager's controller in
cert-manager's namespace. The node, and a pod on its network, still reach the API, as they reach
every pod
([`acme-dns.yaml`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_platform/priv/manifests/acme-dns.yaml),
[ehos-tools T-25](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0025-acme-dns-takes-port-53-of-the-node-s-own-addresses-through-a-service-s-external-ips-not-servicelb-s-host-port.md)).

Behind the firewall, more listens on the node's own addresses. Among it are the API server's port,
the kubelet's, and the ports that k3s gives the ingress controller's service. Only the provider's
firewall keeps them from the internet.

## Inside the cluster

[What reaches into the cluster, and what reaches out of it](../operation/operator-and-cluster-objects.md#the-network)
draws the paths between the parts in the cluster. The picture leaves out the data gateway's own
paths, the data relay, the keeper, the MCP server's own paths, the bus proxies and the NATS server.
That page gives the detail of each rule. In short:

- **An environment denies by default.** A workload reaches its own namespace, DNS, the ingress
  controller, the log collector and the resource it is bound to. It also reaches its own egress
  proxy if it names hosts outside, and its own bus proxy if it publishes or subscribes. Inside one
  environment, every application's workload reaches every other. A utility service's pods open no
  connection to the other pods of their environment; one that names hosts outside reaches its own
  proxy, as an application does. Of those pods, only the workload pods of the applications whose
  service agreement holds reach a utility service, on the ports it serves
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).
  Whether a workload reaches the node, and the cloud's metadata service, no test has tried
  ([#1391](https://github.com/EmpoweredHouse/eh-os/issues/1391)).
- **The database.** The resources EHOS runs are PostgreSQL instances, made by CloudNativePG in the data's
  namespace: by default one for production environments, one for the others. A workload reaches
  only the instance its application is bound to, on the database's port, over TLS. Each application
  has its own schema and roles there, and EHOS's own database is apart from both
  ([resources and schemas](../operation/resources-and-schemas.md)).
- **A database outside the installation.** A workload
  bound to one reaches
  the address ranges the chart lists for it, on its port, directly and over TLS. It is the one
  rule in an environment that names addresses and not pods, and admission holds it to the chart's
  list ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)). PostgreSQL starts TLS after a request in plain text, so a workload's proxy for
  hosts outside cannot check the name and does not carry this connection.
- **One application to another.** In its own environment, an application reaches the pods of every
  other business application directly. A utility service admits only its agreed callers, as above.
  From another environment, it reaches another only at its public address, through the ingress
  controller. Either way, the network does not keep business applications apart: only the receiving
  application's check of the credential does. The pages of an application call another with the
  credential of the person signed in. EHOS issues it only once the other application has agreed
  ([how one application calls
  another](../application/reachability.md#how-one-application-calls-another), [the threat
  model](threat-model.md)).
- **The operator opens no port.** It connects directly only to DNS, the Kubernetes API, OpenBao
  and, where the installation runs events, the NATS server.
  Where logs are collected, it also reads each log collector's metrics. Of the cluster's pods, only
  the operator reaches them; the node, and a pod on its network, reach them too ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)).
  Where the chart was rendered without the cluster, its rule also admits the API server's port on
  any address, and so do the governance plane's and the log collector's. Admission holds every network rule that it
  writes in an environment to the peers that EHOS names
  ([D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)).
- **The governance plane** admits, of the cluster's pods, only those with the ingress controller's
  labels in its namespace, on the console's two listeners. Its internal listener admits only the
  data gateway's pods and the MCP server's, and the role `ei`'s where the chart runs it
  ([`gateway.yaml`](../../../deploy/charts/ehos/templates/gateway.yaml)). The rule names pods by
  their labels, so another pod there with the same labels reaches them too. The node, and a pod on
  its network, also reach them. None of EHOS's own components makes a pod on the node's network.
  Whoever may create a pod in a namespace that Pod Security does not restrict can make one. So can
  whoever may create an object that a controller makes into a pod: a Deployment, a CloudNativePG
  cluster or pooler, or a k3s Helm chart, among others. These include the installation administrator
  and any account that it gives that right. Some controllers that k3s and the installation bring can
  too, such as CloudNativePG's operator. EHOS's namespace and the ingress controller's are such
  namespaces. There, no service account, user or group of an installation as EHOS makes it may
  create a pod or a workload, other than those controllers', the node's and the administrator's
  (`test/cluster/controller_access_test.exs`). Whoever may write a k3s Helm chart in any namespace
  may make a pod in either, and the same test asks it of every namespace. The namespaces of the
  environments, the data, the addresses and the proxies are restricted, and refuse a pod on the
  node's network.
- **The data gateway** admits, of the cluster's pods, only those with the ingress controller's
  labels, on its tunnels' port. It reaches DNS, the governance plane's internal listener and the
  data relay, and nothing else. Of the cluster's pods, only the gateway's and the MCP server's reach
  that listener (`test/cluster/data_gateway_network_test.exs`). Where the chart runs the role `ei`,
  its pods reach it too. The node, and a pod on its network,
  reach the gateway and the listener too, as they reach the console's listeners.
- **The data relay** admits, of the cluster's pods, only the gateway's, and reaches DNS and the
  instances' PostgreSQL port, and nothing else; no other pod of the data's namespace reaches it
  (`deploy/charts/ehos/tests/relay_test.yaml`, `test/cluster/data_gateway_network_test.exs`). An
  instance admits a data session's role from the relay's pods alone, so a pod that reaches an
  instance for its application's roles cannot sign in as a session's
  ([D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md)).
- **The keeper** reaches the instances' PostgreSQL port, to end the connections of a data session
  ([data sessions](../operation/data-sessions.md)).
- **The MCP server** admits, of the cluster's pods, only those with the ingress controller's labels.
  It reaches DNS, the governance plane's internal listener and the ingress controller. Through the
  ingress controller it reaches every address that one serves, the console's among them
  ([`mcp.yaml`](../../../deploy/charts/ehos/templates/mcp.yaml), [AI
  assistants](../authority/assistants.md)).
- **The role `ei`**, planned in [D-260](../../adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md), which is proposed, runs only where the
  chart turns it on. It admits, of the cluster's pods, only those with the ingress controller's
  labels. It reaches DNS, the governance plane's internal listener and the ingress controller, as
  the MCP server does. Through the ingress controller it reaches each address that the controller
  serves: the applications it reads, the console, EHOS's API and the data gateway
  ([`ei.yaml`](../../../deploy/charts/ehos/templates/ei.yaml), [what leaves to a
  recipient](../authority/recipients.md)).
- **Events between applications.** An application's bus proxy admits only the workload pods of that
  application, and reaches DNS and the NATS server. The NATS server admits only the operator and the
  bus proxies. It opens no connection, except between its own pods where the installation runs three
  ([`events-nats.yaml`](../../../deploy/charts/ehos/templates/events-nats.yaml),
  [what carries the events](../system/event-bus.md)).
- **The controllers that k3s and the installation bring** have no network rule from EHOS. Among them
  are cert-manager, trust-manager, CloudNativePG's operator and the cluster's DNS. k3s's metrics
  server, volume provisioner and service load balancer are among them too. Nothing limits where they
  connect, so they reach any host outside. cert-manager, its cainjector and CloudNativePG's operator
  also read every secret in the cluster ([others who reach as
  far](governance-plane-trust.md#others-who-reach-as-far)).

## Out of the server

![What leaves the server, and what holds it: the node pulls images, the cluster's DNS asks name servers and cert-manager orders certificates with no network rule; the governance plane sends mail directly and reaches other hosts through its proxy](../img/server-egress.svg)

The provider's firewall admits every connection that leaves the server. What holds a path out is
therefore in the cluster, or nothing:

1. **Images.** The node pulls each image from its registry, `ghcr.io` for EHOS's own. A network
   rule does not apply to the node. An admission policy holds which image may run in an
   environment: pinned by digest, from a registry that the installation allows
   ([what holds everywhere](properties.md)).
2. **Names.** The cluster's DNS asks the name servers outside for every pod that asks it. So a pod
   that may reach DNS can send data out in the names it asks for
   ([G-1](../../ADR.md#g-1)).
3. **The governance plane, through its proxy.** It reaches hosts outside over HTTPS only through a
   proxy of its own, which admits only the hosts it is given
   ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)).
   A workload has a proxy of its own too, which admits only the hosts that its `ehos.yaml` names
   ([reaching a host outside the installation](../operation/hosts-outside.md)).
4. **A proxy checks the name.** It connects to a host only when the name in the request and the
   name in the TLS handshake are a name it admits
   ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
   The check has limits, which the next section names.
5. **Mail, and the rest of the governance plane's way out.** The governance plane sends mail
   directly, as its mail client has no proxy option. Its rule admits the relay's port on every
   public address, unless the installation gives the relay's addresses. On an installation with
   public certificates, it also reaches port 53 of every public address, to check the company's DNS
   records
   ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)).
   The installation can add rules of its own beside these
   ([its trust boundary](governance-plane-trust.md)).
6. **Certificates.** cert-manager orders certificates from Let's Encrypt, on an installation with
   public certificates. It has no network rule, so it can reach any host.

The log collector also sends logs out, to the destination that the installation names. For a
destination outside, its rule admits that port on any address. For one in the cluster, it admits
every pod of that namespace
([logs and telemetry](../operation/logs-and-telemetry.md)).

The instances of EHOS's own database, and the data's instances, have rules that admit DNS, the
API server and their own instances only
([`governance-db.yaml`](../../../deploy/charts/ehos/templates/governance-db.yaml),
[`data.yaml`](../../../deploy/charts/ehos/templates/data.yaml)). Where the chart was rendered
without the cluster, the rules admit the API server's port on any address. A pod that reaches DNS
can also send data out through it ([G-1](../../ADR.md#g-1)).

## What holds each path

| Path | What holds it | What shows it holds |
| --- | --- | --- |
| SSH and the Kubernetes API, from outside | The provider's firewall | `mix ehos.server.check`, on a server that it makes: the API server's port, the kubelet's and the node ports do not answer from outside. It shows SSH open to its own machine, not closed to others |
| Ports 80 and 443 | The provider's firewall, then the ingress controller's routes. The ingress controller also bounds the connections of each client address and of all together ([D-229](../../adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)). `ehosctl` 0.72.0 and later set the bounds at each install and upgrade ([#2470](https://github.com/EmpoweredHouse/eh-os/issues/2470)). They hold only between reloads of the ingress controller's configuration ([#2533](https://github.com/EmpoweredHouse/eh-os/issues/2533)) | `mix ehos.server.check` from outside; `test/cluster/ingress_test.exs` tests the routes, and `test/cluster/ingress_bounds_test.exs` the bounds |
| Port 53, to acme-dns | The provider's firewall | [`acme_dns_on_a_node_test.exs`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_platform/test/node/acme_dns_on_a_node_test.exs) in ehos-tools, for the address it answers on |
| The API of acme-dns | The rule of acme-dns admits a pod with the controller's labels in cert-manager's namespace. The node, and a pod on its network, still reach it | The same test in ehos-tools. Of the pods that the test tries, only the one with those labels in cert-manager's namespace reaches the API. The API does not answer on the node's address |
| A workload to its environment and its resource | The deny by default of the environment | `test/cluster/environment_test.exs`, `binding_test.exs`, `data_test.exs` |
| A utility service to the other pods of its environment | The environment's rules, by a label admission holds | `test/cluster/utility_service_test.exs` |
| A pod of an environment to a utility service there | A rule per utility service that admits only the workload pods of the applications whose service agreement holds, both sides agreed where the service names a host outside, by labels that admission holds. Admission does not hold the rule itself, and the node and a pod on its network are not held by it | `test/cluster/utility_service_test.exs`: an application reaches the service only while its service agreement holds, not while only the service's side has agreed to a service that names a host, and a pod of no application never does; `test/ehos/operator/workload_test.exs` for the rule's shape |
| One business application to another | The credential, not the network | `test/cluster/first_deployment_test.exs`, for a credential of another audience |
| A workload to a host outside | Its own proxy; a utility service's too | `test/cluster/application_egress_test.exs`, `test/cluster/utility_service_test.exs` |
| The governance plane, out | Its network rule and its proxy | `test/cluster/governance_egress_test.exs` |
| The operator | Its network rule, and admission for the rules it writes | `test/cluster/operator_network_test.exs`, `environment_network_test.exs` |
| An application to its bus proxy, and a bus proxy to the NATS server | The rules of the bus proxy and of the NATS server, by the labels of their callers | `test/cluster/bus_proxies_test.exs`, `test/cluster/nats_test.exs` |
| The MCP server, in and out | Its network rule | `deploy/charts/ehos/tests/mcp_test.yaml`, for the rule's shape |
| The role `ei`, in and out | Its network rule | `deploy/charts/ehos/tests/ei_test.yaml`, for the rule's shape |
| The log collector, out | Its network rule, by port or by namespace | — |
| EHOS's own database, out | Its network rule admits DNS, the API server and its own instances | `test/cluster/governance_database_egress_test.exs` |
| The node and the controllers without a rule, out | Nothing | — |

## What it does not protect against

- **Paths out that nothing holds.** The node and the controllers without a rule reach any host. If
  one of them is compromised, the network does not stop it. A pod that reaches DNS can also send
  data out through it ([G-1](../../ADR.md#g-1)).
- **What a proxy's check leaves open.** A proxy's rule admits the nodes' own public addresses too.
  A name it admits can lead to other sites on the same front end. These limits, and the others, are
  on [reaching a host outside the installation](../operation/hosts-outside.md#where-what-runs-falls-short).
- **A new pod's first moment.** A new pod reaches out, and is reachable, for a moment before its
  network rules are in place. Under load, that moment can last some seconds
  ([G-23](../../ADR.md#g-23)).
- **The rule that admits a utility service's callers.** Admission holds the peers a rule admits
  out, not the pods a rule admits in
  ([D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)),
  so only the operator's own code keeps this rule as narrow as the service agreements. The node,
  and a pod on its network, reach a utility service whatever the rule says. A network plugin that
  enforces no rule leaves a utility service open to every pod of the cluster. A connection open
  when a service agreement is withdrawn can stay open: the rule refuses new ones
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).
- **Which environment reaches a database outside the installation.** Admission cannot read a resource binding, so it holds the rule to the ranges the chart lists and
  not to the environments bound to them: the operator can open a listed range in any environment,
  as it can open any environment to any instance today ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).
- **One application to another, in the network.** Only the credential keeps one business application
  from another, and in one environment nothing in the network does. No application calls another as
  itself ([G-2](../../ADR.md#g-2)).
- **The installation administrator**, who reaches everything through SSH and the Kubernetes API.

## Where what runs falls short

- **The firewall is tried from outside only when a person runs the server check.** The check
  makes a server and tries its ports from the machine that runs it, over TCP. It does not run on
  each change, and its workflow runs it on Oracle Cloud only. It does not try UDP, nor a port that
  a Service opens after the install. SSH admits the machine that runs it, so the check cannot show
  that SSH refuses other addresses
  ([`server_check.ex`](../../../tools/ehos_dev/lib/ehos/dev/server_check.ex)).
- **Not every module has made a server.** The modules for AWS and OVHcloud have not made a real
  server yet. The one for Google Cloud has made a server and removed it
  ([INSTALLING.md](../../INSTALLING.md)).
- **The rule of the firewall for SSH follows the administrator's address.** When that address
  changes, SSH stops until the administrator runs `ehosctl server allow` from the new one.
- **A server of several nodes** gives no single address that a host outside can admit
  ([reaching a host outside the installation](../operation/hosts-outside.md)).

Part of [Across the areas](../cross-cutting.md).
