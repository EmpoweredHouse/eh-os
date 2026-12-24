# Mail an application sends

<!-- generated: concept application-mail -->

**Maturity:** [Built](https://github.com/EmpoweredHouse/eh-os/pull/977) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-140](../../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md), [D-141](../../adr/0141-ehos-asks-an-installation-to-authenticate-to-its-mail-relay-and-a-deployment-s-review-says-when-a-host-it-reaches-is-that-relay-rather-than-refusing-it.md), [D-147](../../adr/0147-a-workload-names-a-mail-call-with-an-idempotency-key-and-ehos-remembers-it-for-a-day-answering-a-repeat-with-what-the-first-sent.md)

<!-- /generated -->

An application sends mail through EHOS as itself, over the company's own relay, as far as a mail
agreement for its environment allows
([D-140](../../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)).
Writing to the company's people and writing to anyone are two decisions, each made apart.

## Two levels, agreed per environment

- An application asks in `ehos.yaml` for `internal`, to people in EHOS's directory by their id, or
  `external`, to any address as well. It may also name the domains where it receives the answers.
- Someone who holds `ehos.mail.manage` at the platform agrees, for one environment, at a level no
  wider than the one asked for: a mail agreement. It can be withdrawn, and the next message is then
  refused. A new environment, such as a preview, has none.
- The workload calls EHOS's API with the credential it reads the people directory with
  ([the people directory](people-directory.md)). Its authority comes from the mail agreement, decided
  at each call, and never from a role.

## What leaves

- The message is the application's own: its subject, its text, its HTML as the application wrote
  it, and attachments up to a bounded size, with executables, scripts and encrypted archives
  refused.
- Each recipient gets a message of its own, from the installation's sending address under the
  application's name. At `internal` the mail API gives the application no address. One that also
  reads the people directory under a people agreement reads the addresses there.
- The audit record names the application, the environment and the recipients, and keeps no
  content, no file name and no external address.
- EHOS hands each message to the relay within the call and keeps no queue, so a call cut off on
  the way may have sent some of its messages. A workload that names its call with a key can try it
  again: for a day, a repeat sends nothing and is answered what the first call sent, whichever node
  of the governance plane takes it
  ([D-147](../../adr/0147-a-workload-names-a-mail-call-with-an-idempotency-key-and-ehos-remembers-it-for-a-day-answering-a-repeat-with-what-the-first-sent.md)).
  A call whose node stopped while it sent is the one EHOS cannot answer: it says so, and the
  application decides.

## What it does not protect against

- **An application agreed `external`** can send out whatever it holds, to anyone, under the
  company's address. The mail agreement, the rate limit and the audit record bound it and show it.
  They do not prevent it.
- **Malware in an attachment** an application was given is not scanned for by EHOS, only by the
  company's relay if it scans.
- **A message that looks like EHOS's own** can be written by an application, since both leave from
  the same address. Only the display name and the headers tell them apart.
- **A relay that admits the server by its address** admits an application's own connection too:
  one that names the relay's host among the hosts it reaches
  ([`needs.egress`](../../ehos-yaml.md)) sends through it as anyone in the company's
  domain, around the mail agreement, the limit and the audit record. A relay that requires a user, with
  which it proves EHOS itself, and no longer admits the server by its address closes it; without one, the reviews of a deployment and of a promotion mark
  a host that is the relay by name, by its aliases or by its address, a mark and not a guarantee,
  and the person who approves it decides
  ([D-141](../../adr/0141-ehos-asks-an-installation-to-authenticate-to-its-mail-relay-and-a-deployment-s-review-says-when-a-host-it-reaches-is-that-relay-rather-than-refusing-it.md)).

## What runs today

EHOS reads the request: `ehos.yaml/v6` asks for mail, and a deployment's review shows the level and
the reply domains it asks for. The review also shows what the deployment changes. It compares with
the widest that the application's deployments in force there ask together. The entry "Current" of
the [glossary](../glossary.md) says in which states a deployment counts. A deployment that asks for
mail makes the workload principal and gives it its client key. Someone who holds
`ehos.mail.manage` gives, changes and withdraws a mail agreement on the Installation page or
through EHOS's API, and the page of the application's environment shows it. The workload sends through
[the mail API](../../mail-api.md), attachments included.
On a server sending through a company's relay, an application agreed `internal` mailed a person
with an attachment and was refused an address; agreed `external`, it mailed the address; and after
the agreement was withdrawn, its next message was refused, each call in the audit record
([#982](https://github.com/EmpoweredHouse/eh-os/issues/982)). EHOS sends its own
mail, sign-in links, address changes and invitations ([the people directory](people-directory.md)),
and a promotion's to the people it waits for ([promotion to production](../operation/promotion.md#who-is-told)),
and an application's under its mail agreement. An application may still send through a provider of
its own, over a host its `ehos.yaml` names under `needs.egress`: EHOS reviews that host as any
other, and neither sees nor decides the mail sent through it. EHOS receives no mail; how an
application reads the answers to its mail until it does is in the record.

## Where the detail is

The record, [the plan that built it](../../plans/mail-from-applications.md),
[the people API](../../people-api.md) whose credential it reuses, and
[how EHOS sends its own mail](../../adr/0036-mail-over-verified-smtp.md).

Part of [Authority](../authority.md).
