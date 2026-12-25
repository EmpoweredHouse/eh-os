---
status: accepted
date: 2026-12-25
decision-makers: [Emil]
consulted: []
---

# D-261 · Only a signed-in person opens a live connection to the console, and the pages before a sign-in are plain forms

## In short

The console keeps a connection open to each browser, so that a page changes without a reload. Today anyone on the internet can open such a connection, also a person without an account. Each connection uses memory of the server. With 64 connections and one message on each, one attacker stops the console, and everybody waits for its restart. With this decision, EHOS opens such a connection only for a person who signed in. The pages before a sign-in become ordinary forms: sign-in, the code from a phone, a new password and an invitation. An attacker without an account then cannot use this way. An office behind one address sees no new limit.

## Context and problem statement

Nearly every page of the console is a LiveView, the pages before a sign-in included, so `EhosWeb.Endpoint` opens the LiveView socket for anyone. A socket is a process that lives after the request, over the WebSocket or over the long-poll fallback that [D-46](0046-audit-records-own-account-links-and-api-refusals.md) keeps. The governance container has a memory limit of 512Mi.

[#2799](https://github.com/EmpoweredHouse/eh-os/issues/2799) bounded one long-poll request at 512 KiB, and [#2808](https://github.com/EmpoweredHouse/eh-os/issues/2808) found that many sessions under that bound still stop the console. The [measurement on that issue](https://github.com/EmpoweredHouse/eh-os/issues/2808#issuecomment-7973009146), on the governance image at 512Mi, found four ways to the same result for a caller without an account:

- **the size of a message**: 64 WebSocket connections, which is the share [D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md) gives one address, with one message of 200 kB on each;
- **the number of sessions**: about 30,000 long-poll sessions with one message of 100 bytes, opened in 5 seconds over 100 connections; `GET /live/longpoll` alone, over 32 connections, did it in less than 3 seconds;
- **the number of pages on one connection**: 60 log-in pages joined on each of 64 connections;
- **an event sent to a joined page**: one form event of 200 kB on each of 64 connections.

Five pages use the socket before a sign-in: the log-in page, the question for a second factor ([D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)), the page of a mailed link, "Forgot your password?", and the re-authentication page, which shares the log-in page's module. None of them shows anything that changes by itself. Four of them ask the browser for a passkey, and get its challenge over the socket. The forms that sign a person in already post to `EhosWeb.PersonSessionController`, which decides again whatever the page checked. The two forms that ask for a mailed link are handled in the LiveView alone.

## Decision drivers

- A caller without an account cannot stop the console through the socket, from one address or from many.
- People in an office behind one address keep working, and an attack does not keep a person from signing in.
- A person whose WebSocket is blocked keeps the console, as D-46 decides.
- As few numbers as possible that somebody must choose, measure again and defend.
- An open page whose session ends still goes to the log-in page.

## Considered options

1. No socket without a sign-in; the pages before it are ordinary pages with forms.
2. Limits for a socket without a sign-in: the size of its messages, its pages, and its number for each address and in all.
3. The same limits for every socket, whoever opens it.
4. A limit on the number of long-poll sessions alone, as #2808 proposed.
5. More memory for the governance container.
6. No socket without a sign-in, as option 1, but the five pages stay LiveViews that are drawn once and never connect.

## Decision outcome

Chosen option: **1**, because it closes all four ways at once, adds no limit that an office or an attack can fill, and needs no number. Option 6 does the same on the server, but breaks the pages' own controls.

- **The socket.** `EhosWeb.LiveSocket` replaces `Phoenix.LiveView.Socket` at `/live`. Its `connect/3` accepts a connection only when the console's session cookie, checked with its CSRF token as Phoenix does, holds the token of a session that is live in the database. Any other is refused. A WebSocket gets HTTP 403 before the upgrade. A long-poll request gets Phoenix's own refusal, HTTP 200 with `{"status":403}` in the body, and no session is kept. The cookie is signed, so a caller who never signed in causes no query. A failure of the database raises, and is not a refusal.
- **The pages.** The five pages become actions of controllers, drawn by the server with the same layout, words, addresses and element ids, but for one: "Continue without a password" of an invitation is a second button of the form, not a form. A form is posted. If the rules of a new password refuse it, the answer to the post is the page again, with status 422 and the reason beside the field. No password is put in the session or in a flash message.
- **The passkeys.** The browser asks for the challenge with a post of its own, `POST /people/passkey-options`, under the same CSRF check. The answer holds the options and a signed token, as the socket's did, and the server keeps nothing until a passkey answers. For the second factor, the person is the one that the browser's session or the mailed link names, and an unknown one gets 404.
- **One post for each form.** A plain form has no guard against a double click, and a mailed link works once: the second post would say that the link is refused, although the first one signed the person in. A few lines of the console's JavaScript disable the buttons of these forms once a form is posted.
- **The mailed links.** The two forms that ask for a mailed link post to routes of their own, and answer the same for every address and at the same speed, through `EhosWeb.LinkRequests`, as [D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md) requires.
- **An open page whose session ended.** At a sign-out the server closes the WebSocket normally, and LiveView then loads the page again by itself, which leads to the log-in page; this does not change. A page on long-poll, or one whose connection was lost while the session ended (a computer that slept, a restart of the server), connects again and is now refused. LiveView has no answer to that refusal and would try for ever. The console's JavaScript sees the 403 that long-poll reports, to which a refused WebSocket falls back, and loads the page again: at most 2 times in a row in one tab, until a connection succeeds. An installation whose address is configured wrongly, which gets the same 403, then does not reload without end.
- **Development.** The live routes under `/dev` ask for a sign-in.
- **What stays.** The bounds on a message, on a long-poll request and on a decode hold for a signed-in person's socket.

### Consequences

- Good, because the socket holds no memory for a caller without an account, from any number of addresses.
- Good, because no limit is shared by an office, and an attack on the socket cannot fill a place that a person needs to sign in.
- Good, because a person can sign in when the browser blocks the socket.
- Good, because the round trip that only triggered a form's post goes away, with the four LiveViews that made it. `EhosWeb.LogInController`, `SecondFactorController`, `MailedLinkController` and `PasswordResetController` draw the pages in their place.
- Bad, because a person who sets a first password learns that it is too short, or that the two differ, after they post the form, not while they type.
- Bad, because anyone with an account can still stop the console with their own sockets, as before, a person invited through one application included. The audit record keeps their sign-in, so this is not anonymous. A bound for each signed-in person is a follow-up: it needs a number, and a measurement of the pages people keep open.
- Bad, because the sign-in is checked when the socket opens. A sign-out closes the socket, but a session that ends by its age only tells the page to leave, so a hostile client that once signed in keeps the socket it holds until it closes. It is the same person as in the line above.
- Bad, because each connection of a signed-in browser costs one more query, by the unique index of the session's token.
- Bad, because a new page before a sign-in cannot be a LiveView: it would be drawn and never connect. A test names every live route that a visitor can open.
- Bad, because a page opened before the upgrade runs the earlier JavaScript. A log-in page left open across the upgrade does nothing when its form is sent, until the person loads it again by hand. The changelog says so. It happens once.
- Bad, because Phoenix opens the long-poll sessions of a node one after another, and each now waits for the query above. If the database is slow, people on long-poll wait for each other.
- Bad, because without JavaScript the links that sign out or cancel a terminal's sign-in still do not work; the forms do.
- Neutral: the ordinary requests of a caller without an account still have a cost, which the next record of [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840) bounds. It includes the 32 places of `EhosWeb.LinkRequests`: a caller who fills them keeps other people from a mailed link, today as after this decision.

### Confirmation

- `test/ehos_web/live_socket_test.exs`: over a WebSocket and over long-poll, a connection is refused with no cookie, with a cookie that holds no sign-in, with only the mark of a password that waits for its second factor, with a session that ended, with the session of a disabled person, and with no CSRF token. Long-poll is read by the `status` in the body, and by the count of its sessions, which stays the same. A signed-in connection is accepted, and a sign-out closes it, on both transports.
- The same file: the list of the endpoint's sockets is exactly `/live` with `EhosWeb.LiveSocket`, and no `live` route is open to a visitor.
- The tests of the pages: a refused password comes back as 422 with its reason, and no password is in the session; the two link routes answer the same for a known and an unknown address.
- The attacks of #2808's table, repeated on the governance image at 512Mi: no restart, and memory near its idle value. This is one measurement, on the issue.
- In a browser, also on the issue: the five pages; two clicks on the button of a mailed link; and, on each transport, a page whose connection is lost, whose session ends, and whose connection returns, which goes to the log-in page, and does not when the JavaScript is taken out.

## Pros and cons of the options

### 1. No socket without a sign-in

- Good, because all four ways need a socket.
- Good, because it uses what Phoenix documents: a socket's `connect/3` refuses.
- Bad, because five pages and their tests are rewritten.

### 2. Limits for a socket without a sign-in

For example, messages of 16 kB, 2 pages for each connection, 32 connections for each address and 128 in all.

- Good, because the pages stay as they are.
- Bad, because it is four numbers, and 280 connections with 16 kB on each already take the plane from 80 to 242 MiB.
- Bad, because an attack from 4 addresses fills the 128 places, and then nobody can sign in, though the people signed in keep working.
- Bad, because where a proxy hides the client's address, every visitor shares one address's places.

### 3. The same limits for every socket

- Good, because it needs no knowledge of who connects, and bounds a signed-in person too.
- Bad, because an office of more than about 30 people behind one address loses the console.
- Bad, because the console's own forms send up to 290 kB in one message, which a bound that protects 512Mi against 280 connections would refuse.

### 4. A limit on the number of long-poll sessions alone

- Good, because it is the smallest change.
- Bad, because the WebSocket needs no session that outlives its connection: 64 connections stop the console without long-poll.

### 5. More memory for the governance container

- Good, because it changes one value.
- Bad, because the attacker sends more. One address with 64 connections would need about four times the traffic, and it sent 12.8 MB.

### 6. No socket without a sign-in, with the five pages as LiveViews that never connect

- Good, because the pages' modules and most of their tests stay.
- Bad, because the browser must then not start LiveView's client on these pages, or it tries to connect for ever. Without the client the theme switch of the top bar and the button that closes a message do nothing. On a controller's page the client runs them and opens no socket.
- Bad, because a refused password needs an answer to a post, which a LiveView cannot give, so the largest of the pages needs a controller in any case.
- Bad, because it leaves modules that look live and are not, and the next change to one of them would add an event that nothing receives.

## More information

Decided under [#2808](https://github.com/EmpoweredHouse/eh-os/issues/2808), of [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840), phase 6 of [the plan of the penetration test](../plans/penetration-test-december-2026.md). The user chose option 1 on 23 December 2026, from options 1, 2, 3 and 5, with the measurements, and accepted this record on 25 December 2026. The discussion on the issues before that day calls it D-259, a number that another record took first.

The red team ran one round on this record and found no way left for a caller without an account through the socket. [Its report](https://github.com/EmpoweredHouse/eh-os/issues/2808#issuecomment-8059408507) is on the issue. It changed what the record says about open pages, added the guard against two posts and option 6, and made the confirmation stricter.

Revisit when a page before a sign-in must change by itself, or when a second endpoint of EHOS opens a socket for visitors.
