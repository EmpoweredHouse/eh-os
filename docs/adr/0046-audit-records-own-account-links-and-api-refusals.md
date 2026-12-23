---
status: accepted
date: 2026-09-28
decision-makers: [Emil]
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
  kept cut to a bound where the call site puts it in `details`, cut centrally by `Ehos.Audit`, or
  both.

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
- Text PostgreSQL cannot hold, a NUL or bytes that are not UTF-8, is refused where a request
  enters, before any of this runs ([D-49](0049-unstorable-text-is-refused-where-a-request-enters.md)),
  and is not recorded, as a request `Plug.Parsers` cannot parse is not a decision.
- **What a caller sent is kept only as far as an id would go.** Text that names nothing EHOS
  holds, such as a role asked for that is not one, a refused agent's name, the path of an API
  request refused `disabled` or an environment the release command refused, is cut to 64 code
  points by `Ehos.Audit.given/1`, at the call site that puts it in `details`: only that function
  knows whether the decision found the text to name something. What the decision found is kept
  whole: a role in the catalogue or the version in force, an agent's name once created. An id is a
  UUID only in its 36-character text form. Each reason a manifest was refused is cut to 256 code
  points, and a row keeps at most 20.
- **Behind that cut, `Ehos.Audit` bounds every string in a row's `details`**, keys included, to
  1,024 code points, above anything EHOS holds, and keeps it writable: a NUL as U+FFFD, bytes that
  are not UTF-8 as `inspect/1` shows them. A string it changes ends in its SHA-256, so two that
  differ are still told apart; `Ehos.Audit`'s moduledoc says how. The user chose this backstop on
  29 September 2026, after a review found that nothing caught a forgotten cut.
- The console's websocket refuses a frame, or a message across frames, beyond 256 KiB. Its
  long-poll fallback reads up to 8 MB a request, which Phoenix offers no option to bound.
  *Amended on 11 December 2026 ([#2306](https://github.com/EmpoweredHouse/eh-os/issues/2306)):*
  the socket decodes a message of more than 250,000 bytes with a heap of at most 32 MB, and closes
  when the decode needs more.
  *Amended on 22 December 2026 ([#2799](https://github.com/EmpoweredHouse/eh-os/issues/2799)):*
  EHOS answers a long-poll request past 512 KiB, or one that does not say its length, 413 before it
  reads the body, by wrapping the endpoint. The bound is two of the WebSocket's largest messages,
  because the browser joins the messages that a page sends at once into one request.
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
- Good, because a row keeps no more of a caller's text than an id would take, 20 cut reasons for a
  manifest, or what the decision found EHOS holds, and nothing a row keeps can stop it being
  written. Text that reaches a query before the row still can: that is kept out where it enters
  (D-49).
- Bad, because a row cannot say all of a long value that was refused, nor tell apart two that
  differ only past the 64th code point. Mitigated by keeping whole what EHOS holds, which is what
  an audit asks about; the person refused was told every reason in full.
- Bad, because a call site that forgets `Audit.given/1` still keeps up to 1,024 code points a
  string, and as many strings as a caller's list or map brings. The tests hold each cut that is
  made; nothing finds one that was never made.
- Bad, because the long-poll fallback still reads up to 8 MB a request. Dropping it would leave a
  browser whose websocket is blocked without a console.
  *Amended on 22 December 2026 ([#2799](https://github.com/EmpoweredHouse/eh-os/issues/2799)):*
  a request is at most 512 KiB now. 64 requests of 8 MB that never ended had stopped a governance
  container with the chart's memory limit.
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
- [D-39](0039-audit-record-of-platform-decisions.md), what a caller sent: `test/ehos/audit_test.exs`
  ("what a caller sent"), for each cut, what is kept whole, and the backstop;
  `test/ehos_web/live/bindings_live_test.exs` and `my_roles_live_test.exs`, for crafted values of
  100,000 characters; and `test/ehos_web/endpoint_test.exs`, for the socket's limits.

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

### What a caller sent, cut where it is put in a row

- Good, because the function that decides knows which of its details a caller sent and which the
  decision found EHOS holds, and keeps the second whole.
- Bad, because every call site that keeps a caller's text has to remember the cut.

### What a caller sent, cut only by `Ehos.Audit`

- Good, because no call site can forget it.
- Bad, because `Ehos.Audit` cannot tell a caller's text from what EHOS holds, so one bound must
  suit both: at 64 code points it would cut a manifest's digest, an address or an activation's
  diff. As a backstop at 1,024, behind the cut at each call site, it cuts none of those, which is
  how it is chosen.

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
