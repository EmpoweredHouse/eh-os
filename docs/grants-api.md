# Granting a role through an application

A person whose role may grant another, by a rule in their application's contract, grants it from
the application's own page: an accountant in TaxVision invites a client's representative with
`taxvision.client`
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
`invalid_target`, and at most 60 requests a minute from one client are taken, as for its client
credentials grant, then 429 `slow_down`.

The same person's credential may be exchanged again while it lives, each exchange recorded: the
workload asks once for each grant the person makes.

**What is recorded.** Each exchange whose subject token has been checked is a
`credential.exchange` row in the application's and environment's scope: the person's, its details
naming the workload and the client, once the token names a person; the workload's otherwise. An
issued one keeps the credential's `jti`; a refused one says why, such as `another_client`,
`expired`, `disabled` or `no_grant_rule`.

## What the credential may call

Only the routes that grant and revoke a role under a rule, which come with D-112's
[next step](plans/people-brought-in-by-a-process.md). Any other route of EHOS's API answers 403
`presented` ([refusals.md](refusals.md)) and records the refused call, naming the person and the
workload: at most 60 rows a minute of one credential and 60 of its workload's, the rest refused
unrecorded. A person disabled since is refused `disabled` (401), recorded the same way. No application accepts it, since its audience is EHOS's.
