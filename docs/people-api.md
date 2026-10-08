# The people API

EHOS keeps the company's people
([D-80](adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)).
Its API lists them to whoever may read them, and lets a people manager invite, rename, disable and
enable them, with the same rules and the same audit record as the console.

## Calling it

Every call carries a credential for the audience `ehos` as `Authorization: Bearer <credential>`
(the console's Credentials page issues one, ten minutes long), and a body, where there is one, as
`application/json`. A call without a valid credential is answered 401.

At most 600 calls a minute reach `/api/people` from one principal, counted on each node of the
governance plane. One more is answered 429 with `Retry-After`, in seconds.

## A person

```json
{"id": "6f1c…", "email": "ada@example.com", "name": "Ada Lovelace", "state": "joined"}
```

- `id` never changes. It is what an application stores, and what sign-in calls `sub`.
- `email` can change, and an old address can later be given to someone else: never key on it.
- `name` is optional, as the person or a people manager wrote it; two people can share one, so show
  the email beside it.
- `state` is `invited`, `joined` or `disabled`.

## The calls

| Call | Needs | Answers |
| --- | --- | --- |
| `GET /api/people` | `ehos.people.read`, which `ehos.people.manage` implies | 200 `{"people": [...]}`, ordered by email |
| `GET /api/people/:id` | the same | 200 `{"person": ...}`, a disabled person included; 404 for an id that is not a person's |
| `POST /api/people` | `ehos.people.manage` | 201 `{"person": ..., "delivery": "mailed" \| "none"}` |
| `PATCH /api/people/:id` | `ehos.people.manage` | 200 `{"person": ...}` |
| `POST /api/people/:id/disable` | `ehos.people.manage` | 200 `{"person": ...}` |
| `POST /api/people/:id/enable` | `ehos.people.manage` | 200 `{"person": ...}` |

Both capabilities are held at the whole platform. Without the one a call needs, it is answered 403,
before the id is looked up, so a caller without it learns nothing of who exists.

### Listing

| Parameter | Default | |
| --- | --- | --- |
| `state` | `invited,joined` | Comma-separated. `disabled` only for a people manager |
| `q` | none | A prefix of the name or the email, case-insensitive, at most 2048 bytes |
| `limit` | 100 | From 1 to 500 |
| `after` | none | The cursor from the previous page's `Link` |

When there is another page, the answer has `Link: <…>; rel="next"`, the same query with `after`
set. Follow it rather than building the cursor. A person whose email changes between two pages may
be skipped or repeated.

### Inviting

The body is `{"email": "…", "name": "…"}`, `name` optional. With mail, the sign-in link is mailed to
the invited person and the answer says `mailed`. Without mail, the person is invited and the answer
says `none`: the API never returns a sign-in link, which would sign whoever reads it in as that
person. A people manager then hands one over by inviting them again in the console.

Someone who has joined is not invited again (409, `joined`); a disabled person is enabled first
(409, `disabled`).

### Changing a name

The body is `{"name": "…"}`, and nothing else: an email is changed only by its owner, confirmed
from the new address, so a request naming any other field is answered 422. `null` or a blank
name removes it. A name is one line of at most 256 characters with no control, format, separator or private-use
character (D-75).

### Disabling and enabling

Disabling ends the person's sign-in at once and every credential they hold within its ten minutes;
it keeps the person, whom the audit record still names. Nobody disables themselves (409, `self`),
and the last administrator of the platform cannot be disabled (409, `last_administrator`).

## What is recorded

Every invitation, rename, disabling and enabling, allowed or refused, and every refused read, with
`via: api`. An allowed read is not recorded. A request that is not well formed is answered 422 and
recorded nowhere.
