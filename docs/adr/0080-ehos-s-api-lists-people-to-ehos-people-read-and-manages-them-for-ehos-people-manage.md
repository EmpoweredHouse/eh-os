---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-80 · EHOS's API lists people for `ehos.people.read` and manages them for `ehos.people.manage`, a person has a name, and sign-in offers `email` and `profile`

*Extended by [D-259](0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md) (accepted, 23 December 2026, not built yet):* an application's workload may list only the people with a role in it in its environment, and ask whether named people hold its capabilities there.

*Narrowed by [D-242](0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md) (accepted, 16 December 2026, not built yet):* "whoever signs in to any application is a person in EHOS" holds for the people the company lets in; a person who comes to one application by themselves is an account of that application, and becomes a person in EHOS only if someone in the company later invites them, as a new identity; the account stays the application's.

## Context and problem statement

An application's forms name people. The first deployed application, appunite-equipment, records
which employee a computer is issued to, and today that is a text field: whoever fills it types a
name, and nothing ties it to the person who signs in. EHOS already keeps the company's people
([D-24](0024-identity-issued-by-ehos.md), [D-35](0035-people-join-by-invitation.md)), and
[D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) forbids a second directory of
them in an application. But nothing outside the console can read that directory. The console's
lists are `Ehos.Accounts.list_people/1`, behind `ehos.people.manage`, which is the power to invite
and disable people, and the principals a binding manager may choose from
(`Ehos.RoleBindings.principal_options/1`), which lists the email of every person not disabled to
whoever holds `ehos.role_binding.manage` anywhere. This record leaves that second list as it is: a
binding manager has to find the person they bind. EHOS's API (`/api`, D-33's credential for the audience `ehos`) offers manifests,
`ehos.yaml` checks and deployments, and nothing about people. Sign-in offers only the scope `openid`,
so an application does not learn even the signed-in person's email or name. A person also has no
name in EHOS, only an email.

Who is a person in EHOS was left open by [#100](https://github.com/EmpoweredHouse/eh-os/issues/100)
([G-3](../ADR.md#g-3)). The three pilots answer the part this record needs. At Appunite every
employee signs in, to a payroll application if to nothing else. At Rehmed the staff sign in and
the patients never do. At TaxVision employees, outside contractors and clients all sign in. So
**whoever signs in to any application is a person in EHOS**, holding whatever roles their work
needs, and someone who never signs in, like a Rehmed patient, is the application's data, not a
principal. This record takes that as given. The rest of #100 (self-registration, branding of the
sign-in pages, scale, who is the GDPR controller of an outside person's account) stays open there.

Whoever manages people should be able to do it from the API as well as from the console, so that
a company can drive invitations and leavers from its own HR process. This record decides the
people API and what a person is. How an application calls it as itself is
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md).

## Decision drivers

1. **One directory of the company's people, in EHOS** (D-64, driver 1).
2. **Reading the directory is not managing it.** A form that lists people must not need the power
   to invite and disable them ([D-31](0031-roles-and-the-union-credential.md),
   [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
3. **Every surface reaches the same decision** ([P-4](../TESTING.md#a1-the-nine-properties)): the API
   invites, renames, disables and enables through the same functions as the console, under the same
   rules and the same audit record.
4. **Nobody gains authority over someone else's account.** Email is how a person signs in (D-35's
   magic link), so whoever can change it can take the account.
5. **A principal is never removed** while the audit record names it
   ([D-37](0037-principals-share-one-key.md), [D-39](0039-audit-record-of-platform-decisions.md)).
6. **Standard claims for what sign-in tells an application** (OpenID Connect Core, §5.4).

## Considered options

For what reading needs:

1. **A capability of its own, `ehos.people.read`**, held through a role.
2. **`ehos.people.manage`**, which the console's list already asks for.

For a person's name:

1. **One `name`**, the full name as the person wants it shown, OpenID Connect's `name`.
2. **`given_name` and `family_name`**, OpenID Connect's two parts.

For removing a person through the API:

1. **Disable and enable**, as the console does.
2. **Delete**, removing the person's row.

## Decision outcome

Chosen options: **`ehos.people.read`**, **one `name`**, and **disable and enable**, because each is
the only one that keeps its driver: reading apart from managing (2), a name the form can show for
anyone without guessing at how names are built, and a principal the audit record can still name
(5).

1. **A person has a `name`.** Optional, at most 256 characters with no control or format character
   (the rule of [D-75](0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md)).
   A people manager gives it at invitation or later, and the person changes it in their settings.
   People invited before it have none until someone gives it.
2. **`ehos.people.read`** joins the catalogue in `Ehos.Authority`, at the platform scope only: the
   directory is the installation's, not an application's. A reader role bound below the platform
   is inert, and the bindings page offers it only at the platform. It is held by `ehos.administrator`, as
   every capability is, and by a new role `ehos.people_reader` that holds only it.
   `ehos.people.manage` includes reading, in `Ehos.Authority` itself: whoever can disable people
   can see them. Both are checked
   at the platform scope, never anywhere: a reader role bound at one application opens nothing. The
   console's people page lists people to either, and shows its actions only to a manager.
3. **The API**, under `/api` with D-33's credential. Every write is recorded as the console's are,
   with `via: api`, and so is every refusal; an allowed read is not, so a form that lists people
   does not grow the append-only audit record with each page view. `/api/people` is rate-limited
   per principal. The capability is checked before an id is looked up, so a caller without it is
   refused alike whether the id exists or not, and an id that is not a person's (an agent's, a
   workload's) is not found:

   | Call | Needs | Does |
   | --- | --- | --- |
   | `GET /api/people` | `ehos.people.read` or `ehos.people.manage` | The people in `state` (default `invited,joined`; `disabled` only for a manager), optionally those whose name or email starts with `q`, ordered by email, in pages: `limit` (default 100, at most 500) and an opaque, validated `after` over `(email, id)`, the next page in a `Link` header (RFC 8288). A person whose email changes between two pages may be skipped or repeated |
   | `GET /api/people/:id` | the same | One person, a disabled one included, so a stored id can always be shown |
   | `POST /api/people` | `ehos.people.manage` | Invites `email`, with an optional `name`, through `Ehos.Accounts.invite_person/3` and D-35's and D-47's rules. With mail, the link goes only to the invitee and the answer says `mailed`; without mail, the person is invited and the answer carries no link (`delivery: none`): a sign-in link is handed over only in the console, never into another system's responses and logs |
   | `PATCH /api/people/:id` | `ehos.people.manage` | Changes `name`, and nothing else |
   | `POST /api/people/:id/disable`, `…/enable` | `ehos.people.manage` | `Ehos.Accounts.disable_person/2` and `enable_person/2` |

   A person is `{id, email, name, state}`, `state` one of `invited`, `joined` and `disabled`. The id
   is the principal's (D-37): it never changes, and it is what an application stores, here and at
   sign-in, where it is `sub`. An application never keys a person on `email` or `name`: an email
   can change and later be given to someone else, and a name is whatever the person typed, which
   two people can share. A list shows the email beside the name.
4. **A manager does not change someone else's email.** The person changes it themselves, confirmed
   from the new address, as today. There is no `DELETE`: disabling ends sign-in at once and every
   credential within its ten minutes ([FM-20](../TESTING.md#authority)), and keeps the person the
   audit record names.
5. **Sign-in offers the scopes `email` and `profile`**, beside `openid`, which amends [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)'s
   "the one scope is `openid`" and the conformance gate of [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md): its expected warning about `name`
   in userinfo, and the modules it skips because EHOS offered no profile scope, are run again for a
   client that asks for `profile`. With `email` the ID token and userinfo carry
   `email` and `email_verified` (whether the person has confirmed it); with `profile`, `name` when
   the person has one. A client gets only the scopes it asked for. A credential for an application
   (D-33) carries none of these claims, only the granted scopes as `scope` (RFC 9068 §2.2.3): who
   someone is stays out of what they may do. Userinfo answers `email` and `name` only for the
   scopes the credential carries, and only for a credential whose audience is the client's own
   application, so an application handed a person's credential for itself by another's pages
   (D-70) learns nothing it did not ask for.

### Consequences

- Good, because an application can name people by EHOS's id and show them by name, with one
  directory to keep current.
- Good, because a company can run invitations and leavers from its own HR process through the API,
  under the same rules and record as the console.
- Good, because the conformance suite's warning that userinfo has no `name`
  ([D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md))
  ends for a client that asks for `profile`.
- Bad, because whoever reads the directory sees every person who is not disabled, TaxVision's
  clients and contractors included, in a list meant for choosing an employee. Mitigation: reading is a capability someone
  grants deliberately (and to an application, only with a people manager's agreement, D-81). A
  filter (by role, or by the applications a person is bound in) is the expected next step, decided
  when the first installation with outside people has an application that reads the directory.
- Bad, because one `name` cannot be sorted by family name, and payroll may want the two parts.
  Mitigation: OpenID Connect's `given_name` and `family_name` can be added beside `name` later
  without changing it.
- Bad, because people invited before this have no name, and a form shows them by email until
  someone gives one.
- Neutral: the console needs a name field at invitation and in settings, and a page of the people
  list for a reader without actions.

### Confirmation

- `GET /api/people` and `GET /api/people/:id` refuse a caller holding neither capability, and every
  write refuses a caller holding only `ehos.people.read`, each refusal recorded
  ([FM-21](../TESTING.md#authority)).
- An invitation, a rename, a disable and an enable through the API leave the same audit rows as
  through the console, with `via: api` ([P-4](../TESTING.md#a1-the-nine-properties)).
- `PATCH` with `email` is refused and changes nothing.
- `POST /api/people` answers no sign-in link, with mail or without.
- A reader bound `ehos.people_reader` at one application is refused; a reader does not see disabled
  people in the list, and does see one by id.
- An allowed read leaves no audit row; a refused one does.
- Userinfo refuses a credential for an application other than the client's own, and answers no
  claim whose scope the credential does not carry.
- A disabled person's credential is refused within its lifetime (FM-20, existing).
- The ID token and userinfo carry `email` only for `email`, `name` only for `profile`, and nothing
  for a request with `openid` alone; a credential for an application carries none of them.

## Pros and cons of the options

### `ehos.people.read`

- Good, because a form that lists people needs nothing that changes them.
- Bad, because the catalogue and the roles grow by one each.

### `ehos.people.manage` for reading

- Good, because nothing is added.
- Bad, because everyone, and every application, that needs the list could invite and disable
  people. That breaks driver 2, and for an application it would mean a workload that can lock the
  company's administrators out.

### One `name`

- Good, because it can be filled for anyone: one word, two, a family name first.
- Bad, because it cannot be sorted by family name.

### `given_name` and `family_name`

- Good, because a list can be sorted by surname and a letter can address someone formally.
- Bad, because many names do not split into those two parts, and an application would assemble the
  shown name itself, each one differently.

### Disable and enable

- Good, because the audit record keeps naming the person, and a mistaken disabling is undone.
- Bad, because the directory keeps every leaver, so a form has to leave out disabled people itself.

### Delete

- Good, because a leaver's email and name leave EHOS.
- Bad, because the audit record would name a principal that no longer exists, and an application's
  stored id would resolve to nobody. Erasure for GDPR, when it is needed, is a decision of its own
  about what the audit record keeps.

## More information

No step's issue: decided from [#100](https://github.com/EmpoweredHouse/eh-os/issues/100), which
holds the part about who is a person, and from appunite-equipment's form that names an employee.

Revisit when the first installation with people from outside the company runs an application that
reads the directory (the filter above), or when an application needs a name in parts.
