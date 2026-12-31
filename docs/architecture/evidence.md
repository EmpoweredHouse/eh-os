# Evidence

Whether the software still does what was agreed: what EHOS and each application record, how what
happened is compared with the contract, who is told, and what keeps running when a part of EHOS
fails.

An application records every event in its own log, with the version of the contract that recorded
it. EHOS records every decision it takes, about people, roles, deployments and secrets, in its own
audit record. The comparison of what was agreed with what happened runs inside the application, on
its own log. Whom a finding is for is declared with each process; delivering it is not built.

![The process owner agrees a contract; inside the application each event is recorded in its log, and conformance compares the contract with it; EHOS reads what is made from the contract, never the contract or the log, and records its own decisions](img/agreement.svg)

## How it holds together

- **Two records, kept apart.** EHOS keeps its decisions; each application keeps what happened in
  it, and its own decisions on calls to it. Neither reads the other's ([D-39](../adr/0039-audit-record-of-platform-decisions.md), [D-34](../adr/0034-verifier-in-ehos-contract.md)).
- **A record is written with what it records.** In EHOS an allowed change and its row are one
  transaction ([D-39](../adr/0039-audit-record-of-platform-decisions.md)); in an application an event and the change that produced it are one
  ([D-03](../ADR.md#d-03)), and the decision to let the call in is a row written before it ([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **Refusals are records too.** EHOS records what it refuses as well as what it allows, and an
  application records each decision on a caller whose credential it verified, refusals included
  ([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)). A credential EHOS's API refuses
  before any route decides, a workload's refused read of the people, and a person's refusals at
  secrets, at an environment template's role entries and people agreement, and at a data session,
  a refused tunnel to a data session, and some other refusals, are rows up to 60 a minute,
  so a caller looping on a refused call cannot fill the record
  ([D-145](../adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), [D-169](../adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-193](../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-195](../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)).
- **The comparison reads the contract and the application's log, never the code** ([D-05](../ADR.md#d-05)). It keeps "never
  happened" apart from "not yet" and from "failing" ([D-13](../ADR.md#d-13)).
- **A finding goes to a role, never a build.** Each process names the role accountable for it
  ([D-06](../ADR.md#d-06), [D-18](../ADR.md#d-18)).
- **What runs keeps running.** When a part of EHOS stops, running applications keep serving. When
  the governance plane stops, signing in and every change stop too, and a person already signed in
  keeps what their credential grants until it expires ([D-14](../ADR.md#d-14)).

## What it does not protect against

- **A record rewritten.** EHOS's running server can only add to its audit record, but the database's
  owner can rewrite it, and nothing would show it ([G-21](../ADR.md#g-21)); every start of a governance plane pod runs
  its migrations, from the same image, as that owner ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569)).
- **What a change to the cluster held.** The cluster's audit log says who changed what outside EHOS,
  and never the content of the change, nor whether a change of a Secret succeeded. An act with k3s's
  own admin file names no person ([D-264](../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)).
- **Rows added in someone's name.** EHOS's running server may add any row, so whoever runs code in
  it can record an act under any person ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)).
  A change of rights is reported when its transaction records no allowed decision. Any allowed one
  hides it, a false one too
  ([D-266](../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)).
- **A person's data kept for good.** EHOS keeps every person's address and every act of theirs, and
  has no way to erase them; an application can erase a person's personal fields from its events
  ([#570](https://github.com/EmpoweredHouse/eh-os/issues/570)).
- **An application's log rewritten.** Its triggers refuse the running code, but every start runs the
  application's migrations, from its own image, as the schema's owner, who can drop them; so can
  any image deployed there, in production only through an approved promotion
  ([EmpoweredHouse/ehos_contract#334](https://github.com/EmpoweredHouse/ehos_contract/issues/334)).
- **A loss.** Nothing backs up an application's database that EHOS runs yet
  ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)): what is on a lost server is lost. Of
  EHOS's own database, only a copy that an installation administrator made by hand is left. The
  provider of a [database outside the installation](operation/resources-and-schemas.md#a-database-outside-the-installation)
  takes its backups, as the company sets them.
- **A breach nobody reads.** The comparison runs only when someone asks, inside the application, and
  nothing sends a finding to anyone.

## Concepts

<!-- generated: area evidence -->

| Concept | Maturity |
| --- | --- |
| [What gets recorded](evidence/what-is-recorded.md) | Built |
| [Declared against observed](evidence/conformance.md) | Open |
| [Who gets told](evidence/who-gets-told.md) | Decided |
| [When something breaks](evidence/when-something-breaks.md) | Built |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, its page says how.

## Where the rest is

- Reading the audit record: [audit-api.md](../audit-api.md).
- The failure modes and how each is tested: [TESTING.md](../TESTING.md).
- The report and the application's log: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).
- What the agreement is: [The agreement](agreement.md).
