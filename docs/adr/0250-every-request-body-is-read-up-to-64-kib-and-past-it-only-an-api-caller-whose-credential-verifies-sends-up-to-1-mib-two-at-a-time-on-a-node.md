---
status: accepted
date: 2026-12-18
decision-makers: [Emil]
consulted: []
---

# D-250 · Every request body is read up to 64 KiB, and past it only an API caller whose credential verifies sends up to 1 MiB, two at a time on a node

## In short

Anyone on the internet can send a large request to the console's server. The server reads and
decodes it before it checks who sent it. A few such requests at the same time can use all the
memory of the server, and the console stops. With this decision, the server reads at most 64 KiB
of a request from a caller that it does not know. Only a person or an application with a valid
credential can send more, up to 1 MiB. Each server reads at most two such requests at a time.
When both places are in use, the server asks the caller to try again a few seconds later.

## Context and problem statement

`EhosWeb.Endpoint` parses every request body with `Plug.Parsers` before the router authenticates
the caller. Its defaults read a JSON or multipart body of up to 8 MB and a form of up to 1 MB, and
decode a JSON body in a heap of up to 4,000,000 words, 32 MB. Nothing bounded how many requests a
node reads at once (#2460). The governance plane's container has a memory limit of 512Mi
(`deploy/charts/ehos/values.yaml`), so about ten such requests at once take it out of memory, and
Kubernetes restarts it.

[D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
under #2409 and PR #2458, bounded the one route that needs more than 8 MB: a workload's message to
`POST /api/v1/mail` verifies the credential before the body is read, and each node reads one large
message at a time, answering another 429 with `Retry-After`. The review of #2458 named the rest of
the API as a residual. [D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)
bounds the connections that reach the ingress controller, at most 64 HTTPS connections from one
address and 280 in all; the console's own HTTPS listener takes at most 1000. The console serves
HTTP/1.1 only, so a connection carries one request at a time.

No route parsed this way needs 8 MB. Without a credential, the largest body a route takes is the
token endpoint's form, a few kilobytes, which `EhosWeb.Plugs.TokenBody` already bounds at 64 KiB.
With one, the largest JSON body is a secret's value of up to 65,536 bytes, which JSON escapes make
larger than 64 KiB. A manifest, a document to check and a deployment's manifest are read as sent,
up to 1 MiB (`EhosWeb.Plugs.RawBody`); a deployment's and a build's parts are read in their own
plugs, after the caller is authenticated.

What a body costs was measured on the decoder EHOS uses (Jason, through Plug 1.20.6). A 64 KiB
body of empty strings needs about 4 MB of heap while it is decoded, and its term about 0.7 MB; a
body of empty objects, 1.5 MB and 0.85 MB. Plug's documentation says a dense document of 1 MB needs
about 2,500,000 words, 20 MB.

## Decision drivers

- A caller without a credential cannot make a node read more than a small body, whatever the route the endpoint's plugs serve.
- The memory that large bodies take on a node is bounded, whoever sends them.
- Every route keeps the bodies it takes today.
- A caller whose large body is refused learns why and when to try again, as on the mail route.
- The bound uses Plug's own limits where it can, and the mechanism D-140 already has.

## Considered options

1. A lower default for every body, 64 KiB, and up to 1 MiB on the API only for a caller whose
   credential verifies, past 64 KiB in one of two places of the node.
2. A lower default alone: 1 MiB for every JSON body and multipart body, from anyone.
3. Places alone: the 8 MB default kept, and every body past a small size read in one of the node's
   places, from anyone.
4. Authentication before every body is read, in the endpoint rather than the router.

## Decision outcome

Chosen option: **1**, because it is the one that bounds both what a caller without a credential
costs and how many large bodies a node holds, with no route losing a body it takes.

- **The default.** `EhosWeb.Plugs.BodyReader` reads every body for `Plug.Parsers` and
  `EhosWeb.Plugs.RawBody` up to 64 KiB, whatever the parser's own limit. The form parser and the
  multipart parser have a limit of 64 KiB; the multipart parser reads its parts itself, and the
  routes that take parts read them in their own plugs.
- **With a credential.** Past 64 KiB, a request to the API (`/api/…`) whose bearer credential
  verifies, as `EhosWeb.Plugs.APIAuth` verifies it, reads on: up to 1 MiB for JSON, up to a
  document's own limit for `RawBody`. It must say its length in `Content-Length`, and the rest must
  arrive within 60 seconds, each read waiting no longer than the time left, as on the mail route.
  A body that says a length past the limit is refused before it takes a place. JSON is decoded in
  Plug's default heap, 32 MB at most.
- **The places.** Such a body first takes one of the node's 2 places for a large API body
  (`EhosWeb.LargeBodies`, beside its one place for a large message), one for each credential, so
  that one credential cannot hold both. It holds the place until the request's process ends, after the
  route has acted on the body; the answer closes an HTTP/1 connection, so that the process and what it
  holds of the body end with it. With both places held, the request is answered 429
  `too_many_calls`, with `Retry-After: 15`, the connection closes, and a warning names the route
  and the holders.
- **Without one.** Past 64 KiB, an API request whose credential does not verify, or that has none,
  is answered as `APIAuth` would answer it in the router, 401 with its challenge, and the connection
  closes. Elsewhere a body past 64 KiB is answered 413.
- **What no route reads.** A request whose body is past 64 KiB, or sent in chunks, closes its
  HTTP/1 connection after the answer (`EhosWeb.Plugs.CloseAfterLargeBody`), which wraps the endpoint, so that the static
  files, the sockets and the redirect of plain HTTP close it too. A route can answer
  without reading the body; Bandit would then read up to 8 MB of it to keep the connection open.
  The multipart parser reads 64 KiB at a time, where Plug reads 1 MB.
- **Mail.** A workload's message to `POST /api/v1/mail` keeps D-140's path. A person's credential
  there, or a credential that does not verify, follows this decision.

### Consequences

- Good, because a caller without a credential costs a node at most 64 KiB of body on each
  connection, about 120 times less than before, and is refused before the rest is read.
- Good, because large bodies hold at most about 2 × (1 MiB + 32 MB) of a node's memory, whoever
  sends them, beside D-140's one large message.
- Good, because no route loses a body it takes: the largest JSON body, a secret, fits within 1 MiB.
- Good, because a refused caller learns why: 401 to take a credential, 429 with when to try again.
- Bad, because the cost of a small body still grows with the number of connections. At D-229's
  280 connections, 64 KiB bodies whose decode peaks at the same time could need about 1.1 GB, past
  the container's limit. A decode takes milliseconds, so the peaks rarely meet; a bound on decodes
  at once would close it, and is a follow-up if it is needed. The LiveView socket has a larger
  cost of this kind already: a message of 256 KiB, decoded in up to 32 MB.
- Bad, because the LiveView socket's long-poll fallback reads a request of up to 8 MB from anyone
  before the endpoint's plugs run, which Phoenix offers no option to lower
  ([D-46](0046-audit-records-own-account-links-and-api-refusals.md)). This decision does not
  reach it; the threat model names it.
  *Amended on 22 December 2026 ([#2799](https://github.com/EmpoweredHouse/eh-os/issues/2799)):*
  a long-poll request past 512 KiB, or one that does not say its length, is refused 413 before its
  body is read (`EhosWeb.Plugs.LongPollBody`).
- Bad, because two credentials can hold both places by sending slowly, for 60
  seconds and the time their calls take, and other large API bodies on that node are refused 429
  meanwhile. Each refusal is logged with the holders. Large API bodies are rare: a secret near its limit, a manifest past 64 KiB.
- Bad, because a client must say the length of a body past 64 KiB. `ehosctl` and Req do; a client
  that sends a chunked body gets 413.
- Bad, because a person who runs two `ehosctl` commands with large bodies at once, with one
  credential, gets 429 for the second, which `Retry-After` says when to send again.
- Bad, because over HTTP/2 nothing closes: each request has a process of its own, which ends with
  its answer. The console serves HTTP/1.1 only.
- Bad, because a connection that sends a body past 64 KiB is not kept for the next request: a
  workload that sends many messages with attachments opens a connection, and its TLS, for each.
- Bad, because a client that sent a JSON body between 1 MiB and 8 MB is refused now. No route
  takes one, and no EHOS client sends one.
- Bad, because a workload's message to the mail route within 8 MB still takes no place, as D-140
  decided: any workload can make a node read 8 MB, decoded in 32 MB, on each connection. A
  follow-up decides whether those messages take a place too.
- Neutral: a body past 64 KiB that a caller with a credential sends to a route outside the API is
  refused 413, as no such route takes one.

### Confirmation

`test/ehos_web/body_limits_test.exs` holds the bounds through the endpoint, and each test fails if
its part of the decision stops holding (shown by mutation on #2460): a body up to 1 MiB from a
caller whose credential verifies, in a place it gives back; 401 without a credential or with one
that does not verify, before a place is taken; 429 with every place held; 413 past 1 MiB and
without `Content-Length`; 413 for a form past 64 KiB outside the API.
`test/ehos_web/plugs/mail_body_test.exs` holds the read within the deadline that both kinds of
place share.

## Pros and cons of the options

### 1. A default of 64 KiB, and 1 MiB with a credential, in one of two places

- Good, because it bounds both a caller without a credential and the large bodies of a node.
- Good, because it reuses D-140's mechanism: the credential verified before the body is read, the
  places, the deadline and the answers.
- Bad, because it verifies a credential twice for a large body, here and in the router.

### 2. A lower default alone

- Good, because it is a change of two options.
- Bad, because anyone could still make each connection read 1 MiB and decode it in 32 MB, with no
  bound on how many at once: 280 connections are about 9 GB.

### 3. Places alone

- Good, because it bounds the memory of large bodies with no credential check.
- Bad, because anyone could hold every place by sending slowly, and a person or `ehosctl` with a
  large body would be refused for as long as the attack lasts.

### 4. Authentication before every body is read

- Good, because no request without a credential would be read at all.
- Bad, because the router decides the answer of each route today, those that take no credential
  included: moving authentication into the endpoint would change every refusal's order and duplicate
  the router's pipelines.

## More information

Decided under #2460, after #2409 and PR #2458. Revisit when a route needs a body past 1 MiB, when
the governance plane's memory limit changes, or when measurements show the decodes of small bodies
meeting under load.
