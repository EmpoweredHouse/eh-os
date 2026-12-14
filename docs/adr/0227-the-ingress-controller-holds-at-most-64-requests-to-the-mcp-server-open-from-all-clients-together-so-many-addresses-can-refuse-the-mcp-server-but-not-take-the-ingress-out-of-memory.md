---
status: accepted
date: 2026-12-13
decision-makers: [Emil]
consulted: []
---

# D-227 · The ingress controller holds at most 64 requests to the MCP server open from all clients together, so many addresses can refuse the MCP server but not take the ingress out of memory

## Context and problem statement

EHOS's Traefik reads the whole body of each request to `mcp.<host>`, at most 256 KiB, and keeps it
in memory before the MCP server checks a token ([#2237](https://github.com/EmpoweredHouse/eh-os/issues/2237)).
It lets each client address, or each /64 of IPv6 addresses, hold 8 such requests open. A body sent a
little at a time stays in memory until Traefik's read timeout ends, 60 seconds.

Nothing bounds the sum. Measured on Traefik 3.7.15 with 8 bodies of 256 KiB held by each address,
each address added 3.6 MiB; 64 addresses took Traefik from 14 MiB to 246 MiB. With a memory limit of
128 MiB, those 64 addresses had Traefik killed for its memory. Traefik is the one ingress
controller: the console and every application behind it go with it. Without a limit, the same
addresses fill the node's memory instead ([#2438](https://github.com/EmpoweredHouse/eh-os/issues/2438)).

A shorter read timeout does not bound this. A caller that keeps sending slow bodies opens new ones
as the old ones end, so the memory held stays the same. The timeout also applies to the whole HTTPS
entrypoint: `ehosctl`'s deployment upload carries up to 32 MiB of graph documents, and an
application's own uploads have no bound EHOS knows.

## Decision drivers

- The ingress controller stays up whatever the MCP server's callers send: the console and the
  applications do not depend on the MCP server.
- What the MCP server's callers cost the ingress controller is a bound EHOS can state, so its
  memory limit can be set from a measurement.
- A slow upload to the console or an application still finishes.

## Considered options

1. A second `inFlightReq` for `mcp.<host>`, with one key for all requests: 64 requests from all
   clients together, beside the 8 of each address; the ingress controller gets a memory limit set
   from it.
2. A memory limit on the ingress controller alone, sized for some number of addresses.
3. A shorter read timeout on the HTTPS entrypoint, with or without a memory limit.

## Decision outcome

Chosen option: **"A second `inFlightReq` with one key for all requests"**, because it is the only
option that bounds what the MCP server's callers cost the ingress controller, whatever the number
of addresses they send from. The read timeout stays at 60 seconds.

The key is a header that the ingress controller sets on each request to `mcp.<host>`, over any
value the client sends. Traefik's own key without a `sourceCriterion` is the Host header as the
client wrote it. A port, a capital letter or a final dot reach the same router under another key,
and each key gets 64 of its own.

### Consequences

- Good, because 64 bodies held at once took Traefik about 40 MiB more than when idle, measured, and
  each of the 64 holds at most 1 MiB of its answer in memory, so a memory limit can cover them
  with room left for the console and the applications.
- Good, because a caller refused by the 64 costs the ingress controller only its connection.
- Bad, because callers from 8 addresses or more can hold the 64 and refuse the MCP server to
  everyone else, for as long as they keep sending slow bodies. The console and the applications
  are not refused. Mitigation: none beyond the rate limit of each address; a caller with that many
  addresses is visible in the ingress controller's log.
- Bad, because 64 is shared by all the people of the installation: 8 pods of the MCP server at 8
  connections each serve 64 requests at once, so an installation that scales past 8 replicas meets
  this bound first.
- Neutral: each replica of the ingress controller counts its own 64.
- Neutral: the memory limit of the ingress controller is set by the installer in ehos-tools
  ([ehos-tools#1603](https://github.com/EmpoweredHouse/ehos-tools/pull/1603)), not by EHOS's chart. Other connections, of any route, still cost the ingress controller memory: about
  0.12 MiB for each connection open over HTTP/1.1 and about 5 MiB for an HTTP/2 connection with
  100 streams, measured. The memory limit bounds them all; past it, Kubernetes restarts the
  ingress controller.

### Confirmation

`deploy/charts/ehos/tests/mcp_test.yaml` compares each of the two `inFlightReq` middlewares whole,
and the middleware that sets the key: the test fails if the one of 64 counts by anything but that
key, the key is no longer set, or the one of 8 loses its own `sourceCriterion`. The
measurement is repeated when Traefik's pin moves, as the "More information" section below
describes.

## Pros and cons of the options

### A second `inFlightReq` with one key for all requests

- Good, because it bounds the sum, so the memory limit has a figure to be set from.
- Bad, because many addresses can refuse the MCP server to everyone.

### A memory limit alone

- Good, because it needs no change to the chart.
- Bad, because enough addresses then take the ingress controller, and with it the console and the
  applications, out of memory: 64 addresses did under 128 MiB.

### A shorter read timeout

- Good, because a body held by a client that stops sending ends sooner.
- Bad, because a caller that keeps sending holds the same memory.
- Bad, because the timeout applies to every route on the entrypoint, and slow uploads to the
  console or an application fail.

## More information

Decided under [#2438](https://github.com/EmpoweredHouse/eh-os/issues/2438), which holds the
measurement.

How it was measured: Traefik 3.7.15, the image the installer pins, in Docker, with a file provider
that holds the chart's middlewares. A client sent requests from many addresses, which it named in a
PROXY protocol header. It sent each body less its last byte, and read the container's anonymous
memory from its cgroup. The key was checked the same way: with one request held, requests that
wrote the Host header with a port, a capital letter or a final dot, and requests that sent the
header with another value, were each refused.

Revisit when the MCP server can run more than 8 replicas, or when Traefik offers a read timeout for
one router.
