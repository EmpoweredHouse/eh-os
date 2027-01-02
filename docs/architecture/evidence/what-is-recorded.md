# What gets recorded

<!-- generated: concept what-is-recorded -->

**Maturity:** [Built](../../evidence/stage-4.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-03](../../ADR.md#d-03), [D-34](../../adr/0034-verifier-in-ehos-contract.md), [D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-46](../../adr/0046-audit-records-own-account-links-and-api-refusals.md), [D-145](../../adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), [D-169](../../adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-193](../../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md), [D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md), [D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)

**Known gaps:** [G-21](../../ADR.md#g-21)

<!-- /generated -->

Two records, kept apart: **EHOS's audit record** of every decision EHOS takes, and **each
application's own record** of what happened in it and of its decisions on calls to it. Neither
reads the other's ([D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-34](../../adr/0034-verifier-in-ehos-contract.md)).

## EHOS's audit record

Each decision EHOS records is one row ([what it leaves out](../authority/enforcement-points.md#what-is-recorded),
a fault that answers before its row is written among it,
[#57](https://github.com/EmpoweredHouse/eh-os/issues/57),
[#518](https://github.com/EmpoweredHouse/eh-os/issues/518)): who asked, through which surface, what was asked, which
capability it needed, whether it was allowed and, if not, why ([D-39](../../adr/0039-audit-record-of-platform-decisions.md)). An allowed change is
written in the same transaction as the change, so neither stands without the other; a refusal is
written after the change is rolled back. What EHOS does on its own, an expiry, a withdrawal, a
rotation, is recorded under no principal, and so is what the installation administrator does from
the server; a pipeline's acts name the pipeline and the person it acted for.

Reads are recorded when they are refused, and reading logs is recorded either way. The one
exception is what EHOS itself asks of the security logs for an alert: a number each minute, and
the address with the most refused connections
([D-263](../../adr/0263-the-governance-plane-mails-the-platform-s-administrators-when-it-restarted-outside-an-upgrade-and-when-it-refuses-callers-in-number.md)).
Text a caller
sent is cut to a short length, and a row keeps no address from an email change or a sign-in, and no code a people manager gives
in place of a mailbox, though
an invitation's row keeps the address invited; a row is shown with the current address of each
person it names ([D-46](../../adr/0046-audit-records-own-account-links-and-api-refusals.md)).
Where refusals could come in a flood, from a pipeline's token exchanges for example, each governance
node counts them and records one row a minute for each reason, with the count. Four credentials
EHOS's API refuses before any route decides (a workload's own, a person's a workload presented, a
pipeline's, and a person's without the console), a workload's refused read of the people or
refused mail, and a person's refused read or change of secrets, of an environment template's role
entries or people agreement, or of a data session, and a refused tunnel to a data session, are a
row up to 60 a minute for each key the refusal is counted against: a tunnel's is counted against
its session, since the client proves the session's key, not a person, and one with another key
against the gateway's replica as well. A person's refusal of a capability they lack is counted apart from one
that a decision makes where they hold it, such as a secret name that is not valid. So refusals of
the second kind do not hide refusals of the first. Past that they are refused unrecorded, and
counted only in EHOS's own logs: once a minute on each node, one line for each of the 100 most refused keys, and the rest summed ([D-145](../../adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), [D-169](../../adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-193](../../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)).
Refusals to say what people may do in an application, at builds, at licenses, at an AI assistant's exchange, at some sign-ins, passwords and
mailed links, and at linking a GitHub account are bounded in the same way ([`Ehos.Audit`](../../../lib/ehos/audit.ex)). Some other refusals write
a row for every call
([#236](https://github.com/EmpoweredHouse/eh-os/issues/236),
[#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521))
([where a permission stops something](../authority/enforcement-points.md#what-is-recorded), which
also lists what is refused without a record).

**Who reads it.** `ehos.audit.read`, within the scopes where it is held: the administrator role, an application's administrators, and the platform operator role. Every person sees
their own acts, and their agents', on their activity page, which needs no capability. A refusal is
recorded in an application or an environment only when one of the name asked for exists, so on
that page a refused row shows its application only where the person may open the application, and
its environment only where they may open the application there. A refused service agreement,
people agreement, mail agreement or role binding by name records the same details whether the
application is one or not ([#1689](https://github.com/EmpoweredHouse/eh-os/issues/1689)). The
application's own readers of the record still see the refusal there.

**How it is protected.** EHOS's running server connects to its database as a role that may add rows
and never change or delete them, and triggers refuse it again ([D-39](../../adr/0039-audit-record-of-platform-decisions.md)). That is all: the database's
owner can drop the triggers and rewrite rows, and nothing afterwards would show it
([G-21](../../ADR.md#g-21)); and since the
server may add any row, whoever runs code in it can record an act under any person
([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)). Every
start of a governance plane pod runs its migrations, from the same image, as that owner
([#569](https://github.com/EmpoweredHouse/eh-os/issues/569)), and whoever can reach the database
with the cluster's own access can too.

**A change that went past EHOS.** Whoever holds the running server's password can change who may do
what with SQL, and no decision is recorded. So the database itself writes down each change of the
tables that hold rights, in a trace that the server can read and never write. The server cannot
empty such a table at once, nor can the owner by accident. As such a change
commits with no allowed decision in its transaction, the database adds a report to the audit
record, and each governance node says it in EHOS's own logs ([D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)). The
change is found, not stopped. Someone who also adds a false decision in the same transaction gets
no report, though the trace keeps the change; the owner can remove the trace, as it can the record.
A forged session is outside it: what is done with one is recorded under the wrong name.

**How long it is kept.** For as long as the governance database is: nothing deletes a row, a person
named in one cannot be erased ([#570](https://github.com/EmpoweredHouse/eh-os/issues/570)), and
nothing in EHOS backs the database up by itself yet
([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)). A copy that an installation
administrator makes with `ehosctl server backup` holds the record as it was then.

## An application's own record

Inside the application, in its own database, ehos_contract keeps:

- **its log of events**, every event with the command that caused it, who acted, and the version of
  the contract that recorded it, written in the same transaction as the change ([D-03](../../ADR.md#d-03)); its
  triggers refuse a change to it from the application's running code, though every start runs the
  application's migrations, from its own image, as the schema's owner, who can drop them, and so can
  any image deployed there, in production only through an approved promotion;
- **what became of each command**: accepted, refused by a rule, or failed;
- **each decision on a call** to it from a caller whose credential it verified, allowed or refused,
  with the capability and the contract's version, written before the call goes on; a credential that
  does not verify is refused without a row ([D-34](../../adr/0034-verifier-in-ehos-contract.md), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).

The application's log is also what it publishes from: the events other applications may read are read
from it, with no separate table for them.

Personal data in an event is sealed per person, and erasing a person destroys the key, so the event
stays and its personal fields cannot be read.

## Where what runs falls short

- **No tamper evidence.** EHOS's audit record has no chain or signature that would show a row changed
  ([G-21](../../ADR.md#g-21)); nor does an application's record.
- **Nothing sends the record off the server yet.** The target is that each row also leaves the server as a numbered,
  chained log line, to a receiver for evidence the company holds ([D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)). That stream is
  not built. Today the record is only in the governance database and its copies. For the database that EHOS's
  chart makes, a person makes each copy. A database of the company's own can be off the server
  already, and its provider copies it as the company sets it.
- **An application's command and decision rows can be changed** by its own running code, and its log
  of events by the schema's owner
  ([EmpoweredHouse/ehos_contract#334](https://github.com/EmpoweredHouse/ehos_contract/issues/334)).
- **The cluster's audit log has no content**: it says who changed which object outside EHOS, not what
  the object became ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). A server made before it has none
  until its administrator adds it
  ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)).
- **A person's activity page leaves out what a pipeline did for them**
  ([#555](https://github.com/EmpoweredHouse/eh-os/issues/555)).

## Where the detail is

Reading the audit record: [audit-api.md](../../audit-api.md). What a refusal says:
[refusals.md](../../refusals.md). The application's tables: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).

Part of [Evidence](../evidence.md).
