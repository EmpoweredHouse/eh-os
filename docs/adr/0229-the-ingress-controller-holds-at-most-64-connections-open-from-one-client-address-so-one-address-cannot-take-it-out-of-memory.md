---
status: proposed
date: 2026-12-14
decision-makers: []
consulted: []
---

# D-229 · The ingress controller holds at most 64 connections open from one client address, so one address cannot take it out of memory

## In short

Each request to an EHOS server goes through one ingress controller. One person on the internet can open thousands of connections to it. The controller then uses all its memory, Kubernetes restarts it, and the console and every application stop until it is up again. With this decision, the controller keeps at most 64 connections open from one address. It refuses the next connection from that address, and its log names the address. Other people are still served. The number comes from a measurement, so that one address uses at most half of the free memory. An administrator can remove the limit for an address that many people share, such as a proxy in front of EHOS.

## Context and problem statement

EHOS's Traefik is one replica with a memory limit of 512Mi, which its chart turns into a Go memory limit of 460 MiB ([ehos-tools#1603](https://github.com/EmpoweredHouse/ehos-tools/pull/1603), under #2438). Nothing bounded how many connections a client holds open to it: past the limit, Kubernetes restarts Traefik, and every address of the installation stops answering for that time (#2470). [D-227](0227-the-ingress-controller-holds-at-most-64-requests-to-the-mcp-server-open-from-all-clients-together-so-many-addresses-can-refuse-the-mcp-server-but-not-take-the-ingress-out-of-memory.md) bounds only the requests to the MCP server.

What one connection costs was measured on Traefik 3.7.15 (the comments on #2470). An HTTP/1.1 connection with an unfinished request costs about 0.07 MiB; an HTTP/2 connection whose streams each download an answer the client does not read costs about 2.4 MiB with 32 streams, and grows with the streams Traefik allows (250 by default). Traefik's HTTP middlewares count requests, not connections, and act only once a request is read.

[D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md) installs EHOS into any cluster from a workstation, so a bound that needs the server's own kernel does not reach k3d or a managed cluster. [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) passes the console's TLS through Traefik and tells the governance plane the client's address in a PROXY header, which the bound must not lose.

## Decision drivers

- One client address cannot take Traefik past its memory limit, whatever it sends.
- Other clients are still served while one address is at the bound.
- The bound works wherever EHOS is installed, k3d included, so the Cluster job can show it.
- The client's real address still reaches the routes and the governance plane.
- A refusal leaves a trace that names the address.
- An installation where many people share one address stays usable.

## Considered options

1. Traefik caps the connections of each address: a catch-all TCP router on new public entrypoints, with `inFlightConn`, passes each connection over the PROXY protocol to the inner entrypoints that hold today's routes.
2. A kernel rule on the server (nftables `ct count`), set by the installer over SSH and loaded at boot by a systemd unit.
3. The same kernel rule set only by cloud-init when the server is made.
4. A privileged DaemonSet on the node's network that keeps the kernel rule.

And for the number: a cap computed from the measured cost of a connection, or 256 with the memory limit raised to about 1Gi.

## Decision outcome

Chosen option: **1, Traefik caps the connections of each address**, with **64** connections per address and **32** HTTP/2 streams per connection, because it is the one option that holds on every cluster EHOS installs into and covers pods that reach Traefik inside the cluster, with no new component on the server.

- **Entrypoints.** The installer makes `edge` (443) and `edge-web` (80) the public entrypoints. Each has one TCP router, `HostSNI(*)` with `inFlightConn: {amount: 64}`, which passes the connection with a PROXY v2 header to `websecure` and `web`. These keep their names and every route: the Ingresses of EHOS and of the applications, and D-117's passthrough routes, which therefore sit behind the cap without a change. They listen only inside Traefik's pod and trust the PROXY header from it alone.
- **Streams.** `websecure` allows 32 concurrent HTTP/2 streams per connection.
- **The number.** Traefik's room is 460 MiB − 15 MiB idle − 100 MiB that D-227's route keeps = 345 MiB. One address may take half, 172 MiB, so the rest is left to others during an attack. 172 ÷ 2.4 MiB = 71; the cap is 64, which leaves a margin for the spread between runs.
- **Past the cap.** Traefik closes the connection during the TLS handshake: the client gets an error at once, not a wait. Traefik logs `max number of connections reached for <address>`; it has no metric of refusals, so `ehosctl`'s server status counts the lines of the last hour and shows the last address.
- **Uncapped addresses.** `--ingress-uncapped <CIDR>` at install adds a TCP router on `edge` matching `ClientIP(<CIDR>)` with no cap: for a proxy in front of EHOS, or an office behind one address.
- **The MCP server.** It calls applications at Traefik's internal port, without the cap, which a network policy opens to its pods alone, since one pod carries the calls of every assistant.

### Consequences

- Good, because one address holds at most about 154 MiB of Traefik's memory, about half of what is free, whatever it sends.
- Good, because it works on k3d, on a server and on a managed cluster alike, and the Cluster job tests it.
- Good, because pods inside the cluster reach Traefik through the same entrypoints, so an application is capped by its pod's address too.
- Good, because the governance plane still receives the client's address in D-117's PROXY header: measured through the hop on #2470.
- Bad, because many addresses together can still take Traefik out of memory. Accepted: a bound for all clients together refuses everyone during an attack.
- Bad, because each connection costs Traefik about twice as much (0.15 MiB instead of 0.07 MiB), since it holds two sockets. The cap bounds it.
- Bad, because an address on `--ingress-uncapped` is outside the bound, and an office behind one address that is not on the list fits about 15 to 30 people with the console open in a few tabs each. INSTALLING.md says when to list an address and what it costs.
- Bad, because under an attack Traefik writes one log line per refused connection, with no rate limit. The kubelet's rotation bounds it on the node's disk; a bound in the log path is a follow-up if it is needed.
- Bad, because the path from the internet through k3s's ServiceLB is not in CI: k3d's load balancer makes every client one address. INSTALLING.md says how to check the cap on a real server.
- Neutral: the refused client sees a TLS error, not a TCP reset; for the client, both are an immediate failure.

### Confirmation

A Cluster test (to be written in phase 4 of #2470, then given an ID in [TESTING.md](../TESTING.md)): two pods reach Traefik through its Service. Pod A opens HTTP/2 connections, each with 32 streams downloading an answer it does not read, until it is refused; pod B makes a request at the same time. It passes when pod A is refused past 64 connections, Traefik's log names pod A's address, Traefik's `memory.peak` stays below 460 MiB with no restart, pod B is answered, and the MCP server's internal port is not capped. The installer's tests in ehos-tools hold the entrypoints, the routers and the stream bound.

## Pros and cons of the options

### 1. Traefik caps the connections of each address

- Good, because it needs nothing on the server, so it holds on every cluster D-79 installs into.
- Good, because the same rule covers clients from the internet and pods inside the cluster.
- Good, because Traefik's own log names each refused address.
- Bad, because each connection holds two sockets in Traefik, about twice the memory.
- Bad, because the installer and the chart change together, in that order across an upgrade.

### 2. A kernel rule set over SSH, loaded by systemd

- Good, because a refused connection costs Traefik nothing: the kernel resets it.
- Bad, because it reaches only a server the installer has SSH to, not k3d or a managed cluster, and adds a unit on the server, against D-79's "nothing new runs on the server".
- Bad, because pods reach Traefik at its ClusterIP and never meet a rule on the node's ports.
- Bad, because it needs its own table, its place among k3s's and kube-router's rules, its persistence across reboots on each image, and its removal.

### 3. The kernel rule set by cloud-init alone

- Good, because it adds nothing to an upgrade.
- Bad, because only servers made after it have it, and it changes only when the server is made again; with the bad of option 2 besides.

### 4. A privileged DaemonSet that keeps the kernel rule

- Good, because it reaches each node of a cluster without SSH.
- Bad, because EHOS would run a pod with `NET_ADMIN` on the node's network, which none of its components does today ([network.md](../architecture/cross-cutting/network.md)), and whoever takes its namespace inherits it.
- Bad, because pods inside the cluster still bypass it, as in option 2.

### 256 connections with a 1Gi limit

- Good, because about 4 times more people fit behind one address.
- Bad, because every installation gives Traefik twice the memory of the server, for a case `--ingress-uncapped` covers.

## More information

Decided under #2470. The red team's report, the plan and the measurements are comments on that issue. Revisit when Traefik offers a metric of refused connections, when the measured cost of a connection changes with a new Traefik, or when an installation needs more than one replica of Traefik.
