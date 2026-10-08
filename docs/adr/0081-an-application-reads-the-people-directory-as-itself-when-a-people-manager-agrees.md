---
status: proposed
date: 2026-10-08
decision-makers: []
consulted: []
---

# D-81 · An application reads the people directory as itself, with a client-credentials credential, when its `ehos.yaml` asks and a people manager agrees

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
6. **A standard protocol and a library already in use**: OAuth's client credentials grant, which
   attesto, the provider behind sign-in, supports.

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
2. **A deployment asking for it is decided as any other, and only the reading waits.** Someone
   holding `ehos.people.manage` agrees on the application's environment tab, to a request a
   deployment in force makes. The agreement holds across the application's deployments in that
   environment until withdrawn, grants only while the deployment in force still asks, and each
   agreement and withdrawal is a recorded decision, as D-70's are.
3. **The workload is a principal.** `principals.kind` gains `workload`, one per application ×
   environment, created with its first deployment that asks for people
   ([D-37](0037-principals-share-one-key.md) extended). A workload that asks for people is given
   the client key D-68 describes even when it signs nobody in
   ([D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)
   extended).
4. **`/oauth/token` accepts `client_credentials`** from such a client, with `resource` naming
   EHOS. The credential is D-33's: ten minutes, subject the workload's principal, audience `ehos`,
   and `ehos.people.read` only while an agreement is in force, decided again at every issue.
   `APIAuth` accepts a workload's credential beside a person's. A workload can be refused, but it
   cannot be disabled; its grant is what is withdrawn.
5. **No copy.** The application asks EHOS whenever a page needs the list. While EHOS cannot answer,
   the call fails and the page says so; the rest of the application, and every command, is
   unaffected. [ARCHITECTURE.md §6.4](../ARCHITECTURE.md#64-when-something-breaks) says so.
6. **The contract library carries the client.** `eh_os_contract_auth` in eh-os-contract takes the
   credential, renews it before it expires, and lists people, so an application does not write
   OAuth.

### Consequences

- Good, because appunite-equipment's form can offer EHOS's people and store their ids, and every
  application after it does the same in a few lines.
- Good, because the reading an application holds is visible and withdrawable in one place, by the
  people who answer for the company's people, per environment.
- Good, because a workload's credential for EHOS gets the bound people have, ten minutes, which
  closes the part of G-20 about a workload's grants from EHOS. Its grants in other applications'
  contracts stay G-20.
- Bad, because a page that needs the list now depends on EHOS being up, against what §6.4 and
  [P-7](../TESTING.md#a1-the-nine-properties) promise for calls. Accepted deliberately and kept to reading
  the directory. Mitigation: the page fails in words, the form's other fields keep what was
  entered, and an application that cannot accept this does not ask for people.
- Bad, because every page that shows the list costs a call to EHOS. Mitigation: the library keeps
  the credential for its ten minutes; if the calls ever matter, a cache that lives no longer than
  the credential is the next step, which would not be a second directory.
- Bad, because a third principal kind touches every place that branches on the kind: the audit
  record's labels, the bindings page, the credentials page.
- Neutral: an application with `needs.people` and no agreement runs, and its reading is refused
  with the reason, as a database it asked for and was not given would be.

### Confirmation

- A workload's credential before agreement, after withdrawal, or from another environment is
  refused at `GET /api/people`, each refusal recorded (P-6, [FM-21](../TESTING.md#authority)).
- After a withdrawal, a credential already issued works for at most its ten minutes, and no new one
  carries `ehos.people.read` (FM-20, for a workload's EHOS grants).
- A workload's credential is refused at every write of D-80 and at every other `/api` call.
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
- Bad, because the pages would hold a credential for EHOS carrying everything the person may do
  there. An administrator signing in to the equipment application would hand it the power to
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

Revisit when an application needs a person's details beyond D-80's four fields, or when the
dependency on EHOS for the list hurts in practice, which is the condition for the cache above.
