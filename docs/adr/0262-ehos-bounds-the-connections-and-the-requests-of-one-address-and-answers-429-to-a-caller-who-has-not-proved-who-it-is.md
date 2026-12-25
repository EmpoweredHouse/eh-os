---
status: proposed
date: 2026-12-25
decision-makers: []
consulted: []
---

# D-262 · EHOS bounds the connections and the requests of one address, and answers 429 to a caller who has not proved who it is

## In short

Anyone on the internet can open the public pages of EHOS, such as the log-in page, as often as they want. One computer can then use all the processor time of the server, and every application on that server becomes slow. With this decision, EHOS counts what each address does. An address that opens too many pages without a sign-in gets the answer "too many requests", with the time to wait. An address that opens too many connections is refused for the rest of the minute. A person who signed in is not counted for the pages. The limits leave room for an office behind one address: about 60 people can sign in there in the same minute.

## Context and problem statement

The penetration test of December 2026 found public routes with no limit (L2) and a load test that got connection resets and never a 429. [D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md) bounds how many connections an address holds open, 64, and not how fast it opens them or what it sends on them. [D-261](0261-only-a-signed-in-person-opens-a-live-connection-to-the-console-and-the-pages-before-a-sign-in-are-plain-forms.md) closed the way to stop the console by its memory. What is left is the processor.

Measured on the governance image with 2 processors and 512Mi, over TLS on the console's own listener ([#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840)):

| What a caller without an account does | Cost to the governance plane | The most one client reached |
| --- | --- | --- |
| Opens a TLS connection (RSA 2048) and closes it | 1.0 ms | 1,900 a second, 1.9 processors |
| Opens a connection for each log-in page | 1.3 ms | 1,500 a second, 1.9 processors |
| Asks for the log-in page on 10 open connections | 0.24 ms | 7,300 a second, 1.7 processors |
| A mailed link that does not exist | 0.44 ms, and 0.26 ms of the database | not measured over TLS |
| Every other public route, a static file or an unknown path | 0.04 to 0.22 ms | not measured over TLS |
| A wrong password | about 180 ms | 30 in 15 minutes for one address, by the limit of today |

No page is expensive, a wrong password excepted, and that has its limit. The cost is the number: 10 connections are enough to use the server, which the applications and the database share. A refusal costs nearly as much as a page, so an answer of 429 alone tells a caller to stop, but does not stop one that does not listen.

The ingress controller cannot count requests. The console's TLS passes through it ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)), so it sees connections and their addresses, and never a path. It gives the governance plane the client's address in a PROXY header.

## Decision drivers

- One address cannot use more than a small part of the server's processor time through the console's address.
- People behind one address keep working, and a person who signed in is not refused a page because of others at that address who did not.
- A caller past a limit learns it, and when to try again.
- A credential that is good is never refused by a limit for callers without one: an application renews its people's sign-ins from one address.
- No new component, and the same limits on every cluster EHOS installs into.

## Considered options

1. EHOS counts in the governance plane, at three places: new connections of an address before the TLS handshake, requests on one connection, and requests of an address that prove nobody.
2. Only the third: 429 on each public route.
3. The ingress controller ends the console's TLS again and counts requests with its `rateLimit` middleware.
4. A service in front of the server (a cloud provider's or a CDN's) counts.
5. One bound for all addresses together, as well as for each.

## Decision outcome

Chosen option: **1**, because it is the one that bounds the processor time of one address whatever it sends, and still tells an ordinary caller to wait. All counts are those of `Ehos.RateLimit`: fixed windows of a minute, in the memory of the node, constants in the code that applies them. An address is counted as `EhosWeb.TLSTransport` counts it today: an IPv6 one by its /64.

- **New connections: 1,200 a minute for each address.** `EhosWeb.TLSTransport` counts them after the PROXY header and before the handshake. One more is closed there, for the price of an accepted connection and not of a handshake. 1,200 connections cost about 2% of one processor.
- **Requests on one connection: 100.** The console's HTTPS listener then closes it (`max_requests` of Bandit), with `connection: close` on the last answer, and a browser opens another without a word. Together with the first bound, one address sends at most 120,000 requests a minute, whatever the path: at 0.24 ms, half of one processor at the worst. A WebSocket is one request.
- **Requests that prove nobody: 429 with `Retry-After`, and the connection closed.** Each address has a count of its own in each group, so a script with an old credential does not keep a person from the log-in page:

| Group | What counts | A minute |
| --- | --- | --- |
| Pages | A request in the browser's pipeline with no signed-in person: the log-in page and its forms, a mailed link, the password reset, the second factor, `/oauth/authorize` and `/oauth/end_session`, GitHub's callback, and a console page asked for without a sign-in | 600 |
| Mail | A form that asks EHOS to mail a link: `POST /people/log-in/link`, `POST /people/reset-password`; it counts under Pages too | 30 |
| Documents | `/.well-known/*`, `/schemas/*` and `POST /oauth/revoke`, each request | 600 |
| Refused credentials | A 401 of the API, and a refusal of `/oauth/token` and `/oauth/userinfo` | 600 |

- **Refused credentials are counted when they are refused**, so a good one is decided as before, whatever others at its address did. Past the limit the refusal is 429 in place of its own answer.
- **Static files and unknown paths get no 429.** They cost less than the refusal would, and the first two bounds hold for them.
- **The refusal** is a page for a browser, `too_many_calls` for the API and the documents ([refusals.md](../refusals.md)), and `slow_down` in OAuth's JSON for the token endpoint, as its limits answer today.
- **Where EHOS does not know the client's address**, because TLS ends at a proxy in front, none of the counts by address applies, as for the limit of passwords today. That proxy must count. [INSTALLING.md](../INSTALLING.md) will say so.
- **What stays.** The limits for a password, for GitHub's callback and for each client's tokens are lower or count something else, and hold before or beside these.

**An office behind one address.** A person who signs in asks for about 10 pages, so 600 a minute is about 60 people in the same minute; after that, they are not counted. D-229 holds 64 connections of one address, about 30 people with the console open, and its `--ingress-uncapped` is for a larger office. These limits leave room for that office too: 1,200 new connections a minute are 20 a second.

### Consequences

- Good, because one address uses at most about half a processor through the console's address, where today it uses all of them.
- Good, because an ordinary caller past a limit gets 429 and the time to wait, not a reset.
- Good, because a signed-in person and a good credential are never answered 429 by these limits.
- Good, because it works on every installation where EHOS ends the console's TLS, with nothing to configure.
- Bad, because an attack from many addresses still uses the server: at these bounds, about 4 addresses fill 2 processors. D-229 says the same of its connections, and only protection in front of the server stops such an attack.
- Bad, because one person who attacks from an office keeps new people there from signing in for as long as it lasts, and can use up the office's new connections, also for people who signed in. D-229's 64 connections already allow this.
- Bad, because where something in front of the ingress controller hides the client's address, everybody shares one count: 1,200 new connections and 600 pages without a sign-in a minute for the whole installation.
- Bad, because a pod that reaches the console's port directly can write any address in the PROXY header, and use up that address's share, as it can today for passwords.
- Bad, because a client that ignores `connection: close` sees an error once in 100 requests and must send again.
- Bad, because the counts are each node's and end with a restart.
- Neutral: the limits for passwords do not change. Guesses from many addresses stay bounded by the 10 for each email address, and the answer to them is the second factor.

### Confirmation

`test/ehos_web/anonymous_limits_test.exs` will show 429 with `Retry-After` past the limit for each route of the table, and that a signed-in person and a good credential are answered at the same address. A test reads the router and fails for a public route that is in no group. Tests of the listener will show a connection past 1,200 closed before the handshake, and a connection closed after 100 requests. The measurement of the table is repeated on the built image: one address, on 64 connections, uses less than 0.6 of a processor on each kind of request.

## Pros and cons of the options

### 1. EHOS counts connections, requests on a connection, and requests that prove nobody

- Good, because the first two hold for every path, also one added tomorrow.
- Bad, because it is three numbers and four groups to keep right.

### 2. Only 429 on each public route

- Good, because it is what the report asks for, and the smallest change.
- Bad, because a refusal costs about as much as the page: an attacker who ignores 429 uses the same processor time as today.

### 3. The ingress controller ends the console's TLS

- Good, because a refused request does not reach the governance plane.
- Bad, because the ingress controller could then read every session of the console, which D-117 took from it.

### 4. A service in front of the server

- Good, because it alone stops an attack from many addresses.
- Bad, because an installation on a company's own server may have none. It stays a recommendation of INSTALLING.md, beside these limits.

### 5. A bound for all addresses together

- Good, because the server's processor would be safe from any number of addresses.
- Bad, because a few addresses fill it, and then nobody signs in: the attacker gets the outage for less.

## More information

Decided under [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840), which has the measurements and the red team's report. Revisit when a page gets more expensive than a few milliseconds, when the governance plane runs on more than one node, or when an installation shows a 429 to people who did nothing wrong.
