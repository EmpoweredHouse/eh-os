---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-81 · An application reads the people directory as itself, with a client-credentials credential, when its `ehos.yaml` asks and a people manager agrees

*Extended by [D-259](0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md) (accepted, 23 December 2026, not built yet):* `needs.people` also asks for only the application's own people, and for the check of what they may do; the agreement has a part for each.

*Amended by [D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md) (accepted, 5 November 2026):* a people manager may give the agreement in advance on an environment template, for the requests of an application's ephemeral environments made from it, unless the environment's maker opted out, the giver no longer holds `ehos.people.manage`, or a people agreement there was withdrawn before; such an agreement permits a read only while the deployment in force was made by a person, not by a pipeline.

## Context and problem statement

[D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)
gives EHOS's API a people directory for whoever holds `ehos.people.read`. appunite-equipment's form
needs it to offer a list of employees instead of a text field. But only a person can call EHOS's
API today: `EhosWeb.Plugs.APIAuth` takes a credential for the audience `ehos` and looks its subject
up among people. A workload has no principal in EHOS. Its pages hold the signed-in person's
credential, whose audience is the application, never `ehos`
([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md),
[D-33](0033-credential-format-and-keys.md)). And how a workload gets grants of its own, and how
long a withdrawn one may still be honoured, is [G-20](../ADR.md#g-20), named and unbuilt.

So the question is who calls `GET /api/people` when a page needs the list, who agrees that an
application may read the company's people, and what happens to the page when EHOS cannot answer.

## Decision drivers

1. **Nobody gains authority through an application** ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
   An application must never hold more of EHOS than reading the directory, whoever is signed in to
   it.
2. **Exposing the company's people is a people manager's decision**, not only the deployer's, as
   another application's side agrees to pages that call it
   ([D-70](0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)).
3. **Asking is not having; a grant belongs to one environment** ([P-6](../TESTING.md#a1-the-nine-properties)).
4. **A withdrawn grant stops within a stated bound** ([FM-20](../TESTING.md#authority)).
5. **No second directory in the application** (D-64, driver 1), so no copy of the people kept there.
6. **A standard protocol and a library already in use**: OAuth's client credentials grant,
   built on the client assertion and token primitives of attesto, which sign-in already uses; the
   grant handling itself is EHOS's, in `Ehos.SignIn.Token`, beside the code and refresh grants.

## Considered options

1. **The workload calls as itself.** A new principal kind, the workload of one application in one
   environment, takes a credential for the audience `ehos` with OAuth's client credentials grant
   (RFC 6749 §4.4), proving itself with `private_key_jwt` and the client key
   [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)
   already gives. The credential carries only what was agreed for it.
2. **The pages call as the signed-in person.** `ehos` becomes one of the resources sign-in issues a
   credential for, and every person who fills the form holds `ehos.people.read`.
3. **The application keeps its own list**, entered by hand or copied from EHOS.

## Decision outcome

Chosen option: **"The workload calls as itself"**, because it is the only one where an application
holds exactly the reading it was granted (driver 1) and where that grant is decided once, by a
people manager, for one environment (drivers 2 and 3).

1. **`ehos.yaml/v3` adds `needs.people: read`.** A new key is a new version
   ([docs/ehos-yaml.md](../ehos-yaml.md)); v2 and v1 convert to v3 without it. `read` is the only
   value: an application never manages people.
2. **A deployment asking for it is decided as any other, and only the reading waits**, as an
   application's agreement to another's pages waits in D-70, rather than holding the whole release
   as an expansion of its contract authority does ([D-10](../ADR.md#d-10)). `needs.people` is
   runtime, in the manifest's `ehos_yaml` and so in its digest, and not in the authority form
   ([D-76](0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md));
   the manifest whose `ehos_yaml` may be `ehos.yaml/v3` is a new version of `ehos.manifest`. Someone
   holding `ehos.people.manage` at the platform scope agrees, to a request a deployment in force
   makes. The action is on the people page, which a people manager can open, and checks that
   capability itself; the application's environment tab shows the request and its state, and its
   gate is unchanged. The agreement is keyed by the application's and the environment's ids, not
   their names, so an environment created again under a removed one's name inherits nothing. It
   holds across the application's deployments in that environment until withdrawn, grants only
   while the deployment in force still asks, and each agreement and withdrawal is a recorded
   decision, as D-70's are.
3. **The workload is a principal, and holds nothing but the agreement.** `principals.kind` gains
   `workload`, one per application × environment by their ids, created with its first deployment
   that asks for people ([D-37](0037-principals-share-one-key.md) extended). A workload can be
   bound no role, platform or application: binding one is refused as `unknown_principal`. A
   workload that asks for people is given the client key D-68 describes even when it signs nobody
   in ([D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)
   extended).
4. **`/oauth/token` accepts `client_credentials`** from such a client. The credential is D-33's for
   EHOS's own API: ten minutes, subject the workload's principal, audience `ehos`, and an empty
   `cap`, like every `ehos` credential. Its authority is decided per call, not carried:
   `GET /api/people` and `GET /api/people/:id` let a workload in only while an agreement is in
   force, the deployment in force asks for people, and the environment is not removed, so a
   withdrawal refuses the very next call. `APIAuth` gives a workload's credential a scope of its
   own (`workload`, with no person), never a person's, and every other `/api` route refuses it
   before it reaches a context function. A workload can be refused, but it cannot be disabled; its
   agreement is what is withdrawn. A workload's authority from an agreement, not from a role, is
   the one exception to [D-31](0031-roles-and-the-union-credential.md)'s "authority comes from
   bound roles", which this record extends: D-31's check at the time of the call stays, so
   [D-33](0033-credential-format-and-keys.md)'s `ehos` credential is unchanged.
5. **Sign-in and reading people stay apart in the provider.** A client carries the grant types it
   may use: `authorization_code` and `refresh_token` only when its deployment declares `sign_in`,
   `client_credentials` only when it asks for people. `client_credentials` accepts EHOS's own
   address, its issuer URL, as `resource` (RFC 8707 needs an absolute URI; the credential's
   audience stays `ehos`), or none, and nothing else; the code and refresh grants never accept
   EHOS's address, so a page never receives a person's credential for EHOS. A
   `client_credentials` response carries no refresh token and no ID token (RFC 6749 §4.4.3), and a
   `scope` parameter is refused.
6. **No copy.** The application asks EHOS whenever a page needs the list. While EHOS cannot answer,
   the call fails and the page says so; the rest of the application, and every command, is
   unaffected. [ARCHITECTURE.md §6.4](../architecture/evidence/when-something-breaks.md) says so.
7. **The contract library carries the client.** `eh_os_contract_auth` in eh-os-contract takes the
   credential, renews it before it expires, and lists people, so an application does not write
   OAuth.

### Consequences

- Good, because appunite-equipment's form can offer EHOS's people and store their ids, and every
  application after it does the same in a few lines.
- Good, because the reading an application holds is visible and withdrawable in one place, by the
  people who answer for the company's people, per environment.
- Good, because a workload's grant from EHOS is decided at each call, so a withdrawal takes
  effect at once, which closes the part of G-20 about a workload's grants from EHOS. Its grants in
  other applications' contracts stay G-20.
- Bad, because a page that needs the list now depends on EHOS being up: a deliberate deviation
  from [P-7](../TESTING.md#a1-the-nine-properties) and [D-14](../ADR.md#d-14), that EHOS is not on
  the path, kept to reading the directory; P-7's test names this exception. Mitigation: the page
  fails in words, the form's other fields keep what was entered, and an application that cannot
  accept this does not ask for people.
- Bad, because every page that shows the list costs a call to EHOS, and EHOS limits no rate
  today. Mitigation: the library keeps the credential for its ten minutes rather than taking one
  per call; `/oauth/token` and `/api/people` are rate-limited per client and principal; a refused
  read is recorded and an allowed one is not (D-80). If the calls still matter, a cache that lives
  no longer than the credential is the next step, which would not be a second directory.
- Bad, because a third principal kind touches every place that branches on the kind: the audit
  record's labels, the bindings page, the credentials page.
- Neutral: an application with `needs.people` and no agreement runs, and its reading is refused
  with the reason, as a database it asked for and was not given would be.

### Confirmation

- A workload's credential before agreement, after withdrawal, or from another environment is
  refused at `GET /api/people`, each refusal recorded (P-6, [FM-21](../TESTING.md#authority)), up
  to 60 rows a minute of all the workload's refused reads, on each node, as amended by
  [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md).
- After a withdrawal, the next call with a credential already issued is refused (FM-20, at once for
  a workload's EHOS grant).
- A workload's credential is refused at every write of D-80 and at every other `/api` call.
- Binding any role to a workload is refused.
- An environment removed and created again under the same name does not inherit the agreement.
- The authorization endpoint refuses a client that declares no `sign_in`; the code and refresh
  grants refuse EHOS's address as `resource`; `client_credentials` refuses any other `resource`
  and any `scope`, and answers with neither a refresh token nor an ID token.
- `/oauth/token` refuses `client_credentials` from a client whose deployment does not ask for
  people, and from a client that cannot prove its key.
- With the governance plane stopped, the application keeps serving its pages and commands, and the
  page with the list says EHOS cannot be reached (a new test beside P-7's).

## Pros and cons of the options

### The workload calls as itself

- Good, because the application holds reading and nothing else, whoever is signed in.
- Good, because the grant is per environment and someone answerable agrees to it.
- Bad, because it adds a principal kind and a grant type to the provider.

### The pages call as the signed-in person

- Good, because nothing new is a principal, and the directory is read by whoever is looking.
- Bad, because the pages would hold a credential that lets the application act as the person on
  EHOS's API, with everything the person may do there. An administrator signing in to the equipment application would hand it the power to
  invite, disable and deploy, which breaks driver 1.
- Bad, because every person who fills the form would need a role with `ehos.people.read`, bound
  one by one.

### The application keeps its own list

- Good, because the page works while EHOS is down.
- Bad, because it is the second directory D-64 rules out, and it is stale the day someone joins or
  leaves.

## More information

No step's issue: decided with D-80, from appunite-equipment's form and
[#100](https://github.com/EmpoweredHouse/eh-os/issues/100).

These changed with it: the G-20 row in [ADR.md](../ADR.md#g-20), FM-20's "the bound
is unset" in [TESTING.md](../TESTING.md#authority) for a workload's grant from EHOS, which is
decided per call, and P-7 (above). ARCHITECTURE.md §6.4 already names the exception.

Revisit when an application needs a person's details beyond D-80's four fields, or when the
dependency on EHOS for the list hurts in practice, which is the condition for the cache above.
