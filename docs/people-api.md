# The people API

EHOS keeps the company's people
([D-80](adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)).
Its API lists them to whoever may read them, and lets a people manager invite, rename, disable and
enable them, and reset their passwords, with the same rules and the same audit record as the
console.

## Calling it

Every call carries a credential for the audience `ehos` as `Authorization: Bearer <credential>`
(the console's Credentials page issues one, ten minutes long), and a body, where there is one, as
`application/json`. A call without a valid credential is answered 401. Every refusal is
`{"error": "<code>", "message": "<sentence>"}`: the code of [refusals.md](refusals.md), named
below, and the sentence the people page says. A changeset's errors come as `fields` beside them.

At most 600 calls a minute reach `/api/v1/people` from one principal, counted on each node of the
governance plane. One more is answered 429 with `Retry-After`, in seconds.

## An application reading the people

An application's server can read the people as itself
([D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)),
when its `ehos.yaml` asks for the people in `needs.people` and a people manager has agreed, on the
people page, for that environment. [Whose people it lists](#whose-people-an-application-lists)
depends on both. The workload takes a credential at `/oauth/token` with OAuth's client
credentials grant, proving itself with the key EHOS gave it (`private_key_jwt`):

```http
POST /oauth/token
Content-Type: application/x-www-form-urlencoded

grant_type=client_credentials
&client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer
&client_assertion=<a JWT signed with the client key, iss and sub the client_id, aud EHOS's token endpoint>
```

- The `client_id` is `<application>/<environment>`. `resource` may be EHOS's issuer, or left out;
  any other is `invalid_target`, and any `scope` is `invalid_scope`.
- The answer is `{"access_token", "token_type": "Bearer", "expires_in": 600}`: no refresh token and
  no ID token. Keep it for its ten minutes and take another with a new assertion.
- A client whose deployment asks neither for the people nor to send mail
  ([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md))
  is `unauthorized_client`. A credential a workload took for mail reads nobody without a people
  agreement, since reading is decided at each call; at most 60
  `client_credentials` requests a minute from one client, then 429 `slow_down`. A person's exchange
  for a grant is counted apart, against that person; only one whose subject token does not verify
  as the client's own sign-in got it is counted here ([the grants API](grants-api.md)).

The credential reads `GET /api/v1/people` and `GET /api/v1/people/:id`, as a holder of
`ehos.people.read` does, and [checks what people may do](#what-people-may-do-in-the-application)
with `POST /api/v1/people/capability-checks`. It does nothing else here: it is never listed the
disabled, though it reads one by id as a reader does; every other call of EHOS's API but sending
mail under a mail agreement ([mail-api.md](mail-api.md)) answers it 403. A well-formed read is 403
too unless an agreement holds and the deployment there still asks, which is checked at each call. A
withdrawal refuses the very next call, with a credential already issued.

### Whose people an application lists

There are two lists
([D-259](adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)).
The request names one in `in`:

| `in` | Lists | Needs |
| --- | --- | --- |
| `company` | Everyone in the directory | An agreement for everyone in the company |
| `application` | The people with at least one role in the application, in the environment of the workload | An agreement for either list |

```http
GET /api/v1/people?in=application&limit=100
Authorization: Bearer <the credential of the workload>
```

- **EHOS gives the list that the request names, or refuses the request.** It does not give a
  shorter list in place of the one that is not agreed. The refusal is 403 `not_agreed`.
- **The answer says which list it is**, in `list`. In `capabilities`, it says the
  [capabilities](#what-people-may-do-in-the-application) that the list is filtered by: each name
  once, in the order of the request, or `[]`.
- **Compare both fields of each page with the request, and do not use a page that differs.** EHOS
  0.49.0 and earlier have neither field and ignore `in` and `capability`. They can give everyone in
  the company in place of the list that you name. During an upgrade of EHOS, an older one can answer
  beside the newer. EHOS 0.49.0 refuses an application with `list` in its `ehos.yaml` (403
  `forbidden`). EHOS 0.50.0 gives the list that you name, but has neither field. Do not use a page
  with neither field: it does not say which EHOS wrote it.
- **`EhosContract.Auth.People` compares them for you when the call names a list**, from
  `ehos_contract_auth` 0.25.0. If a page differs from the request, the call returns an error and
  gives no people. If a page has neither field, the error is `:unsupported`. So a call that names a
  list needs EHOS 0.51.0 or later.
- **If the client's `next` comes back from a browser, give `in:` and `capabilities:` again beside
  `after:`.** Without them, `next` alone says which list the call asks for, and a person can change
  it. If they differ from `next`, the call raises `ArgumentError`. The client does not see a changed
  `q`, `state` or `limit`. If a page must hold these, keep `next` on the server.
- **The deployment must ask for the list too.** `list: company` and `people: read` include the list
  of the application.
- **With `list` in its `ehos.yaml`** ([`ehos.yaml/v9`](ehos-yaml.md#the-fields-of-ehosyamlv9)), an
  application names `in` in each request for a list. EHOS refuses a request without it, or with a
  parameter it does not know or that is given twice, as 422 `invalid`: a misspelt or repeated filter
  must not give more people.
- **With `people: read`**, an application can leave `in` out. The request is then for everyone in
  the company. If a person lowered the agreement to the people with a role, that request is refused
  (403 `forbidden`), and `in=application` gives the shorter list.

The list of the application holds only people whose role the version in force there declares. A role
of the platform, a role in another environment and a role in another application do not put a person
on it. The list is not "the employees": a client with a role in the application is on it. EHOS reads
the roles at each call, so a role taken away is seen at the next one.

In the list of the application, a person has no `second_factor`. EHOS answers one person by id under
either agreement, also a person with no role in the application. An old record can then show a name.
Under an agreement for the people with a role, that answer has no `second_factor` either.

### What people may do in the application

An application can ask EHOS which people hold capabilities of its own, in the environment of the
workload. Use it to offer only the people who can do a task, and to check the person whom someone
chose. There are two calls:

- **The filter** `capability` on the list of the application: the people who hold each capability.
- **The check**, `POST /api/v1/people/capability-checks`: yes or no for each person you name.

Both need the check of capabilities. The `ehos.yaml` of the application asks for it with
`capabilities: check` ([`ehos.yaml/v9`](ehos-yaml.md#the-fields-of-ehosyamlv9)), and a people
manager agrees to it. The filter also needs an agreement for either list. The check works under
either list, also for a person who is not on it.

> **Do not read `true` as "may do this to this record".** A role can grant a capability with a scope:
> for example, only for one branch. EHOS then answers `true`, and does not say that there is a scope,
> or which. Your application must still decide on the record when the person acts, with the credential
> of that person.
>
> **Check the person who assigns, too.** EHOS answers the application and does not know who asked it.
> Before you show a list of people or accept a choice, make sure that the person who is signed in may
> assign this task.

To list the people who hold each of 2 capabilities:

```http
GET /api/v1/people?in=application&capability=billing.approve_invoice,billing.read_invoice
Authorization: Bearer <the credential of the workload>
```

- `capability` holds 1 to 20 names, with commas between them. A person is on the list when they hold
  each of them.
- Write the full name of a capability as the manifest has it: the name of the application, a dot, and
  the command, the query or the recording.
- The list holds only people who have joined and are not disabled. So EHOS refuses `state` beside
  `capability` (422 `invalid`).
- `capability` goes only with `in=application`. With `in=company`, or without `in`, EHOS refuses the
  request (422 `invalid`).
- `q`, `limit` and `after` work as in each list.

To check people:

```http
POST /api/v1/people/capability-checks
Authorization: Bearer <the credential of the workload>
Content-Type: application/json

{"people": ["6f1c…", "91b4…"], "capabilities": ["billing.approve_invoice", "billing.read_invoice"]}
```

```json
{"checks": [{"person": "6f1c…", "holds_all": true}, {"person": "91b4…", "holds_all": false}]}
```

- `people` holds 1 to 100 ids, and `capabilities` 1 to 20 names. EHOS refuses any other field.
- The answer has each person one time, in the order of the request, with the id in lowercase.
- `holds_all` is `true` when the person has joined, is not disabled, and their roles grant each
  capability there. More than one role can grant them together.
- `false` does not say why.

EHOS answers by the version in force in the environment, which is the rule for the credentials that
it issues. It reads the roles at each call. A credential that a person already has can differ for up
to 10 minutes.

**EHOS does not answer `false` for a question that it cannot answer.** It refuses the full request:

| Answer | Why | What to do |
| --- | --- | --- |
| 403 `not_agreed` | The active deployment does not ask for the check, or no people manager agreed to it. Or the agreement came from an environment template, and [a pipeline's deployment is in force](architecture/authority/people-directory.md#an-application-reading-it) | Ask for the check in `ehos.yaml` and deploy. Then ask a people manager to agree on the People page |
| 403 `forbidden` | The credential is not the credential of an application | Use the credential of the workload |
| 422 `unknown_person` | An id names no person in EHOS. The message names the ids | Correct or remove the ids |
| 422 `unknown_capability` | The version in force does not declare a capability. The message names it | Correct the name. If a newer version dropped the capability, do not repeat the request: tell the person who runs the application |
| 422 `invalid` | The form of the request is not correct | Read the message |
| 429 `too_many_calls` | More than 600 calls in a minute, together with the other calls here | Wait for the seconds in `Retry-After` |

A version is in force from the decision to deploy it, also when that deployment then fails. Until
the next deployment, the pods of the earlier version can still run. For a capability that the new
version dropped, they get `unknown_capability`. For one that it took from a role, they can get
`false`.

If EHOS does not answer, or refuses, do not treat it as `false` or as `true`. Tell the person that
the application cannot check it now.

## A person

```json
{"id": "6f1c…", "email": "ada@example.com", "name": "Ada Lovelace", "state": "joined", "second_factor": true}
```

- `id` never changes. It is what an application stores, and what sign-in calls `sub`.
- `email` can change, and an old address can later be given to someone else: never key on it.
- `name` is optional, as the person or a people manager wrote it; two people can share one, so show
  the email beside it.
- `state` is `invited`, `joined` or `disabled`.
- `second_factor` is `true` when the person signs in with two-factor authentication (2FA), such
  as a code from an authenticator app. It does not say which kind. An application that is given only the people with a role in it does not
  get this field.

## The calls

| Call | Needs | Answers |
| --- | --- | --- |
| `GET /api/v1/people` | `ehos.people.read`, which `ehos.people.manage` implies | 200 `{"list": "company" \| "application", "capabilities": [...], "people": [...]}`, the people ordered by email |
| `GET /api/v1/people/:id` | the same | 200 `{"person": ...}`, a disabled person included; 404 for an id that is not a person's |
| `POST /api/v1/people/capability-checks` | The credential of an application, with [the check agreed](#what-people-may-do-in-the-application) | 200 `{"checks": [...]}` |
| `POST /api/v1/people` | `ehos.people.manage` | 201 `{"person": ..., "delivery": "mailed" \| "none"}` |
| `PATCH /api/v1/people/:id` | `ehos.people.manage` | 200 `{"person": ...}` |
| `POST /api/v1/people/:id/disable` | `ehos.people.manage` | 200 `{"person": ...}` |
| `POST /api/v1/people/:id/enable` | `ehos.people.manage` | 200 `{"person": ...}` |
| `POST /api/v1/people/:id/password-reset` | `ehos.people.manage` | 202 `{"person": ..., "delivery": "mailed"}` |
| `POST /api/v1/people/:id/invitation-resend` | `ehos.people.manage` | 202 `{"person": ..., "delivery": "mailed"}` |
| `POST /api/v1/people/:id/mailbox-codes` | `ehos.people.manage` | 201 `{"person": ..., "purpose": ..., "code": ..., "expires_at": ...}` |
| `DELETE /api/v1/people/:id/second-factors` | `ehos.people.manage` | 200 `{"person": ...}` |
| `POST /api/v1/people/:id/second-factor-count` | `ehos.people.manage` | 200 `{"person": ...}` |
| `DELETE /api/v1/people/:id/terminals` | `ehos.people.manage` | 200 `{"signed_out": <count>}` |

Both capabilities are held at the whole platform. Without what a call needs, it is answered 403,
before the id is looked up, so a caller without it learns nothing of who exists.

### Listing

| Parameter | Default | |
| --- | --- | --- |
| `in` | `company` | `company` or `application`, given once. [An application](#whose-people-an-application-lists) can have to name it. `application` is only for the credential of an application: with a person's it is 422 `invalid` |
| `capability` | none | 1 to 20 [capabilities of the application](#what-people-may-do-in-the-application), comma-separated. Only with `in=application`, and not with `state` |
| `state` | `invited,joined` | Comma-separated. `disabled` only for a people manager |
| `q` | none | A prefix of the name or the email, case-insensitive, at most 2048 bytes |
| `limit` | 100 | From 1 to 500 |
| `after` | none | The cursor from the previous page's `Link` |

When there is another page, the answer has `Link: <…>; rel="next"`, the same query with `after`
set, so each page is of the same list. Follow it rather than building the cursor. A person whose
email changes between two pages may be skipped or repeated.

A request that names `in` is 422 `invalid` when it also has a parameter that EHOS does not know, or
gives a parameter twice.

### Inviting

The body is `{"email": "…", "name": "…", "confirm": true}`, `name` and `confirm` optional. With mail, the sign-in link is mailed to
the invited person and the answer says `mailed`. Without mail, the person is invited and the answer
says `none`: the API never returns a sign-in link, which would sign whoever reads it in as that
person. A people manager then hands one over by inviting them again in the console.

Someone who has joined is not invited again (409, `joined`); a disabled person is enabled first
(409, `person_disabled`).

An application can invite a person too. If a person has a role in an application, or an invitation
link from one, and cannot open the console, EHOS asks before it invites them (422,
`confirmation_required`). The invitation binds `ehos.member`, so the person can open the console.
It also ends the link from the application, and the new link opens the console. EHOS records this
refusal as a refused `person.invite`. To invite them, send the request again with
`"confirm": true`. To keep the link to the application, send the
invitation of the application again instead.

### Changing a name

The body is `{"name": "…"}`, and nothing else: an email is changed only by its owner, confirmed
from the old address and the new address, so a request naming any other field is answered 422. `null` or a blank
name removes it. A name is one line of at most 256 characters with no control, format, separator or private-use
character. It also has no character that Unicode marks as default ignorable, such as a variation
selector, other than one U+FE0F right after a character that is not a space (D-75,
D-220).

### Disabling and enabling

Disabling ends the person's sign-in at once and every credential they hold within its ten minutes;
it keeps the person, whom the audit record still names. Nobody disables themselves (409, `self`),
and the last administrator of the platform cannot be disabled (409, `last_administrator`).

### Resetting a password

EHOS mails the person a link that sets a new password
([D-163](adr/0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md)).
The link works once, for 1 hour. Their password works until they set a new one. A person who has not
joined gets a new invitation link instead, which binds no role. The invitation link they have works
until it expires.

The answer never holds the link. So without mail, EHOS refuses the reset (409, `mail_required`). EHOS
also refuses it for a disabled person (409, `person_disabled`). After 3 resets of one person in an
hour, EHOS refuses the next one (429, `too_many_links`). If the mail server does not take the mail,
the answer is 502, `not_mailed`.

### Sending the invitation of an application again

EHOS mails the person a new invitation link to the application that invited them. Use it when the
first mail did not arrive or the link expired. The new link opens the same application as the
link before it. EHOS binds no role, and the link before it still works.

The answer never holds the link. So without mail, EHOS refuses the request (409, `mail_required`).
EHOS also refuses it in these cases:

- The person has joined (409, `joined`).
- The person is disabled (409, `person_disabled`).
- No change of address waits for the person's old mailbox (409, `no_change`). Ask the person to ask
  for the change first.
- No application invited the person, or a later invitation ended its link (409,
  `no_application_invitation`). Invite the person, or ask the application to give them their role
  again.
- People managers sent it 3 times in the last hour (429, `too_many_links`).

If the mail server does not take the mail, the answer is 502, `not_mailed`.

### Giving a code in place of a mailbox

A code stands in for the person's mailbox one time. The body names what for, as `purpose`:

- `email_change`: a person who changes their email address confirms the change from the old address
  and from the new address. If the person cannot open the old mailbox, they enter the code on their
  profile page instead. The person asks for the change first: a code confirms only a change that
  waits, and a new request ends a code given before it.
- `second_factor`: where the installation sends no email, a person who adds their first second
  factor enters the code in place of the link that EHOS would mail. After a removal of their second
  factors, the same code also lets them set a new password when they sign in.

The answer holds the code, as `XXXXX-XXXXX`. EHOS shows it only in this answer and keeps only a
hash of it. Tell the code to the person yourself, for example by telephone, after you made sure it
is them. The code works one time, until `expires_at`, 1 hour after it was given. A new code for the
same person and purpose ends the code before it.

EHOS refuses the code in these cases:

- The caller names themselves (409, `self`). Another people manager gives it.
- The person administers the platform, and the caller does not (403, `platform_administrator`).
- The person is disabled (409, `person_disabled`).
- No change of address waits for the person's old mailbox (409, `no_change`). Ask the person to ask
  for the change first.
- For `email_change`, the installation does not send email (409, `mail_required`). The new address
  must still confirm the change.
- For `second_factor`, the installation sends email (409, `mail_enabled`). EHOS mails the person a
  link instead. Or the person has 2FA already (409, `has_second_factor`).
- The purpose is not one EHOS knows (422, `invalid`).

### Resetting a person's 2FA

A person who lost their phone cannot sign in. A people manager resets the 2FA of the person, after
they made sure that it is them who asks. EHOS then:

- removes the passkeys, the authenticator apps and the recovery codes of the person;
- ends every session of the person, what they signed in to through EHOS, and their terminals;
- lets the person enter codes again, as below;
- refuses the old password alone, with a sign-in link too, until the person sets a new password;
- mails the person, or tells them at their next sign-in where the installation sends no email.

A thief who knows the old password may be the one who asked, so the new password comes first. With
email, the person selects "Forgot your password?" on the sign-in page. Without email, give the
person a code with the purpose `second_factor`. They enter it with a new password after their old
one, and again when they set up 2FA again, within the hour that it works.

### Letting a person enter codes again

After 100 wrong codes in a row, EHOS refuses the codes from the person's app, and a recovery code
still signs them in. A people manager starts the count again. The factors stay, and EHOS tells the
person as it does for a reset.

Both calls refuse in these cases:

- The caller names themselves (409, `self`). Another people manager does it, or the person changes
  their own 2FA on their account page.
- The person administers the platform, and the caller does not (403, `platform_administrator`).
- The person has no 2FA (409, `no_second_factor`).

### Signing out their terminals

Ends every sign-in of the person from a terminal (D-89), as the people page does: when a laptop is
lost, say, without disabling them. Their codes not yet exchanged are spent too, so a sign-in begun a
moment before cannot finish. `signed_out` counts the sign-ins it ended, which may be 0; it is still
recorded, as spending a code is a decision about the person.

It needs `ehos.people.manage` whoever is named, the caller included: a person signs out their own
terminals one by one through `/api/v1/me/terminals` ([terminal-api.md](terminal-api.md)). As for
every call here, a caller without it is refused before the id is read, even one that is no UUID. A
people manager naming no one is answered 404, and, unlike the other calls here, it is recorded: it
is a decision about whoever the id was meant to name, as the rest of this call is.

## What is recorded

Every invitation, rename, disabling and enabling, every reset of a password
(`person.password_reset`), every invitation sent again (`person.invitation_resend`), every code
given in place of a mailbox (`person.mailbox_code`, with its purpose and never the code), every
reset of another person's 2FA (`person.second_factors_remove`, with how many removed), every
count of wrong codes started again (`person.second_factor_count`), and every signing out of their
terminals (`sign_in.revoke`), allowed or refused, every refused read, and every refused check of
capabilities (`person.check_capabilities`), with `via: api`. An allowed read is not recorded, and
neither is the answer of a check. A request that is not well formed is answered 422 and recorded
nowhere.

An application's workload is recorded as itself: each credential it takes (`credential.issue`), the
reads refused to it, and the calls it makes outside reading the people (`api.call`, refused). Its
refused reads are rows up to 60 a minute, its refused checks up to 60 a minute, and its refused
calls up to 60 a minute of one credential and 60 of all its credentials', counted apart, each on
each node of the governance plane; past them it is refused all the same, unrecorded, so a workload
looping on what it may not do cannot fill the record (#974). A person's own refused reads are each
recorded, and their refused checks are rows up to 60 a minute.
