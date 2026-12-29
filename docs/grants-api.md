# Granting a role through an application

A person whose role may grant another, by a rule in their application's contract, grants it from
the application's own page: an accountant in an accounting office's application invites a client's
representative with `office.client`
([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).
The person decides and EHOS checks: the application's workload presents the person's own
credential, exchanged for one addressed to EHOS, and the application holds no authority of its
own over who enters. The rule is `may_grant` on a role of the manifest ([manifest.md](manifest.md)).

The application makes the exchange in the person's request, while their credential is at hand,
and keeps no credential for later; when EHOS cannot be reached, its page says so and the person
tries again ([#719](https://github.com/EmpoweredHouse/eh-os/issues/719)).

## The exchange

The workload's server sends `POST /oauth/token` as a form (RFC 8693), authenticated as its client
is at sign-in, with `private_key_jwt` (`client_assertion_type`, `client_assertion`):

| Parameter | Value |
| --- | --- |
| `grant_type` | `urn:ietf:params:oauth:grant-type:token-exchange` |
| `subject_token` | the credential the client's sign-in got for the person signed in, for the client's own application and environment |
| `subject_token_type` | `urn:ietf:params:oauth:token-type:access_token` |
| `audience` | `ehos` |

No `scope`, `resource` or `actor_token`; `requested_token_type` may only name an access token.

It answers 200 `{"access_token", "issued_token_type": "urn:ietf:params:oauth:token-type:access_token",
"token_type": "Bearer", "expires_in"}`, with no refresh token. The credential is EHOS's own for the
audience `ehos` ([D-33](adr/0033-credential-format-and-keys.md)):

- `sub` is the person, and `act` is `{"sub": <the workload>}` (RFC 8693 §4.1);
- `client_id` is the workload's client, and `cap` is empty;
- it lives a minute at most, and never past the credential it was exchanged for.

**What is checked.**

1. The client authenticates. The terminal, `ehosctl`, may not exchange.
2. The subject token verifies for the client's own application and environment, and names the
   client as its `client_id`: it is the credential that client's sign-in got. A credential another
   application's pages got for this one is refused.
3. Its person exists and is not disabled.
4. A role bound to the person there carries a grant rule in the version in force there.

The third and fourth are decided under the lock role bindings change under
([D-47](adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). Every refusal of the
token or the person answers 400 `invalid_grant` with no detail. A request that is not such an
exchange answers `invalid_client`, `unauthorized_client`, `invalid_request`, `invalid_scope` or
`invalid_target`.

**What is counted.** An exchange is counted once its client has authenticated and may exchange,
before the request is checked further; past the limit it answers 429 `slow_down`, with `Retry-After`, and is not
recorded. Its subject token is verified first, and decides what it is counted against:

- one that verifies as in the second check, against the person it names: at most 60 a minute for
  each person through each client, apart from every other person's and from the client's own
  requests, so one person asking again and again spends only their own allowance. All the persons
  of one client together are taken at most 600 a minute, so the people a workload holds
  credentials for do not multiply its work without end; a request past its person's own limit
  does not count there, and one the ceiling refuses has still counted against its person;
- any other, an expired credential or another client's included, against the client: at most 60
  requests a minute, shared with its client credentials grant. Only the workload holding the
  client's key can send a subject token that does not verify, so it spends only its own client's
  allowance.

The same person's credential may be exchanged again while it lives, each exchange recorded: the
workload asks once for each grant the person makes.

**What is recorded.** Each exchange whose subject token has been checked is a
`credential.exchange` row in the application's and environment's scope: the person's, its details
naming the workload and the client, once the token names a person; the workload's otherwise. An
issued one keeps the credential's `jti`; a refused one says why, such as `another_client`,
`expired`, `disabled` or `no_grant_rule`.

## Granting a role

`POST /api/v1/role-bindings/grants` with the exchanged credential as
`Authorization: Bearer <credential>`, and a JSON body:

| Field | Required | What it holds |
| --- | --- | --- |
| `email` | yes | Who is granted the role |
| `role` | yes | The role, `<application>.<name>` |
| `name` | no | Their name, given only to a person this grant registers |

The application and environment are the workload's. Under the lock role bindings change under,
EHOS checks:

1. that the person who grants is not disabled since the exchange (`forbidden`, 403), and the
   environment is not removed (`not_found`, 404);
2. that the role is one of the version in force there (`unknown_role`, 422);
3. that a role bound to the person there has a rule naming it (`beyond_rule`, 403);
4. that the installation sends mail (`mail_required`, 409), since the sign-in link goes only by mail;
5. that the person the email names is not disabled (`person_disabled`, 409), and that the email is
   an address (`invalid_email`, 422) and a name given one EHOS can keep (`invalid_name`, 422).

At most 100 new people a day are registered through one workload, past which the grant is refused
as `too_many_invitations` (429). At most three links an hour are mailed from one workload to one
person; past that the role is still bound, no link is made, the last one sent still signs them in,
and the answer says `"delivery": "held"`. Both are counted on each node of the governance plane. A
role bound meanwhile by another decision is `already_bound` (409).

One person changes at most 100 roles in 24 hours through one application in one environment. A role
bound and a role taken away each count as one change; a grant of a role that is bound already does
not count. Past that, a grant and a revocation are refused as `too_many_role_changes` (429), and
nobody is registered. The count is one for all nodes. A person who manages role bindings can still
make the change in the console. When at least 30 roles change through an application in about 2 hours, or
EHOS refuses a change for the limit, EHOS mails the administrators of the whole platform.

If the grant binds a new role to a person who has not joined, EHOS ends each of their sign-in
links: one handed over without mail, and one that the log-in page mailed to a person who may open
the console. Such a link was made before the role was bound. Their invitation links stay, unless
the grant mails a new one.

A new email registers a person, with the name given, who is mailed an invitation naming the person
who granted. A person invited and not joined is mailed a new link, which ends their earlier ones,
and keeps their name. A person who has joined is mailed nothing, `"delivery": "none"`, and signs in as before. The role is then bound there, `granted_by`
the person who granted, or, bound already, left as it is:

```json
{"person": {"id": "…", "email": "…", "state": "invited"},
 "role_binding": {"id": "…", "role": "office.client", "bound": "now"},
 "delivery": "mailed"}
```

It answers 201 when the role was bound now and 200 when it was bound before (`"bound": "before"`),
so the application may ask again: after `not_mailed` (502), which keeps the binding, asking again
mails a new link. The answer never holds the link. The application keeps the person's `id` to
revoke the role later. Its `state` tells the application whether the person has joined, which its
page shows: an application learns it of a person only by granting them a role, which is recorded,
never by reading the people (D-81).

## Revoking a role

`DELETE /api/v1/role-bindings/grants/:person/:role`, the person named by the id the grant returned,
never by an email in a path. Under the same rule it unbinds that role there from that person,
whoever bound it, and
answers `{"role_binding": {"id", "role"}}`; without such a binding, `not_found` (404). Disabling a
person stays a people manager's.

## What is recorded

Each grant and revocation, and each refusal, is a `role_binding.grant` or `role_binding.revoke`
row in the application's and environment's scope: the person who granted as its actor, the person
granted as its subject, and in its details the workload, the role and the rule it was made under,
the role of the granting person whose rule names it. A grant that ended sign-in links says how many,
as `sign_in_links_expired`.

## What the credential may call

Only the two routes above. A path that EHOS's API does not have answers 404 `no_route`, as it
does for each credential, and records nothing. Any other route of EHOS's API answers 403
`presented` ([refusals.md](refusals.md)) and records the refused call, naming the person and the
workload: at most 60 rows a minute of one credential and 60 of its workload's, the rest refused
unrecorded. A person disabled since is refused `disabled` (401), recorded the same way. No application accepts it, since its audience is EHOS's.
