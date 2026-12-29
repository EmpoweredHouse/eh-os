# What leaves to a recipient

<!-- generated: concept recipients -->

**Maturity:** [Planned](../../adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-260](../../adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md) (proposed)

<!-- /generated -->

A company can let a system outside the installation read what its production applications decide
to let out, such as EI, the company's intelligence product. EHOS plans to do this through a role of
its own, which reads every application the same way
([D-260](../../adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md),
proposed). No identifier of a person leaves through it in the clear. The [glossary](../glossary.md) defines the words of this page, and ehos_contract's
[glossary][contract-glossary] the words of the contract language.

The record is proposed, so this page describes a plan. "What runs today" says what is built.

## The parts

![A recipient reads through the role ei; the governance plane decides and records each read, and the role queries the application.](../img/recipients.svg)

1. **The recipient** holds a key file, which EHOS gives one time when it adds a key. EHOS keeps
   the public key alone. The recipient signs each assertion with the private key.
2. **EHOS's token endpoint** exchanges the assertion for a credential of ten minutes, for the
   role's address alone. The credential carries no capability, so no application and no route of
   EHOS's API takes it.
3. **The role `ei`** is a role of EHOS's image, at `https://ei.<host>/`, that the chart runs only
   when it is turned on. It has no connection to EHOS's database, no access to OpenBao, no
   signing key and no access to the cluster's API. It holds the installation's pseudonym key and
   the key that seals its cursors. The chart makes each key in a Secret where the installer names
   none ([`ei.yaml`](../../../deploy/charts/ehos/templates/ei.yaml)).
4. **The governance plane** decides each request of the role at its internal listener. It checks
   that the recipient and its key are live. It allows a view only when an accepted export document
   of a deployment in force in production lists it. It allows the domain feed of an application only
   while such a document is in force there. For a read of a view, it issues a credential of 60
   seconds, which names no person. It reaches that one view, and for a page of documents also the
   document views whose titles the page can show.
5. **The audit record** holds each decision, allowed or refused, with the recipient.
6. **The application's engine** decides the export query, as it decides any other query, and
   records it. The role reaches the application at its public address, through the ingress
   controller.

The export documents in force in production fix which views and fields a recipient can read. No
role binding names a recipient, so its reach changes only with a deployment.

An administrator gives a recipient access: they add the recipient, and its keys. This needs an
Enterprise license ([editions and licenses](../platform/editions-and-licenses.md)). So does a key
that ends later than every key the recipient ever had. A replacement that ends no later, a removal
and a read need no license. After the license lapses, a recipient reads until its last key ends, at
most 365 days, also from an application that is new in production.

## What leaves of an application

A read model leaves only when its contract marks it for export. ehos_contract writes the marked
read models into the export document, which the deployment carries. An application that marks none
has no export document. Then no view of it leaves, its business description does not leave, and the
role's catalog does not name it.

The domain feed leaves only while the deployment in force in production exports a view. It starts
to leave with the first view, and stops with the last one. When EHOS refuses the export document of
a deployment, no view and no item of the feed leaves while that deployment is in force. The role's
catalog then still names the application, with its version, as paused. It does not give EHOS's
reasons.

The business description covers the whole application, not only its views. It lists each query, with
its description, who may ask it, its rules and the titles of its examples. A query of a read model
that no contract marks is in it too. No row of that read model leaves.

A deployment is in force from its approval on, also while it rolls out. If the rollout fails, the
deployment before it is in force again. What that one exports then leaves again, with no new
approval.

EHOS writes the feed for each application in production, also while the feed does not leave. So
when an application starts to export, a recipient can also read the items from before that day.
EHOS writes the items from the graph documents, which the application's team writes, and does not
check what they say.

## How one page of a view is read

![EI reads a page through the role ei; the governance plane allows and records it, and the role queries the application for it.](../img/recipient-read.svg)

The role checks each value against the schema that the export document gives its field. It
withholds a page that fails. It puts a pseudonym in place of each value that the document marks as
an identifier of a person or of an entity. A recipient reads a view whole, or by changes. A read by
changes gives the rows that changed since a date the application gave earlier, and the keys of the
rows that left. When the application gives no date, the recipient reads the view whole again.

A recipient also reads a document view as documents, always whole. A document is one row as a
person reads it, with a title and the label of each field. A reference shows the title of the
document it refers to. It does so only when that document view leaves, and its title leaves as it
is and is not personal. Otherwise it shows its id. A reference to a person is always a pseudonym.
The role adds two things that the application's page does not say. The first is the date of the
document: when what it tells of happened. The second is what the numbers of a field count, such as
`cents`. The export document names both, and nobody converts a value. The export document also says
when the documents of a view are speech, such as the transcripts of calls. The catalog passes this
on, so that a recipient can read speech as speech and not as a written text.

## How a deployment becomes an item of the domain feed

![ehos_contract_graph reads the graph documents a deployment carries, writes what changed into the domain feed, and EI reads the items through the role ei.](../img/domain-feed.svg)

EHOS records each activation of a deployment in production in the transaction that makes the
deployment active. After the commit, ehos_contract_graph writes the business description from
the graph documents that EHOS already keeps. It writes it whole the first time, and then what
changed since the last activation that the feed described. If it cannot write what changed, it
writes the description whole again.

An activation makes no item for one of three reasons: nothing changed for the business, the
deployment brought no graph documents, or EHOS could not write its description. The next item says
from which version it counts. EHOS keeps each item and never changes it, so a reader that read an
item reads the same parts again.

## What holds

- **The engine decides every read.** The role calls an application only with a credential for
  one view, and for a page of documents also for the views of its titles. The application's
  engine decides that query as any other.
- **What leaves is what a deployment brought.** A view leaves only when an accepted export
  document of a deployment in force in production lists it. The domain feed leaves only with a
  view. No setting outside a deployment widens it.
- **Nothing leaves of an application that marks nothing.** The data of a read model that a team
  forgets to mark stays inside. Its queries can be in the business description once another view
  leaves.
- **A removed key stops at the next request.** The governance plane checks the recipient and its
  key at each request.
- **A changed pseudonym key is refused.** The governance plane pins the fingerprint of the key at
  the first read. It refuses every read with another key, so a lost key gives nobody a new
  pseudonym in silence. An administrator can accept the new key. Every recipient then gets a new
  generation of pseudonyms, and EHOS records the act. A pod that still runs with the old key is
  refused.
- **Each request is recorded.** The audit record holds each request that the governance plane
  decided, allowed or refused.
- **A recipient that EHOS did not add is reported.** The database traces each change of a
  recipient, of a key and of an export document. It adds a report to the audit record when no
  decision of EHOS explains the change ([what is recorded](../evidence/what-is-recorded.md)).
- **No identifier of a person leaves in the clear.** The role puts a pseudonym in its place. A
  pseudonym stays the same for one recipient, so its tables join.

## What it does not protect against

- **What an application's team marks for export by mistake.** EHOS cannot tell health data, or any
  other kind of data, from the rest. What leaves is what the export document says. The review of a
  promotion shows what starts to leave, value by value, and what becomes another value under the
  same name. It cannot show that one value took the place of another when the contract describes
  both in the same way. It marks the values that the contract marks personal and the values that a
  person writes. The person who approves the promotion decides from what the review shows.
- **A business description that says more than the views.** The first view that leaves opens the
  description of the whole application. It also opens the older items of the domain feed, which can
  name something that the team removed since. The review of a promotion says when the description
  starts to leave, but it does not show the description.
- **A compromised role `ei`.** It reads the identifiers in the clear before it puts in
  pseudonyms. It holds the pseudonym key, with which it can tell who is behind a pseudonym that a
  recipient holds. With the credentials of the recipients that call it, it reads what they
  may read, recorded under their names.
- **Someone who holds the password of EHOS's database.** They can add a recipient with a key of
  their own, and read what every production application lets out. The report does not stop them.
  If they also add a false decision in the same transaction, there is no report, and only the trace
  has the change.
- **What a recipient already read.** When an application erases a person, EHOS stops letting out
  what the application erased. The recipient keeps what it read before.
- **A private key that leaks from the recipient.** The key's end, its removal and the reads
  recorded under it bound the leak.
- **A pseudonym key lost together with the pin.** The pin is in EHOS's database, and a restore can
  bring back a database from before the first read. If the Secret is lost too, the next read pins
  a new key. The recipient then gets new pseudonyms and no refusal.

## What runs today

These run, and stay off until an administrator turns the role on:

- the role, its chart and its network rule;
- the recipients and their keys, through EHOS's API and the console, which also show what each
  application in production lets out;
- the export document, which EHOS takes with a build or a deployment;
- the review of what a promotion starts to let out, with the stricter approval of a field marked
  personal;
- the views, read whole or by changes, and the documents of a document view;
- the domain feed;
- the renewal of the pseudonym key, which gives every recipient a new generation.

These are not built yet:

- One recipient alone cannot get a new pseudonym generation.
- `ehosctl` does not manage recipients.

## Where the detail is

The keys, the credentials, the pseudonyms, the feed and the tests are in the record,
[D-260](../../adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md).
The role's API is described by the OpenAPI document it serves,
[`priv/openapi/ehos.ei/v1.json`](../../../priv/openapi/ehos.ei/v1.json).

Part of [Authority](../authority.md).

[contract-glossary]: https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/glossary.md
