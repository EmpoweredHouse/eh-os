---
status: proposed
date: 2026-12-20
decision-makers: []
consulted: [D-56, D-125, D-135, D-136, D-170, D-201, D-240, "#894", "#2651", "Postgrex 0.23.1 (`ssl_negotiation: :direct`)", "PostgreSQL 17 release notes, direct TLS connections"]
---

# D-253 · A database outside the installation stays reached at the chart's address ranges after Postgrex's direct TLS, since the application's proxy would carry it only at a cost it does not yet repay

## In short

An application can use a company's own PostgreSQL database outside the installation, for example
one in the company's cloud. A network rule lets the application reach the subnet of that database.
Anything else there on the same port is reachable too. The database library can now start
encryption at once. So the proxy for other outside hosts could check the database's name
instead. We checked this path and keep the rule for now. The proxy path
needs a proxy for each database, a change to the library, and a new way for each application to
connect. It also puts every query through one small program that each update restarts. We return
to it when those costs fall.

## Context and problem statement

[D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)
lets a workload reach a database outside the installation by a rule in its environment to the IPv4
ranges the chart lists for that resource, on its port: the one exception to
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)'s
"never an `ipBlock`". It is built: `deploy/charts/ehos/templates/data-external.yaml`, the rule in
`lib/ehos/operator/binding.ex` and the chart's admission policy in `operator-admission.yaml`.

D-170 turned down the application's own egress proxy
([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md))
because PostgreSQL starts TLS only after a request in plain text, so the proxy, which reads the
name in the TLS client hello, has nothing to read, and Postgrex offered no other way. Its first
"Revisit when" has fired: Postgrex 0.23.0 added `ssl_negotiation: :direct`, and EHOS runs 0.23.1.
With it Postgrex opens TLS as its first bytes, offers the ALPN protocol `postgresql` (`ssl/3` in
`deps/postgrex/lib/postgrex/protocol.ex`) and names the server in the client hello
(`do_handshake/2`). A PostgreSQL 17 or later server accepts that.

This record is the revisit, under [#2651](https://github.com/EmpoweredHouse/eh-os/issues/2651).
A red team read a first draft that chose the proxy; what it found is in "Pros and cons", and
decided the outcome.

## Decision drivers

- A workload reaches only the database it is bound to.
- No environment holds a rule to an address range.
- A deployment and a release do not cut a running application's connections to its data.
- Channel binding ([D-240](0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md))
  keeps working: TLS stays end to end between the workload and the server.
- No component in the path of every query that EHOS must size, and no library change EHOS keeps
  itself.

## Considered options

1. **Keep D-170's address ranges**, and record what the proxy would need.
2. **Postgrex tunnels through an HTTP `CONNECT` proxy**, upstream, and a proxy carries direct TLS
   to the database.
3. **A `CONNECT` relay in `ehos_app`**: a few lines that listen on localhost, open the tunnel
   through the proxy and copy bytes, so today's Postgrex connects to localhost with the server's
   name given as `server_name_indication`.
4. **A TCP port in the proxy** that reads the client hello and routes by its name, with no
   `CONNECT`.

## Decision outcome

Chosen: **keep D-170's address ranges**, because every way through the proxy meets the first
three drivers only with a proxy of each binding's own, sized for every query and kept up across
releases, and a change in every application and in EHOS's own Jobs; and the exception it would
close is bounded already. D-170 stands as decided, with its consequences.

The exception stays bounded by what D-170 built:

- the chart takes IPv4 ranges with a prefix of `/20` or longer, and refuses link-local and
  loopback;
- admission admits an `ipBlock` in an environment only for a range the chart listed, on that
  resource's port;
- every role has a password, and every connection verifies the server's name and CA;
- the guide says to give the database a subnet of its own.

### Consequences

- Good, because nothing changes for a running installation, an application or `ehos_app`.
- Good, because every query keeps reaching its server with no component in between.
- Bad, because D-136 keeps its exception, and a bound workload keeps reaching whatever else
  answers in a listed range on that port. A company that puts other servers in the database's
  subnet widens what a workload can reach.
- Bad, because a compromised operator can still open a listed range in any environment, as D-170
  says.
- Bad, because the work below is not started, so the next revisit begins from this record, not
  from a design.

### Confirmation

D-170's own tests confirm what stays: `test/cluster/external_resource_test.exs`, the chart's tests
of the listed ranges (`deploy/charts/ehos/tests/data_external_test.yaml`) and the admission tests
of the `ipBlock` it admits (`deploy/charts/ehos/tests/operator_admission_test.yaml`).

## Pros and cons of the options

### Keep D-170's address ranges

- Good, because it is built and tested, and needs nothing new.
- Bad, because a range is coarser than a name, as D-170 says.

### Postgrex tunnels through an HTTP `CONNECT` proxy

- Good, because Squid and its check of the name in the client hello would be reused unchanged.
- Bad, because Postgrex has no way to ask a proxy for a tunnel (`:gen_tcp.connect` in
  `connect/5`), so nothing is built until its maintainers accept and release an option.
- Bad, because the application's proxy cannot carry it as it is. Its rule reaches public
  addresses only (D-125, `@private` in `lib/ehos/operator/egress_proxy.ex`). Squid admits a
  `CONNECT` by name and port and splices it by the name in the client hello, and its network rule
  works per pod. Once it may reach a listed private range, any other name in the application's
  `needs.egress` that resolves into that range is reached on that port, which reopens
  [#894](https://github.com/EmpoweredHouse/eh-os/issues/894). Each binding needs a proxy of its own
  whose one host is the resource's, and admission must hold the ranges to that proxy alone. Today
  it matches ranges by address and port only (`operator-admission.yaml`), not by resource.
- Bad, because a proxy is one replica of 200m of CPU and 128Mi, and becomes a new pod on every
  change of its hosts and every release of EHOS's image, with a shutdown of 1 second
  (`egress_proxy.ex`). Each would cut every open connection to the database. A proxy for a
  database needs replicas, a disruption budget, a longer shutdown, a size taken from the pool and
  its tunnels' timeouts set, since a LISTEN connection (`Postgrex.Notifications`, no
  `auto_reconnect` by default) does not come back by itself.
- Bad, because EHOS's own Jobs that reach the database from an environment, grants and reclaim
  (`binding.ex`, `grants.ex`), connect with libpq's variables under the environment's rule and lack
  the label the proxy admits; they would need the proxy and the option too.
- Bad, because a workload would need a variable of D-56 that says its database goes through a
  proxy with direct TLS, and an application on an older `ehos_app` would break when its resource
  switched. The chart would refuse the switch while the resource has bindings.
- Bad, because the hourly check (`resource_check.ex`) connects with the request in plain text, so
  it would have to try direct TLS too, or a front end that refuses it would pass. Whether Cloud
  SQL's and RDS's front ends accept direct TLS is not documented, and is unverified.
- Bad, because Postgrex sends a query's cancel request in plain TCP to the address it connected
  to, which would be the proxy, which refuses it; a timed-out query would keep running on the
  server.

### A `CONNECT` relay in `ehos_app`

- Good, because it works with today's Postgrex: `server_name_indication` is set only when none is
  given (`Keyword.put_new` in `do_handshake/2`), so a connection to localhost still sends and
  verifies the server's name.
- Bad, because every other cost of the option above stays: a proxy for each binding, its size and
  its restarts, the Jobs, the variable, the check and the cancel request.
- Bad, because EHOS would write and keep a network client of its own, in every application and in
  its own image, where a standard library should do it.

### A TCP port in the proxy

- Good, because nothing waits on Postgrex: a client with direct TLS connects to the port as if it
  were the server.
- Bad, because Squid cannot route a TCP connection by its client hello without a `CONNECT`, so a
  second program (HAProxy, Envoy) runs in every such proxy, with its image, configuration and
  tests, and every cost of the second option but the first stays.

## More information

Decided under [#2651](https://github.com/EmpoweredHouse/eh-os/issues/2651). A red team read a
first draft that chose the second option; its findings that held are the second option's "Bad"
lines above, and the pull request that proposed this record lists them all.

When this record is accepted, D-170's note of 17 December 2026 is followed by one that names it.

Revisit when one of these holds:

- Postgrex can open its connection through an HTTP `CONNECT` proxy, or through a socket the
  caller gives it;
- Cloud SQL's and RDS's front ends are shown to accept direct TLS, in the runs on each cloud that
  [D-201](0201-a-release-offers-a-database-outside-the-installation-once-its-check-has-passed-on-cloud-sql-and-the-run-on-rds-follows-without-holding-it.md)
  asks for;
- a company needs a bound workload held to the database alone, not its subnet;
- EHOS's egress proxies get replicas and keep connections across a release for another reason.
