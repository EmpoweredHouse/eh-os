---
status: proposed
date: 2026-09-28
decision-makers: []
consulted: [the review of Stage 4's evidence record, the review of Stage 4's closing pull request, a review of what the bindings page lets a row hold]
---

# D-46 · A person's own email and password changes, sign-in links, a disabled person's API call and a refused review of an activation are recorded, and the rows keep no address a person has not been given

Amends [D-39](0039-audit-record-of-platform-decisions.md), which is accepted and is not rewritten.
D-39's table, its two database roles and its way of writing a row stay as they are. This record
adds to its list of what is recorded, and says what those rows hold.

## Context and problem statement

[FM-21](../TESTING.md#authority) says any refusal leaves an audit record. D-39 lists what is
recorded, and Stage 4's evidence record found, in its review, four places where EHOS decides about a
known person and writes no row (`docs/evidence/stage-4.md` on step 9's branch, Deviations, "What
leaves no row"):

1. **A person's own email and password.** `Accounts.update_person_email/2`, which a confirmation
   link reaches from the settings page, refuses an invalid or expired link. Asking for the link
   (`deliver_person_update_email_instructions`) and `Accounts.update_person_password/2` are not
   recorded either, allowed or refused. The sign-in that follows a password change is recorded; the
   change is not.
2. **Sign-in links.** A link asked for at the login page is recorded for nobody, a disabled person
   included, who is refused `{:error, :disabled}`. A link opened in the browser and refused
   (expired, used) leaves no row, while the same link posted to the session is recorded as
   `invalid_link` with no subject. The controller says nothing in an invalid link names anyone,
   but an expired link's token is still kept, and names the person it was sent to.
3. **A disabled person's credential at the API.** `EhosWeb.Plugs.APIAuth` verifies it, looks the
   person up, and answers 401 `unknown_principal` with no row. The same reason covers a subject who
   does not exist. A disabled person's password is recorded; their credential is not.
4. **`Ehos.Applications.review/4`** refuses the preview of a version's changes in an environment
   the viewer does not administer, and `EhosWeb.ApplicationLive` shows a flash. The preview is the
   console's only way to an activation, so an activation tried there leaves no row.

The user decided on 28 September 2026 that Stage 4 closes only once these four are closed. Each
is a new kind of row, and some of their contents are choices another engineer could make
differently: whether a new address is kept, and what a refusal that is not about authority says.

## Decision drivers

1. FM-21, as the evidence record reads it: any refusal of whether a principal may act, decided on
   what EHOS holds (a person's state, a capability, a link EHOS keeps that names a person), leaves
   a row. Authentication refused on a credential's own claims, a missing console session and a
   malformed request are not counted. Whether that reading goes into TESTING.md is the user's to
   say; this record follows it and does not decide it.
2. D-39's fifth driver: nothing that can be avoided is kept, since the record is kept longest.
3. D-39's third: one shape serves every decision. New kinds are new values of `action`, not
   columns.
4. A row answers who, what, about whom, the outcome and why, without the person's current row.

## Considered options

1. **New actions in `Ehos.Audit`'s catalogue, each recorded by the context function that
   decides**, with the rows described below.
2. **The same decisions under existing actions**: a link request and the API's refusal as
   `session.sign_in`, a refused review as `manifest.activate`.
3. **Leave them out, and narrow FM-21's reading** to the actions D-39 listed.

For what the rows keep, five choices were weighed within option 1:

- **the addresses of an email change**, old and new, kept in `details`, or neither;
- **a link request for an address that is nobody's**, recorded without the address, or not
  recorded at all;
- **a review naming a version or environment that does not exist**, looked up before it is
  authorized and answered `not_found` with no row, or authorized first, as a binding is;
- **text a caller sent that names nothing EHOS holds**, such as a role asked for that is not one:
  kept cut to a bound, kept as a digest, or refused before the decision when it is too long;
- **where that text is cut**: at each call site, by the function that puts it in `details`, or
  centrally, by `Ehos.Audit` over every string in a row's `details` before it is inserted, or
  both, with a higher central bound behind the cut at each call site.

## Decision outcome

Chosen: **new actions, recorded where the decision is made** (option 1). The rows keep **no
address**: not the one asked for in an email change, not the new one once changed, and not one
that is nobody's at the login page, which is recorded without it. A review is **authorized before
the ids it names are looked up**.

| Action | Recorded | Actor | Subject | Refused as |
| --- | --- | --- | --- | --- |
| `person.email_change_request` | allowed and refused | the person | the person | `invalid`, with the fields |
| `person.email_change` | allowed and refused | the person | the person | `invalid_link`: not a link, expired, or asked for from an address they no longer have; `invalid` for an address taken since |
| `person.password_change` | allowed and refused | the person | the person | `invalid`, with the fields |
| `session.link_request` | allowed and refused | a person re-authenticating, or nobody | the person whose address it is, or nobody | `disabled`; `unknown_email` for an address that is nobody's, or a field that is missing or not a string |
| `session.sign_in` (as before) | a refused link, opened as well as posted | nobody | the person the link was sent to, while its token is kept | `invalid_link` |
| `api.call` | refused only | the person, `via: api` | the person | `disabled`, with the credential's `jti` and the request's method and path |
| `manifest.review` | refused only | the viewer | nobody | `forbidden`, with the capability, the application and environment, and the version's digest; an environment id that names nothing is kept in `details`, and a version that does not exist has a null digest |

- `Accounts.request_email_change/3`, `update_person_email/2` and `update_person_password/2` take the
  caller's scope and decide with `Audit.decide/4`. `request_login_link/3` looks the address up
  inside its decision and decides the same way. Each mails after its row has committed, as an
  invitation does, and returns `{:error, :not_mailed}` when the relay refuses.
- A link asked for, or an invitation made, while the person is being disabled can commit after the
  disabling has deleted every token they hold. It is refused while they are disabled, as all
  their tokens are, and `Accounts.enable_person/2` deletes every token they hold when it re-enables
  them, so it does not sign them in afterwards. Enabling someone who is not disabled changes
  nothing and is recorded with `already_enabled`, as disabling records `already_disabled`. The
  login page takes no lock on the person's row that a disabling waits for: anyone can reach it,
  and a stream of requests holding one would hold off disabling them. Its token's insert takes
  only the key share of the row's foreign key. A password change and a re-enabling lock the row
  `FOR NO KEY UPDATE`, which does not wait for that share, and a password change that is valid
  is refused `disabled` if they were disabled after the page was loaded; one that is not is
  refused `invalid` first.
- `request_email_change/3`, `request_login_link/3` and `invite_person/3` are the only ways
  `Ehos.Accounts` mails a link.
  `phx.gen.auth`'s `deliver_login_instructions/2` and `deliver_person_update_email_instructions/3`,
  which mailed without a row, are removed, and `PersonNotifier` is not exported from `Ehos`'s
  boundary.
- Either sign-in form can send a field that is missing or not a string. The link form asks for it
  as an address that is nobody's. The password form refuses it as D-39 refuses a wrong password:
  `session.sign_in`, naming the person, as `disabled` or `invalid_credentials`, when the address
  is a string that is someone's, and nobody otherwise. An id that names nothing is kept in a
  row's `details` cut to 64 characters, since a form can send anything as one.
- A form value can also be a string PostgreSQL refuses, in a column, a `jsonb` document and a
  query's parameter alike: one with a NUL, which `%00` in a form or a path and `\u0000` in an
  event's JSON decode to, or with bytes that are not UTF-8, which a path can carry (`%FF`), since
  it is decoded without checking. Such an address is nobody's before anything is looked up, at
  either sign-in form, and such a name in an application's page path names no application. A
  person's changeset refuses it as an address, and an agent's as a name, with a message
  (`Ehos.Text`). A row's `details` keep such a string as the backstop below does, a NUL as
  U+FFFD, so the refusal is still written. An administrator told that no application has such a
  name sees it escaped (`"a\xFFb"`), since the page sends its flash as JSON and HTML.
- Bytes that are not UTF-8 in a posted form are answered 400 by `Plug.Parsers`, and in a console
  form's event they make its decoder raise, both before the page or controller sees the request.
  Neither is recorded, as a request that cannot be parsed is not a decision.
- Text a caller sent, kept in `details` before the decision has found it to name something EHOS
  holds, is cut by `Ehos.Audit.given/1` to 64 code points, so at most 256 bytes; anything that is
  not valid UTF-8 is kept as `inspect/1` shows it, cut the same way, and U+0000, which jsonb
  cannot hold, as U+FFFD. That covers a role asked for in a binding, an agent's name, the path of
  an API request refused `disabled`, and an environment's name and type given to the release
  command. A role is kept whole once the decision has found it to be one, in the platform's
  catalogue or the version in force; one refused before that, `forbidden` included, is cut. The
  name of an agent created is kept whole: at most 80 code points, as an address is at most 160,
  both counted in code points, since one grapheme can hold any number of them.
- The text is cut **at each call site**, by the function that puts it in `details`, not by
  `Ehos.Audit` for every row: only that function knows whether the decision found the text to
  name something EHOS holds. `Ehos.Audit` cuts to that bound only what it builds itself: an id
  that names nothing, kept under `attempted`, and a manifest's reasons.
- Behind that cut, `Ehos.Audit` keeps **every string in a row's `details`**, in its maps and lists
  and a map's keys included, to **1,024 code points**, so at most 4 KiB, before the row is inserted:
  a backstop for a call site that forgot the cut, above anything EHOS bounds. A string longer than
  that, or holding a NUL, or not UTF-8, keeps its first 959 code points, a NUL as U+FFFD, or, when
  those hold bytes that are not UTF-8, what `inspect/1` shows of their first bytes; then `#` and the
  whole string's SHA-256 in hex, all 64 digits, since a caller can search for a collision of fewer.
  A string that already ends in `#` and 64 lowercase hex digits is changed the same way, so no
  string kept whole is what another is kept as. Two strings that differ are therefore kept apart, as
  a map's keys must be, unless their SHA-256 collides. It bounds strings, not how many a list or map
  brings, how deep they nest, a number, or what a struct holds. The user chose it on 29 September
  2026, after the review of this record found that nothing caught a forgotten cut.
- An id the bindings page sends, and one a refusal keeps in a column, is a UUID only in its
  36-character text form, not as the sixteen raw bytes Ecto also takes. A binding's id is kept
  only when it is one; anything else names no binding, is kept nowhere, and is refused
  `not_found`. Elsewhere an id is cast as before; sixteen raw bytes name there only the row whose
  id they encode. A row keeps an id in a column as text, and one that names nothing, raw bytes
  included, in `details` as `inspect/1` shows it, cut.
- Each reason a manifest was refused is cut to 256 code points, since a reason can quote the
  document, and a row keeps at most 20 of them, as before, so at most about 20 KiB. A reason's
  placeholder is filled only from its own validation, never looked up from what the document
  wrote.
- The console's socket refuses a frame, and a message across frames, beyond 256 KiB over its
  websocket: what it sends there is an event or a 64 kB chunk of an upload. Its long-poll
  fallback, which a browser uses when the websocket fails, reads a request of up to 8 MB, which
  Phoenix offers no option to bound, as `Plug.Parsers` does for any form. A row stays bounded
  either way, by the cuts above.
- A refused magic link is recorded by `EhosWeb.PersonAuth.refused_link/1`, which both the
  confirmation page's mount and the session controller call. A refused link redirects from the
  page's first mount, so a link opened once is one row.
- `APIAuth` answers a disabled person `disabled`, with a row, and a subject who does not exist
  `unknown_principal`, with none: EHOS signed no credential for a principal it does not hold, so
  such a credential is refused on its claims.
- A review allowed changes nothing and is not recorded, as a page opened is not; the activation it
  leads to is recorded as before. `Applications.review/4` authorizes in the environment the id
  names before looking up the version and environment, as `RoleBindings.bind/4` authorizes before
  its scope is looked up: someone not allowed there is refused, and recorded, whether or not the
  ids name anything, or are missing, or are not strings. Only someone allowed is told `not_found`,
  which is not recorded. An id that is not a UUID names no environment and is authorized as the
  whole application is.

### Consequences

- Good, because FM-21's four gaps close with a test each, tagged `FM-21`, seen to fail without the
  change.
- Good, because the catalogue says what the record holds, and D-39's test fails on an action that
  is recorded but not declared, or declared and never recorded.
- Good, because an expired link now names the person it was sent to, opened or posted. Someone
  trying old links is visible against the person, not only as a count.
- Good, because no link, invitation or session made before a person is re-enabled signs them in
  afterwards, those that raced the disabling included. The exception is one whose transaction,
  or the request that makes it, stayed open across both the disabling and the re-enabling,
  which nothing serializes.
- Bad, because a credential for EHOS's API issued before the disabling is accepted again if the
  person is re-enabled within its ten minutes (D-33). Enabling revokes only what EHOS keeps, and
  it keeps no credential.
- Good, because a refused review does not tell the viewer whether an id names an environment,
  which the application's page shows them only where they may review.
- Bad, because the record cannot say which address a person had at a time. Mitigated in part: an
  invitation's row keeps the address invited, and `subject_id` joins every later row to the
  person.
- Bad, because anyone who can reach the console can add rows, as D-39 accepted for refused
  passwords: a `session.link_request` for each address asked for, and a `session.sign_in` for
  each `GET /people/log-in/<anything>`, the cheapest of them, which needs no form or session.
  Whoever holds a disabled person's credential can add an `api.call` row per call until it
  expires, ten minutes after it was issued. Mitigated as D-39 is: nothing the caller typed is
  kept, an address that is nobody's included. Rate limiting is still not built, and it is what
  would bound these.
- Good, because no row written where this record cuts holds more of what a caller sent than an
  id would take, 20 cut reasons for a manifest, or, once allowed, an agent's name or an address of
  at most 80 and 160 code points, whoever sends it, a holder of `ehos.role_binding.manage`
  included. A websocket frame cannot carry more than 256 KiB of it to the decision, nor a
  long-poll request more than 8 MB.
- Good, because what a row keeps of a caller's text can no longer stop the row being written: a
  NUL in it, a placeholder in a manifest or a name of one long grapheme made the insert or the
  decision raise.
- Bad, because a NUL can still stop a refusal from being recorded before the row is reached:
  PostgreSQL refuses it in any text it is sent, so wherever one reaches a query before the row is
  written, it raises. An agent's name, an address invited, asked for in an email change or given
  at sign-in, and an application's name in a page's path are refused or name nothing first
  (`Ehos.Text`); a field added later must be guarded the same way.
- Bad, because a row cannot say all of a long role or name that was refused, or tell two that
  differ only after the 64th code point: a role longer than that refused as `forbidden`, or an
  agent's name refused as a duplicate. Mitigated by keeping whole what the decision found EHOS
  holds, which is what an audit asks about. A role that is not one grants nothing.
- Good, because a call site that puts a caller's text in `details` and forgets `Audit.given/1`
  keeps at most 1,024 code points of each string, and a NUL or bytes that are not UTF-8 in it
  no longer stop the row being written.
- Bad, because such a call site still keeps up to 1,024 code points a string rather than 64, and
  as many strings, or keys, as a caller's list or map brings, and nothing in `Ehos.Audit`
  notices. One that keeps a caller's structure whole can still stop the row being written:
  PostgreSQL refuses jsonb nested deeper than it parses, or a number longer than it holds. How
  many is bounded only by what a request may carry: 256 KiB an event over the console's
  websocket, but 8 MB over its long-poll fallback, which a client may use directly; a form's body
  8 MB sent as multipart or JSON and 1 MB urlencoded, `Plug.Parsers`' defaults; and the API's one
  body, a manifest, 1 MiB, read by `RawBody` (D-38). EHOS sets no bound on the release command's
  arguments, only the operating system does, and whoever runs it already holds the pod. The
  record's page shows its newest 200 rows with their `details` whole, so rows that anyone can
  add, such as the login page's, would then make it heavy for whoever reads it. The tests keep
  each cut that is made from being removed; no check in the code finds one that was never
  made.
- Neutral: a string EHOS holds that is longer than 1,024 code points is cut too. None is since
  D-48 bounds a manifest's names to 127 characters, but a version stored before it can hold a
  longer role or capability name. Such a name, activated, is kept cut, with its digest, in its
  activation's diff and a credential's capabilities, so two that differ only past the bound are
  still told apart; D-48 refuses binding it.
- Bad, because the long-poll fallback still reads up to 8 MB a request. Dropping it would leave a
  browser whose websocket is blocked without a console; bounding it needs Phoenix to offer a
  limit.
- Bad, for a manifest refused for a field whose name is long: its reason is cut, and names the
  field only as far as it goes. The person who submitted it is told every reason in full.
- Bad, because `api.call` and `manifest.review` are refused-only, as `page.open` is, so the record
  does not count the calls and reviews allowed. The decision each leads to is recorded.
- Bad, for an API client: a disabled person's credential is now refused as `disabled`, not
  `unknown_principal`. The status stays 401. The credential proves who holds it, so the reason
  tells them nothing about anyone else. Named in the CHANGELOG.
- Neutral: an allowed `session.link_request` or `person.email_change_request` records the
  decision, not the delivery. When the relay refuses, the row stays, the caller gets
  `{:error, :not_mailed}` and the notifier logs why, as for an invitation.
- Neutral: the login page mails only an address that is someone's, and waits for the relay, so its
  response time can still show that an address is registered. That was so before this record and
  is not changed by it; mailing outside the request would close it.
- Neutral: naming the person behind an expired link relies on its token being kept. Nothing
  prunes expired tokens today; if something does, such a link names nobody, as a used one does.
- Neutral: an email or password change refused because the person must sign in again (sudo
  mode, twenty minutes after they last did) is not recorded. It is a check on EHOS's own session,
  which FM-21's reading leaves out.
- Neutral: a request refused because the installation sends no mail is not recorded. It says
  nothing about the person and is answered before anything is decided.
- Neutral: a link asked for while the person is being disabled can be recorded as allowed and
  mailed, as if it had come just before. The link does not work.
- Neutral: re-enabling a person ends anything they held when they were disabled, which is nothing
  that worked.
- Neutral: a review someone may not make leaves a row for each attempt, ids that name nothing
  included, as a binding's does. They can reach the page only inside an application where they
  may review somewhere.
- Neutral: a password sign-in whose password was checked before a password change, and whose
  session is made after it commits, outlives the change, as it did in the code `phx.gen.auth`
  generated: a session's query checks only that its person is not disabled.
- Neutral: a console session refused on the person's state, in a race with disabling them, is not
  recorded. Disabling deletes every token in the transaction that disables, so only a session
  created in the same moment reaches the check, which the session's query makes: it is refused as
  a missing session is.

### Confirmation

- [FM-21](../TESTING.md#authority):
  - `test/ehos_web/live/person_live/own_account_audit_test.exs`: an email change asked for and
    refused, confirmed and refused (not a link, expired), and a password changed and refused;
  - `test/ehos_web/controllers/sign_in_audit_test.exs`: a link asked for by a person, a disabled
    person and an address that is nobody's, or with no address or one that is not a string; a used
    link opened; an expired link opened and posted; a posted link that is not Base64; a password
    sign-in with a field missing or not a string, naming a disabled person whose address it is;
    a link asked for, and a password sign-in, with an address holding a NUL;
  - `test/ehos/unstorable_text_test.exs`: an agent's name, an invitation, an address change, a
    sign-in link and a role binding's refused role, each with a NUL or bytes that are not UTF-8,
    are refused and recorded;
  - `test/ehos_web/live/application_live_test.exs`: an application's page whose name holds a NUL,
    or bytes that are not UTF-8;
  - `test/ehos_web/live/people_live_test.exs` and `test/ehos_web/live/my_roles_live_test.exs`
    ([D-39](0039-audit-record-of-platform-decisions.md)): an invitation, and an agent, whose
    address or name an event sends as something other than a string, or not at all;
  - `test/ehos/accounts/link_request_race_test.exs`: a link asked for while the person is being
    disabled, or just before, is refused while they are disabled and after they are re-enabled;
  - `test/ehos/accounts_test.exs`: `Ehos.Accounts` exports none of the generated `deliver_`
    functions;
  - `test/ehos_web/controllers/manifest_controller_test.exs`: a disabled person's credential;
  - `test/ehos_web/live/application_live_test.exs`: a review in an environment the viewer does not
    administer, also naming a version or environment that does not exist, or with no ids.
- `test/ehos_web/controllers/manifest_controller_test.exs`: a credential for a subject who does
  not exist is refused `unknown_principal`, with no row.
- D-39's catalogue test: every action in the catalogue is recorded somewhere in the code.
- [D-39](0039-audit-record-of-platform-decisions.md), what a caller sent:
  `test/ehos/audit_test.exs` ("what a caller sent"), for a role cut and a role kept whole, a
  binding's id and a principal's in raw bytes, a NUL, an agent's name and an address of one long
  grapheme, a manifest's reasons and placeholder, the release command's environment, and the
  backstop, for every string, key, NUL and byte that is not UTF-8 a call site kept whole, two
  keys alike past the bound included, allowed and refused;
  `test/ehos_web/live/bindings_live_test.exs`, for a crafted unbind id and role of 100,000
  characters; `test/ehos_web/live/my_roles_live_test.exs`, for a crafted agent's name of 100,000
  characters; `test/ehos_web/controllers/manifest_controller_test.exs`, for a request path of
  10,000 slashes; and `test/ehos_web/endpoint_test.exs`, for the socket's limits.

## Pros and cons of the options

### New actions, recorded where the decision is made

- Good, because each row says what was asked, and a reader of `/audit` does not have to tell a
  request for a link from a sign-in by its `details`.
- Good, because the functions that decide record, as every other decision does.
- Bad, because the catalogue grows by six, and each needs its test.

### The same decisions under existing actions

- Good, because the catalogue stays as it is.
- Bad, because a link asked for is not a sign-in: nobody signs in, and a count of refused sign-ins
  would include every mistyped address at the login page.
- Bad, because a refused review is not a refused activation: nothing was activated or asked to be.
  Recording one as the other makes the record say what did not happen.
- Bad, because a call to the API is not a sign-in either: there is no session.

### Leave them out, and narrow FM-21's reading

- Good, because nothing changes.
- Bad, because each is a decision on what EHOS holds about a known person: their state, their own
  link, their binding. FM-21 is about exactly that. The user decided the stage does not close with
  them open.

### An email change's addresses kept

- Good, because the record would say which address a person had, and when.
- Bad, because an address asked for is not yet the person's: it can be anything they typed, and it
  would be kept longest of all. D-39's fifth driver says what can be avoided is not.

### A link request for an unknown address not recorded

- Good, because nobody at the login page could add rows by asking.
- Bad, because a refused password for an unknown address is recorded (D-39), and the two ways of
  signing in would then leave different records for the same attempt.

### What a caller sent, cut to a bound

- Good, because a row is bounded without refusing anything a decision would otherwise have
  refused for its own reason, and the reason stays the one the caller was given.
- Good, because it is the rule `Audit.refused/4` already applied to an id in a column.
- Bad, because what is cut off is lost.

### What a caller sent, kept as a digest

- Good, because two long values that differ anywhere can be told apart.
- Bad, because a reader cannot read a digest, and no one needs to match one: nothing it names
  exists.

### What a caller sent, cut at each call site

- Good, because the function that decides knows which of its details a caller sent and which the
  decision found EHOS holds, and can keep the second whole: a role once found, an agent's name
  once created.
- Good, because what a context function gives `Ehos.Audit` to keep is kept as given, so the
  function says what its row holds.
- Bad, because every call site that keeps a caller's text has to remember the cut, and a test
  that proves it.

### What a caller sent, cut centrally by `Ehos.Audit`

- Good, because no call site can forget it: every string in every row's `details` is bounded,
  including those added later.
- Bad, because `Ehos.Audit` cannot tell a caller's text from what EHOS holds, so one bound must
  suit both. Cut to 64 code points, it would cut what an audit asks about: a manifest's digest
  (71 characters, `sha256:` and 64 hex digits), a credential's audience, an agent's name (up to
  80), an address invited (up to 160), and an activation's diff of roles. A bound high enough to
  keep all of those whole, such as 1,024 code points, cuts none of them, but lets a caller's text
  keep that much wherever `Audit.given/1` is not called.
- Good, as a backstop behind the cut at each call site, which is how it is chosen: it bounds a
  call site that forgot the cut to about 4 KiB a string, instead of what a request may carry,
  though not how many strings or keys a caller's list or map brings, nor a number.

### What a caller sent, refused before the decision when it is too long

- Good, because nothing long reaches the decision at all.
- Bad, because every context function would need a limit per field, and a new one could forget
  it. The row would then say `too_long` where the decision would have said `unknown_role`.

### A review naming nothing looked up first

- Good, because the record holds no row about a version or environment that does not exist.
- Bad, because someone not allowed learns from `not_found` against `forbidden` whether an id names
  an environment.
- Bad, because it would be the one decision in the console that looks up before it authorizes.
  A binding authorizes first, and `Audit.refused/4` keeps a scope that names nothing in the row's
  `details`. A page about an application that does not exist says so only to someone who could
  see every application, and refuses anyone else as `page.open` (`EhosWeb.Authorize`).

## More information

- D-39's "What is recorded" is extended by the table above; its other lists are unchanged.
- Revisit if an audit asks which address a person had at a time, which would need the addresses
  kept, or if the login page's rows need rate limiting.
