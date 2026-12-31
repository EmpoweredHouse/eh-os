# The people directory

<!-- generated: concept people-directory -->

**Maturity:** [Built](../../evidence/stage-11.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-36](../../adr/0036-mail-over-verified-smtp.md), [D-80](../../adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md), [D-82](../../adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md), [D-122](../../adr/0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md), [D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md), [D-259](../../adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)

<!-- /generated -->

EHOS keeps the one list of an installation's people: who has been invited, who has joined, who is
disabled. Applications need it too, to name who was given a laptop, for example. They read
it from EHOS rather than keep a copy.

## Who may read and manage it

Two platform capabilities govern it, both held only at the whole platform
([D-80](../../adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)):

- **`ehos.people.read`** lists people and reads one. It is held by the platform's administrator and
  by a role that does nothing else, for whoever needs only to read.
- **`ehos.people.manage`** also invites a person, renames them, disables and enables them, signs
  their terminals out, and gives them a one-time code in place of a mailbox they lost
  ([a second factor](second-factor.md)). It includes reading.

A person in the directory is their id, email address, name, and whether they are invited, joined
or disabled. The directory says nothing about their roles. Through the API the list leaves out
disabled people unless a person who manages people asks for them, and the console shows them to
such a person; reading one person by id returns them whatever
their state.

Nobody deletes a person, and nobody changes another person's email address. Every change is
recorded, and so is a read refused for want of a capability; an allowed read is not.

The console and EHOS's API offer the same reads and changes, and `ehosctl` offers them from the
terminal. The console hands over an invitation's sign-in link only where the installation sends no
mail, and the API never returns one; the command on the server prints one
([who can act](principals.md)). Whoever manages role bindings anywhere, every application's administrator included, also
sees the email of every person who is not disabled, to choose whom to bind.

EHOS sends its mail through the company's own mail server, encrypted and with the server's identity
verified unless the installation turns that off; an installation without one says it sends no mail,
and still invites people (`Ehos.Mailer.SMTP`,
[D-36](../../adr/0036-mail-over-verified-smtp.md)). Each message names the installation, carries
its words and its link both as HTML and as plain text, and loads nothing from elsewhere when it is
opened. Its HTML is the design system's mail layout, `ehos_design`'s
`EhosDesign.Mail`, styled from its tokens and inlined before it is sent
([D-122](../../adr/0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)).

## An application reading it

An application reads the directory as itself, as a **workload principal**, never with a person's
credential ([D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)):

1. Its `ehos.yaml` asks to read people.
2. A person who manages people gives a **people agreement** for that application in that
   environment, to what the application asks or to less. It lasts until it is withdrawn, and only
   while the deployment in force still asks.
3. The workload proves itself with its own key and takes a ten-minute credential for EHOS's API,
   which grants nothing by itself.
4. EHOS decides each read at the moment it is made: there must be a people agreement, and the running
   deployment must ask for it. For each part, the lower of the two holds.

A person who manages people for the whole platform can also give a people agreement in advance, on
an environment template. An ephemeral environment made from it gets that people agreement when a
person deploys there a version that asks. It does not get it when the person who made the
environment opted out, when the person who gave it in advance no longer manages people for the
whole platform, or after a people manager withdrew a people agreement there. A people agreement given this way
permits no read while a pipeline's deployment is in force there, also while it rolls out. It also
permits none while a pipeline's deployment failed after the active one, since its pods run until
the operator takes them down ([D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md), [#1361](https://github.com/EmpoweredHouse/eh-os/issues/1361)).
A people manager who agrees by hand over it makes it their own, without this limit. After a
person's deployment replaces a pipeline's, the pipeline's pods can still read until their grace
period ends ([#1478](https://github.com/EmpoweredHouse/eh-os/issues/1478)).

A withdrawn people agreement refuses the next read. Of EHOS's API, the workload principal reaches
only the directory's reads, the question what people may do, sending mail under a mail agreement
([mail an application sends](application-mail.md)), and the description the API gives of itself.

Since nothing is copied, a page that lists people, or that asks what they may do, needs EHOS to be
up. While EHOS does not answer, an application cannot check whom it assigns.

## Whose people, and what they may do

An application asks for one of two lists: the whole company, for a record about anyone in it, or
only the people with a role in that application in that environment, for a choice among those who
work in it. It says in each request which list it wants, and EHOS refuses one that is not agreed
rather than give the other. An older EHOS does not know this choice and can answer with the whole
company. Each answer therefore says which list it is and what it is filtered by. The application
must compare both with its request on every page, and refuse an answer that differs: EHOS cannot do
this for it. When a call names a list, the client in ehos_contract's `ehos_contract_auth` compares
them, and returns an error in place of such an answer.

Apart from the list, the application can ask whether people hold capabilities of its own in that
environment: for people it names, or as a filter on the list of its own people. EHOS answers yes or
no by the rule it issues credentials by, from the version in force, and says nothing about roles or
other applications. What it cannot answer, a person or a capability it does not know, it refuses,
and never answers no. The people agreement has a part for each: the list, and the question
([D-259](../../adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)).

A yes is not a permission. A role can grant a capability only within a scope, such as one branch,
and EHOS answers yes without saying so. Two things therefore stay the application's: whether the
person who asks may see the answer, and whether a person may see or change a particular record,
which it decides on that person's own credential when they act. An application agreed only to its
own people can still read anyone whose id it already has, so that an old record can show a name. One
that may ask can learn which of its capabilities each person holds, and no row records an answer.

The list of an application's own people holds whoever has a role there that the version in
force there declares, read at each request, so a role taken away is seen at the next one. It does not
say whether a person has a second factor. An application that asks in the older form need not name a list, and its request is
then for the whole company. EHOS refuses it once the people agreement is lowered to the
application's own people.

## Who sees the platform

Opening the console at all needs `ehos.console.use` ([D-131](../../adr/0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md)). An invitation into
the installation binds `ehos.member`, which holds it, and every other EHOS capability implies it. A
person a process brought in through an application (D-112) holds neither: they get a bare page with
the applications they can open and their own settings, and neither credentials nor `ehosctl login`.
After a sign-in, they are taken to their application, and get the bare page then only to choose
between applications or to learn there is none, as they still do at any console address; a people manager can have EHOS mail a person a
link that resets their password, through the console, the API and `ehosctl` ([D-163](../../adr/0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md)).
What a person sees in the console follows from what they hold ([D-82](../../adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)). Everyone who may open it sees
their own roles, credentials, activity and settings. The installation's environments and resources
are shown only to those who hold a platform capability that registers or deploys an application,
approves a promotion or runs the platform, at any scope; holding one at one application shows the
whole installation's.

Part of [Authority](../authority.md).
