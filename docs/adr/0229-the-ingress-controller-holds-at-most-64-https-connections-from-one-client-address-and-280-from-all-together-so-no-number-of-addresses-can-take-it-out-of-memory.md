---
status: accepted
date: 2026-12-14
decision-makers: [Emil]
consulted: []
---

# D-229 · The ingress controller holds at most 64 HTTPS connections from one client address and 280 from all together, so no number of addresses can take it out of memory

## In short

Each request to an EHOS server goes through one ingress controller. A person on the internet can open thousands of connections to it. The controller then uses all its memory, Kubernetes restarts it, and the console and every application stop until it is up again. With this decision, the controller keeps at most 64 HTTPS connections open from one address, and at most 280 from all addresses together. Plain HTTP has smaller bounds. It refuses the next connection and writes a line in its log. Its memory stays below its limit, so it does not stop. People who are connected keep their connections. During a large attack, new people are refused until the attack stops.

## Context and problem statement

EHOS's Traefik is one replica with a memory limit of 512Mi, which its chart turns into a Go memory limit of 460 MiB ([ehos-tools#1603](https://github.com/EmpoweredHouse/ehos-tools/pull/1603), under #2438). Nothing bounded how many connections clients hold open to it: past the limit, Kubernetes restarts Traefik, and every address of the installation stops answering for that time (#2470). [D-227](0227-the-ingress-controller-holds-at-most-64-requests-to-the-mcp-server-open-from-all-clients-together-so-many-addresses-can-refuse-the-mcp-server-but-not-take-the-ingress-out-of-memory.md) bounds only the requests to the MCP server.

What a connection costs was measured on Traefik 3.7.15 (the comments on #2470). An HTTP/1.1 connection with an unfinished request costs about 0.07 MiB. An HTTP/2 connection whose streams each download an answer the client does not read costs about 1 MiB with 8 streams, and 2 to 3.5 MiB with 32. Traefik allows 250 streams by default. Traefik's HTTP middlewares count requests, not connections, and act only once a request is read; its TCP `inFlightConn` counts the connections of each client address, and has no setting for all clients together.

A bound for each address alone is not enough: at 64 connections of about 1 MiB each, six addresses fill Traefik's room and seven take it past the 512Mi at which Kubernetes stops it. An installation answers on IPv4 only ([INSTALLING.md](../INSTALLING.md)), so an address is one IPv4 address.

[D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md) installs EHOS into any cluster from a workstation, so a bound that needs the server's own kernel does not reach k3d or a managed cluster. [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) passes the console's TLS through Traefik and tells the governance plane the client's address in a PROXY header, which the bound must not lose.

## Decision drivers

- No number of client addresses can take Traefik past its memory limit, whatever they send.
- One address cannot take most of the room, so others are still served while it is at its bound.
- The bound works wherever EHOS is installed, k3d included, so the Cluster job can show it.
- The client's real address still reaches the routes and the governance plane.
- A refusal leaves a trace.
- An installation where many people share one address stays usable.

## Considered options

1. Traefik bounds the connections in two hops: a catch-all TCP router on the public entrypoint caps each address with `inFlightConn` and passes the connection, with a PROXY header, to a middle entrypoint; there every connection comes from Traefik itself, so a second `inFlightConn` caps all of them together, and passes the bytes on to the inner entrypoint that holds today's routes.
2. A bound for each address alone (option 1 without the middle hop).
3. A kernel rule on the server (nftables `ct count`), set by the installer over SSH and loaded at boot by a systemd unit.
4. The same kernel rule set only by cloud-init when the server is made.
5. A privileged DaemonSet on the node's network that keeps the kernel rule.

And for the streams per connection: 8 or 32; for the number per address: one computed from the measured cost, or 256 with the memory limit raised to about 1Gi.

## Decision outcome

Chosen option: **1, Traefik bounds the connections in two hops**, because it is the one option that bounds Traefik's memory against any number of addresses, holds on every cluster EHOS installs into, and covers pods that reach Traefik inside the cluster, with no new component on the server.

- **Entrypoints.** The installer makes `edge` (443) and `edge-web` (80) the public entrypoints. Each has one TCP router, `HostSNI(*)` with `inFlightConn` for each address, which passes the connection with a PROXY v2 header to a middle entrypoint on the pod's loopback. There a TCP router with a second `inFlightConn` counts every connection together, since each comes from 127.0.0.1, and passes the bytes unchanged to `websecure` or `web`. These keep their names and every route: the Ingresses of EHOS and of the applications, and D-117's passthrough routes, which therefore sit behind both bounds without a change. They listen on the pod's loopback and read a PROXY header from it alone; `edge`, `edge-web` and the middle entrypoint read none, so a client cannot name another address, and the middle one counts every connection as 127.0.0.1. The routers on `edge` and `edge-web`, the capped and the uncapped, send a PROXY v2 header; the middle router passes the bytes on, that header included, and adds none.
- **Streams.** `websecure` and `web` allow 8 concurrent HTTP/2 streams per connection, so a full connection costs about 1 MiB.
- **The numbers.** Traefik's room is 460 MiB − 15 MiB idle − 100 MiB that D-227's route keeps = 345 MiB.
  - Port 80 serves the redirect to HTTPS and the certificate issuer's HTTP-01 checks: 16 per address, 64 in total, at most about 64 MiB.
  - Port 443: 64 per address, at most about 64 MiB, so one address takes a fifth of the room; (345 − 64) ÷ 1 MiB ≈ **280** in total.
  - 1 MiB is the mean of 60 full connections measured through both hops (59 MiB). The two totals fill the 345 MiB; the margin is the gap between Go's memory limit, which it collects garbage to keep, and the 512Mi at which Kubernetes stops it.
- **Past a bound.** Traefik closes the connection during the TLS handshake: the client gets an error at once, not a wait. Traefik logs `max number of connections reached for <address>` for a bound of one address, and for `127.0.0.1` for the total. It has no metric of refusals, so `ehosctl`'s server status will count the lines of the last hour and show the last address.
- **Uncapped addresses.** `--ingress-uncapped <CIDR>` at install adds a TCP router on `edge` and `edge-web` matching `ClientIP(<CIDR>)` that passes straight to the inner entrypoint with a PROXY v2 header: for a proxy in front of EHOS, or an office behind one address. The installer refuses a range that overlaps the cluster's pod addresses, which would take every pod out of both bounds.
- **The MCP server.** It calls applications at their public address, through both bounds, like any pod. With this decision, its pool of connections to applications closes a connection after a few seconds idle (today Req's default pool keeps them), so each pod, which serves at most 8 requests at once, holds about 8 connections.

### Consequences

- Good, because Traefik's memory stays under its limit against any number of addresses: Kubernetes does not restart it, and the people connected keep their open connections.
- Good, because one address takes at most about a fifth of the room, so others are still served while it is at its bound.
- Good, because it works on k3d, on a server and on a managed cluster alike, and the Cluster job will test it.
- Good, because pods inside the cluster reach Traefik through the same entrypoints, so an application is bounded by its pod's address too.
- Good, because the governance plane still receives the client's address in D-117's PROXY header: measured through both hops on #2470.
- Bad, because where something in front of Traefik hides the client's address, as a managed cluster's load balancer can, every client counts as one address ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)), and all of them together get 64 connections. INSTALLING.md will say to list that address with `--ingress-uncapped`.
- Bad, because once 280 connections are open on port 443, every new client is refused until some close: an attack from about 5 addresses keeps new people out for as long as it lasts, and pods that call a public address, the MCP server among them, are refused too, so assistants fail for people already connected. Only protection in front of the server, the cloud provider's or a service of its own, stops an attack from many addresses; INSTALLING.md will say so.
- Bad, because about 280 connections at once is a bound on the whole installation: a browser tab with the console holds about 2, so about 100 to 150 people at once. A larger installation raises Traefik's memory and the bounds with it, by the arithmetic above.
- Bad, because 4 addresses together can fill port 80, and then the redirect to HTTPS and the HTTP-01 checks fail until they leave. A certificate is renewed 30 days before it ends and the issuer retries, so a short block does not stop the server; a long one does. The threat model names it.
- Bad, because a page that loads many files at once waits longer, as only 8 load at a time on one connection.
- Bad, because each connection holds three sockets in Traefik, so it costs more than a direct one: one hop doubled the cost of an HTTP/1.1 connection. The costs the bounds use were measured through both hops.
- Bad, because an address on `--ingress-uncapped` is outside both bounds, and an office behind one address that is not on the list fits about 30 people with the console open. INSTALLING.md will say when to list an address and what it costs.
- Bad, because under an attack Traefik writes one log line per refused connection, with no rate limit. The kubelet's rotation bounds it on the node's disk; a bound in the log path is a follow-up if it is needed.
- *Amended on 14 December 2026 ([#2533](https://github.com/EmpoweredHouse/eh-os/issues/2533)):* Bad, because Traefik's counts start again at zero when it reloads its configuration, as it does when a route or its backends change. Connections open before a reload stay open, so the bound of each address and the total both admit a full bound again after each reload. A flood that holds its connections across one reload can take Traefik past its memory limit, and Kubernetes then restarts it. The memory claims of this record hold between reloads only. A client cannot ask Traefik to reload, but a change it causes can: a pod of an application that restarts or stops being ready. The person who decides accepted this risk; [#2533](https://github.com/EmpoweredHouse/eh-os/issues/2533) moves the counts where a reload does not reach them.
- Bad, because the path from the internet through k3s's ServiceLB is not in CI: k3d's load balancer makes every client one address. INSTALLING.md will say how to check the bounds on a real server.
- Neutral: the refused client sees a TLS error, not a TCP reset; for the client, both are an immediate failure.

### Confirmation

A Cluster test (to be written in phase 4 of #2470, then given an ID in [TESTING.md](../TESTING.md)), with pods as clients, each with its own address, reaching Traefik through its Service. Each connection holds 8 streams that download an answer the pod does not read. It passes when:

1. pod A's 65th connection on port 443 is refused, and Traefik's log names pod A's address;
2. five pods opening 64 each get 280 together, and the rest are refused at once;
3. with the 280 held, Traefik's `memory.peak` stays below 460 MiB and its restart count stays 0;
4. once they close, a new pod is answered;
5. a pod's 17th connection on port 80 is refused.

A unit test holds that the MCP server's pool closes idle connections. The installer's tests in ehos-tools hold the entrypoints, the routers, the bounds and the stream limit.

## Pros and cons of the options

### 1. Two hops: a bound for each address, then one for all

- Good, because it bounds Traefik's memory against any number of addresses.
- Good, because it needs nothing on the server, so it holds on every cluster D-79 installs into.
- Good, because the same rule covers clients from the internet and pods inside the cluster.
- Bad, because each connection holds three sockets in Traefik.
- Bad, because during a large attack new clients are refused, not only the attacker's.
- Bad, because the installer and the chart change together, in that order across an upgrade.

### 2. A bound for each address alone

- Good, because a large attack does not refuse other new clients.
- Bad, because seven addresses at 64 connections each still take Traefik past the 512Mi at which Kubernetes stops it, and then everyone loses service, the people connected included.

### 3. A kernel rule set over SSH, loaded by systemd

- Good, because a refused connection costs Traefik nothing: the kernel resets it.
- Bad, because it reaches only a server the installer has SSH to, not k3d or a managed cluster, and adds a unit on the server, where D-79 counts "nothing new runs on the server" as a reason for its choice.
- Bad, because pods reach Traefik at its ClusterIP and never meet a rule on the node's ports.
- Bad, because it needs its own table, its place among k3s's and kube-router's rules, its persistence across reboots on each image, and its removal.

### 4. The kernel rule set by cloud-init alone

- Good, because it adds nothing to an upgrade.
- Bad, because only servers made after it have it, and it changes only when the server is made again; with the bad of option 3 besides.

### 5. A privileged DaemonSet that keeps the kernel rule

- Good, because it reaches each node of a cluster without SSH.
- Bad, because EHOS would run a pod with `NET_ADMIN` on the node's network, which none of its components does today ([network.md](../architecture/cross-cutting/network.md)), and whoever takes its namespace inherits it.
- Bad, because pods inside the cluster still bypass it, as in option 3.

### 32 streams per connection

- Good, because a page with many files loads in fewer rounds.
- Bad, because a full connection costs 2 to 3.5 MiB, so only about 100 connections fit in total, about 40 people at once.

### 256 connections per address with a 1Gi limit

- Good, because about 4 times more people fit behind one address.
- Bad, because every installation gives Traefik twice its memory, for a case `--ingress-uncapped` covers.

## More information

Decided under #2470. The red team's reports, the plan and the measurements are comments on that issue. Revisit when Traefik offers a bound for all connections of an entrypoint or a metric of refused connections, when the measured cost of a connection changes with a new Traefik, or when an installation needs more than one replica of Traefik.
