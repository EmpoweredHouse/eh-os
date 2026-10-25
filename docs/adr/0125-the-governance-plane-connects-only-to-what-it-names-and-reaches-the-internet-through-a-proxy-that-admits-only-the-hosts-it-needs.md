---
status: accepted
date: 2026-10-19
decision-makers: [Emil]
consulted: ["#582", D-36, D-55, D-90, D-110, D-115, "kube-router's netpol (k3s-io/kube-router v2.11.1-k3s1)", "ubuntu/squid 6.6-24.04 on Docker Hub", "stripe/smokescreen v0.1.0", "Envoy's dynamic forward proxy", "nais/fqdn-policy", "gen_smtp_client's options", "Mint 1.11's proxy option"]
---

# D-125 · The governance plane connects only to what it names, and reaches the internet through a proxy that admits only the hosts it needs

*Amended by [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md) (accepted, 22 October 2026, not built yet):* the proxy becomes Squid built with OpenSSL, in an image EHOS builds, which checks the TLS server name inside each tunnel as well as the `CONNECT` name, closing [#692](https://github.com/EmpoweredHouse/eh-os/issues/692); applications reach hosts outside the installation through proxies of the same image.

*Amended by [D-143](0143-the-governance-plane-reaches-the-data-instances-and-the-environments-workloads-for-a-session-s-tunnel-and-each-workload-admits-it-only-to-the-ports-it-serves.md) (accepted, 23 October 2026, not built yet):* for a person's data sessions ([D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)), the rule also admits the data instances on 5432 and the environments' workload pods on any port, each workload admitting it only to the ports it serves; so "not another namespace's pods" no longer holds for those, and a flaw that makes the governance plane connect where it should not reaches an application's served ports, public or not, and every data instance's 5432, where it can take connections without signing in until none is left for the applications.

Extends [D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md),
which bounds what the governance plane may do in the cluster, to where it may connect.

## Context and problem statement

The governance plane faces the internet and may connect anywhere: no NetworkPolicy selects its pods
([#582](https://github.com/EmpoweredHouse/eh-os/issues/582)). OpenBao, the log store and the
governance database admit it on their side, and every environment denies egress by default
([D-55](0055-operator-realises-environments-and-deployments.md)), but nothing limits its own. So
whoever runs code in it, through a flaw or a compromised image
([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)),
can send what it reads, every application's logs and the credentials it can sign, to a host of
their own, leaving no trace outside the installation. It can also reach what no part of EHOS should:
the cloud's metadata service at `169.254.169.254`, which on Oracle Cloud and AWS hands out the
instance's own credentials; the node's kubelet; and every other namespace's pods.

What it needs, read from the code on 19 October 2026:

| Where | Why |
| --- | --- |
| The cluster's DNS | Every name below |
| The Kubernetes API | Its own objects and the cluster's nodes (D-90) |
| The governance database, port 5432 | Its state |
| OpenBao, port 8200 | Secrets' values ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) |
| The log store, port 9428 | An application's logs, read for a person ([D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)) |
| `token.actions.githubusercontent.com:443` | The keys a pipeline's token is checked with (`Ehos.DeploymentIdentities.GitHubKeys`, [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)) |
| The SMTP relay, at the chart's `governance.mail.smtp.host` and `port` | Sign-in links and invitations ([D-36](0036-mail-over-verified-smtp.md)) |

What makes this a decision rather than a rule to add:

- **Kubernetes' NetworkPolicy admits by address, never by name**, and k3s enforces it with
  kube-router, which offers nothing more. The two hosts outside the cluster have no fixed address:
  GitHub says its published ranges are not exhaustive and change, and lists none for the token
  host; Google publishes no addresses for `smtp-relay.gmail.com`, which resolved inside
  `142.250.0.0/15` on 19 October 2026.
- **The mail client cannot use a proxy.** `gen_smtp`, under `Swoosh.Adapters.SMTP`, opens its own
  TCP connection and has no proxy option. Req's, through Mint, can tunnel through an HTTP proxy
  with CONNECT and still verify the far end's certificate.
- **Mail is a way out by its nature.** A relay sends to any address, so whoever runs code in the
  governance plane can mail what it reads; no rule on connections closes that. What a rule can
  decide is whether that is the only way out, and whether what leaves is seen by someone outside
  the installation: a relay keeps its own log of what it sent.

## Decision drivers

1. Nothing in the governance plane reaches a host it has no reason to: not the internet at large,
   not the metadata service, not the node, not another namespace's pods.
2. What leaves the installation leaves through a channel someone outside it can see.
3. Every outbound call the governance plane makes today keeps working, on a server and on the
   local cluster, with no setting an installation must find out about first.
4. A standard, community-proven component, configured by its own documented settings, rather than a
   controller EHOS writes or the cluster's network replaced.

## Considered options

1. **A NetworkPolicy alone**: the components it names inside the cluster, and port 443 and the SMTP
   port to any public address.
2. **The same NetworkPolicy, and HTTPS only through a proxy in `ehos-system` that admits named
   hosts**: Squid.
3. **Option 2 with another proxy**: Envoy as a forward proxy, or Stripe's Smokescreen.
4. **A controller that turns names into addresses**: nais/fqdn-policy, which resolves names and
   writes ordinary NetworkPolicies.
5. **A network that admits by name**: Cilium's `toFQDNs` in place of k3s's network.

## Decision outcome

Chosen option: **"The same NetworkPolicy, and HTTPS only through a proxy in `ehos-system` that admits
named hosts"**, because it is the only option that closes HTTPS to every host but the ones named,
without a component that reaches beyond its own pod or a change to the cluster's network. It does
not close every way out: the SMTP port, GitHub's front end and DNS stay (Consequences). Option 1
leaves HTTPS open to every public host, the easiest way out and one no one sees. Option 4
adds a controller that writes NetworkPolicies across the cluster, kept for a name's TTL and admitting
every host that shares an address with it. Option 5 replaces the network k3s brings.

- **The governance plane's rule.** One NetworkPolicy selects the governance plane's pods, for
  egress only, and admits: the cluster's DNS; the API server's own addresses
  (`ehos.apiServerEgress`); the governance database, OpenBao and the log store, each by its pods'
  labels and its port; the proxy, by its pods' labels, on 3128; and the SMTP relay's port, to the
  addresses in `governance.egress.smtp.cidrs`, or, when that is empty, to every public IPv4
  address: `0.0.0.0/0` except the private ranges (`10.0.0.0/8`, `172.16.0.0/12`,
  `192.168.0.0/16`), the shared range (`100.64.0.0/10`), loopback, link-local (`169.254.0.0/16`),
  the reserved and documentation ranges and multicast. A relay on a private address therefore needs
  its addresses given. With no relay set, no SMTP rule is made. Nothing else, and no IPv6 address;
  in particular no port 443 outside the cluster.
- **The proxy.** Squid, from Canonical's `ubuntu/squid` image on Ubuntu 24.04 LTS, pinned by
  digest, one replica in `ehos-system`. It admits `CONNECT` to port 443 of the hosts in
  `governance.egress.proxy.allowedHosts`, `token.actions.githubusercontent.com` by default, matched
  by name with no reverse lookup, so an address written as a number is refused; it refuses every
  other request, plain HTTP among them. It caches nothing, writes its log to standard output, caps
  its file descriptors at 4096 (Squid sizes its tables from the container's limit, a million on
  k3s), runs as an unprivileged user on a read-only root, and has no service account token. Its own
  NetworkPolicy admits only the governance plane's pods, on 3128, and lets it reach the cluster's
  DNS and port 443 of public addresses, the same ranges excepted.
- **The governance plane uses it.** The chart gives the governance plane `EHOS_EGRESS_PROXY`, the
  proxy's Service and port, and `Ehos.DeploymentIdentities.GitHubKeys` tunnels through it; TLS is
  still verified against GitHub's name, end to end. Without the variable, on a workstation or in
  tests, it connects directly, as before.
- **An installation can narrow the relay.** `governance.egress.smtp.cidrs` lists the relay's
  addresses where they are known; its default, empty, keeps every relay working.

### Consequences

- Good, because a flaw in the governance plane can no longer reach the cloud's metadata, the
  kubelet or another namespace's pods, nor any host over HTTPS but the ones named.
- Good, because the hosts the governance plane may reach on the internet are written in one value,
  and the proxy's log says every one it reached.
- Bad, because the SMTP port stays open to every public address unless an installation lists its
  relay's, so a flaw can still open a connection to a server of its own on that port, which no
  relay sees. Mitigated by naming the value in the chart's README and INSTALLING.md; a relay
  without fixed addresses, such as Google's, cannot be narrowed further.
- Bad, because GitHub's token host shares its front end with the rest of GitHub, and the proxy
  checks the name in `CONNECT`, not the name inside the tunnel's TLS: whoever runs code in the
  governance plane can reach GitHub's API through it, with a token of their own, and write what it
  reads to a repository they control. Closing it takes a proxy that checks the TLS server name,
  which Canonical's Squid, built with GnuTLS, cannot
  ([#692](https://github.com/EmpoweredHouse/eh-os/issues/692)).
- Bad, because the cluster's DNS forwards to the internet's, so a name under a domain of the
  attacker's carries a little data out with every lookup. It is slow, and closing it would take a
  resolver that answers only the cluster's names, which every pod needs to reach the API's.
- Bad, because a rendering of the chart without a cluster to read (`helm template`, a GitOps
  controller) cannot read the API server's addresses and falls back to `dataResources.apiServer`,
  whose default admits port 6443 of every address; an installation that renders so sets it.
- Bad, because, as for every NetworkPolicy, a new pod's first instant is not yet under the rule
  ([G-23](../ADR.md#g-23)).
- Bad, because a new outbound call the governance plane needs, a second identity provider or an
  HTTP mail API, is refused until its host is added to the value, and fails on a server while it
  works on a workstation.
- Bad, because the proxy is one more image to pin and follow; Canonical publishes Squid's LTS image
  on its `edge` risk, with no `stable` tag. Mitigated by the digest and Renovate's updates.
- Bad, because while the proxy is down, a pipeline's token cannot be checked once the governance
  plane's copy of GitHub's keys is six hours old, and the exchange refuses with
  `keys_unavailable` (D-110). One replica is enough for a set fetched once an hour.
- Neutral: the rule lives with EHOS's chart, so an installation that brings its own network policy
  engine applies it unchanged; one whose engine enforces nothing gets nothing from it, as with every
  other rule of the chart.

### Confirmation

- **`test/cluster/governance_egress_test.exs`**: from a governance pod, a connection to a public
  address on 443 and on another port, to `169.254.169.254:80`, to the node's kubelet and to a pod in
  another namespace (the ingress controller's) is refused; to the governance database, OpenBao, the
  log store and the API server it is made; through the proxy, `token.actions.githubusercontent.com`
  answers and `example.com` is refused with Squid's 403, as is a `CONNECT` to an address written as
  a number.
- **The chart's tests** (`deploy/charts/ehos/tests/egress_test.yaml`): the rule's peers and ports, the
  SMTP rule by `cidrs` or by public ranges, the proxy's configuration from `allowedHosts`, its cap
  on file descriptors, its image pinned by digest.
- **`Ehos.DeploymentIdentities.GitHubKeys`**'s tests: the proxy is used when configured and not
  otherwise.

## Pros and cons of the options

### A NetworkPolicy alone

- Good, because no component is added: it is one rule in the chart.
- Good, because it already closes the metadata service, the node and the other namespaces.
- Bad, because port 443 to any public address is the easiest way out there is, and nothing outside
  the installation sees it.

### The same NetworkPolicy, and HTTPS through Squid

- Good, because HTTPS leaves only for the hosts named.
- Good, because Squid's `dstdomain` and `CONNECT` rules are its own documented settings, in use for
  decades, and Canonical's image runs it unprivileged on a read-only root, tested on 19 October 2026.
- Bad, because it is one more image, published only on Canonical's `edge` risk.

### Option 2 with another proxy

- Good, because Envoy is a CNCF project with release images, and Smokescreen refuses private
  addresses by default and was built for exactly this.
- Bad, because Envoy needs a listener, a route per host, a dynamic forward proxy and an RBAC filter
  where Squid needs four lines; and Smokescreen's first tagged release is a month old, and it is
  built around naming its clients by their mTLS certificates.

### A controller that turns names into addresses

- Good, because the rule would name the relay and GitHub's host, and the mail client needs no proxy.
- Bad, because it adds a controller that writes NetworkPolicies across the cluster, to be counted
  with the platform; it admits every host that shares an address with a name, which for GitHub and
  Google is their whole front end; and its maintenance is unclear.

### A network that admits by name

- Good, because names are checked where packets are, for every pod.
- Bad, because it replaces k3s's network on every installation, the existing ones included, for one
  component's egress.

## More information

Decided under [#582](https://github.com/EmpoweredHouse/eh-os/issues/582), found by the review of the
architecture's cross-cutting pages (#581); the option was chosen by Emil on 19 October 2026, and the
record accepted by him the same day.

Revisit when k3s's network can admit by name, when the governance plane needs another host on the
internet, or when mail is sent through an HTTP API, which could then go through the proxy too.
