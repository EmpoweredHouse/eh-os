---
status: accepted
date: 2026-12-28
decision-makers: [Emil]
consulted: []
---

# D-262 · A caller who has not proved who it is gets 429 past a number of requests a minute from one address, counted by the governance plane

## In short

Anyone on the internet can open the log-in page of EHOS as often as they want. EHOS never says "too many", so a broken script does not stop, and one computer can ask for thousands of pages a second. With this decision, EHOS counts the requests of each address that come without a sign-in. Past 600 in a minute, the answer is "too many requests", with the time to wait. A person who signed in is not counted, and a good credential is never refused. An office behind one address has room for about 60 people who sign in with a password during the same minute. An administrator can exempt an address, such as a large office.

## Context and problem statement

The penetration test of December 2026 found public routes with no limit (L2), and a load test that got connection resets and never a 429. [D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md) bounds how many connections an address holds open, 64, and not what it sends on them. [D-261](0261-only-a-signed-in-person-opens-a-live-connection-to-the-console-and-the-pages-before-a-sign-in-are-plain-forms.md) closed the way to stop the console by its memory. What is left is the processor.

Measured on the governance image with 2 processors and 512Mi, on the console's own TLS listener ([#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840)). One address sends as fast as it can on 64 connections; another visitor opens the log-in page, on a new connection each time. In a row marked *, the visitor opens a page that reads the database instead, for which the wait without load is 11 ms and 79 ms:

| What the one address sends | Requests a second | Cost of one | Processors used by EHOS, and by its database | The other visitor waits, median and longest |
| --- | --- | --- | --- | --- |
| Nothing | 0 | | 0.04, 0 | 3 ms, 80 ms |
| The log-in page | 9,800 | 0.2 ms | 1.9, 0 | 31 ms, 49 ms |
| A mailed link that does not exist * | 3,500 | 0.3 ms | 1.1, 0.9 | 19 ms, 39 ms |
| A random token to `/oauth/revoke` * | 23,000 | 0.1 ms | 2.0, 0.7 | 19 ms, 28 ms |
| A random refresh token to `/oauth/token` * | 17,000 | 0.1 ms | 1.9, 0.9 | 14 ms, 18 ms |
| A form of 64 kB to the token endpoint | 220 | 9.4 ms | 2.0, 0 | 206 ms, 245 ms |
| Nested JSON of 64 kB to an unknown path | 2,100 | 1.0 ms | 2.0, 0 | 29 ms, 52 ms |
| A bad credential to the API | 39,600 | 0.04 ms | 1.5, 0 | 7 ms, 14 ms |

So one address did not stop these pages: no request failed, and the other visitor waited a quarter of a second at the worst. It can use the processors that nothing else uses. When the applications need them, the kernel shares them by the weight of each container, and the governance plane's is small (a request of 50m, without a limit, as [D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md) decides for every container). We did not measure the applications.

The ingress controller cannot count requests. The console's TLS passes through it ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)), so it sees connections and their addresses, and never a path. It gives the governance plane the client's address in a PROXY header.

## Decision drivers

- A caller past a limit learns it, and when to try again.
- A person who signed in, and a good credential, are never refused because of others at their address.
- An office behind one address keeps working, and an installation that cannot see its clients' addresses does too.
- One address cannot keep the database busy through the pages, or send mail to the company's people, without end.
- As few numbers as possible that somebody must choose and defend.

## Considered options

1. The governance plane counts, for each address, the requests that prove nobody, and answers 429 past a number.
2. Option 1, and bounds that hold whatever a caller sends: 1,200 new connections a minute for each address, refused before the TLS handshake, and 100 requests on one connection.
3. The ingress controller ends the console's TLS again and counts requests with its `rateLimit` middleware.
4. A service in front of the server (a cloud provider's or a CDN's) counts.
5. A bound for all addresses together, as well as for each.

## Decision outcome

Chosen option: **1**, because one address did not stop the console in the measurement, so a bound that would also refuse signed-in people and good credentials is not worth its cost. The counts are those of `Ehos.RateLimit`: fixed windows of a minute, in the memory of the node. An address is counted as `EhosWeb.TLSTransport` counts it today, an IPv6 one by its /64.

Each address has a count of its own in each group, so a script with an old credential does not keep a person from the log-in page:

| Group | What counts | A minute |
| --- | --- | --- |
| Pages | A request to a page of the console, or to `/oauth/authorize` and `/oauth/end_session`, from a browser that brings no session | 600 |
| Mail | A form that asks EHOS to mail a link, for a sign-in or a password; it counts under Pages too | 30 |
| Keys | `/.well-known/*`, which applications verify credentials with | 600 |
| Schemas | `/schemas/*` | 600 |
| Refused credentials | A refusal that EHOS gives because of who calls: 401 of the API and of `/oauth/userinfo`, a refused request to `/oauth/token`, and a `/oauth/revoke` that ends nothing | 600 |

- **Where a page is counted.** First in the browser's pipeline, before the check of a form's CSRF token and before any query. A request is not counted when its session cookie, or the cookie that keeps a person signed in, holds the token of a session. EHOS signed both. Whether that session still lives is not checked here, so a person whose session ended is not counted either. A post without a CSRF token counts too.
- **A credential is counted when it is refused**, so a good one is decided as before. Past the limit, the refusal is 429 in place of its own answer.
- **The refusal** has `Retry-After` and closes the connection. It is a page for a browser, `too_many_calls` for the API, the keys and the schemas ([refusals.md](../refusals.md)), and `slow_down` in OAuth's JSON for the OAuth endpoints. The token endpoint's limits of today get `Retry-After` too.
- **Not counted:** a static file, an unknown path, a request that is malformed before the router reads it, and a CORS preflight. A refusal would cost as much as the answer.
- **An address that is exempt.** A chart value, `governance.ingress.uncountedAddresses`, lists address ranges that are not counted: a large office, or a load balancer that hides its clients' addresses. INSTALLING.md will tell to give it the ranges of `--ingress-uncapped`. The exemption covers all five groups. The limits for a password stay for that address, and the limit of links for each person bounds the mail. Where TLS ends at a proxy in front, EHOS sees no client address and counts none, as for passwords today.
- **What stays.** The limits for a password (30 in 15 minutes for one address, 10 for one email address), for GitHub's callback and for each client's tokens.

**An office behind one address.** A person who signs in asks for about 10 pages, and is not counted after that. So 600 a minute is about 60 people who sign in during the same minute with a password or a passkey, and 30 who ask for a mailed link. D-229's 64 connections hold about 30 people with the console open, so an office reaches that bound first.

### Consequences

- Good, because an ordinary caller past a limit gets 429 and the time to wait, not silence.
- Good, because a signed-in person and a good credential are never refused by these limits.
- Good, because a mailed link that does not exist costs the database at most 600 queries a minute from one address, where today it is 3,500 a second.
- Good, because there are two numbers, 600 and 30.
- Bad, because a caller who ignores 429 still uses the processors that nothing else uses: a refusal costs about as much as a page. The console then answers others up to a quarter of a second later.
- Bad, because a refused credential is counted after it is checked, so a caller who ignores 429 can still make the database look up a token for each request to `/oauth/token` and `/oauth/revoke`.
- Bad, because a person who signed in once can keep the old cookie and is never counted. EHOS knows from the token who it was.
- Bad, because a script at the address of an application can keep it from EHOS's keys for up to a minute at a time, and the application may then refuse a credential signed with a new key.
- Bad, because an attack from many addresses is not bounded. D-229 says the same of its connections, and only protection in front of the server stops such an attack.
- Bad, because one person who attacks from an office keeps new people there from signing in for as long as it lasts.
- Bad, because where something in front of the ingress controller hides the clients' addresses and nobody lists it as exempt, everybody shares one count, and 10 requests a second from anyone keep new people out. INSTALLING.md will say so beside `--ingress-uncapped`.
- Bad, because an application whose sign-in ended can get "try later" for a minute in place of "sign in again", if its address sent 600 refused credentials in that minute.
- Bad, because a pod that reaches the console's port directly can write any address in the PROXY header, and use up that address's share, as it can today for passwords.
- Bad, because the counts are each node's and end with a restart.

### Confirmation

`test/ehos_web/anonymous_limits_test.exs` will show, for each route of the table, 429 with `Retry-After` past its limit, with the CSRF check on for the forms, and that a signed-in person, a good credential and an exempt address are answered at the same time. A test reads the router and fails for a route without authentication that is in no group and not on the list of routes that are not counted. The measurement above is repeated on the built image, and neither a visitor of the log-in page nor one of a page that reads the database waits longer than today.

## Pros and cons of the options

### 1. 429 for requests that prove nobody

- Good, because it refuses nobody who proved who they are.
- Bad, because it does not bound the processor time of a caller who does not listen.

### 2. Bounds on new connections and on requests of one connection too

- Good, because one address would use at most about half a processor for small requests.
- Bad, because a connection is refused before EHOS can know who calls: an application, `ehosctl` or a pipeline at that address gets a TLS error for up to a minute, with no reason and no time to wait.
- Bad, because the bound is not true for large bodies: 120,000 forms of 64 kB a minute would still use every processor.
- Bad, because it adds two numbers for a harm that the measurement does not show.

### 3. The ingress controller ends the console's TLS

- Good, because a refused request does not reach the governance plane.
- Bad, because the ingress controller could then read every session of the console, which D-117 took from it.

### 4. A service in front of the server

- Good, because it alone stops an attack from many addresses.
- Bad, because an installation on a company's own server may have none. It stays a recommendation of INSTALLING.md.

### 5. A bound for all addresses together

- Good, because the processors would be safe from any number of addresses.
- Bad, because a few addresses fill it, and then nobody signs in.

## More information

Decided under [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840), which has the measurements and the red team's report. Revisit when an installation shows a console that answers slowly under the load of one address, or a 429 to people who did nothing wrong.
