# Who can act

<!-- generated: concept principals -->

**Maturity:** [Built](../../evidence/stage-11.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-07](../../ADR.md#d-07), [D-35](../../adr/0035-people-join-by-invitation.md), [D-37](../../adr/0037-principals-share-one-key.md), [D-47](../../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md), [D-109](../../adr/0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md), [D-110](../../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md), [D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), [D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md), [D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md), [D-163](../../adr/0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md), [D-207](../../adr/0207-an-invitation-into-the-installation-of-a-person-an-application-brought-in-asks-first-and-a-people-manager-may-mail-the-application-s-link-again.md), [D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md), [D-242](../../adr/0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md)

**Known gaps:** [G-3](../../ADR.md#g-3), [G-13](../../ADR.md#g-13)

<!-- /generated -->

A **principal** is anything that can act in EHOS and be held to what it did. Every principal is one
row of one table, under one id, whatever its kind
([D-37](../../adr/0037-principals-share-one-key.md)). A role binding, a line of the audit record and the subject of a credential all name
that id, so the record keeps naming who acted after the person has been disabled or the trust
removed. A principal's kind never changes, and no principal another row refers to is deleted.

## The kinds

| Kind | Who it is | How it comes to exist | What it may do |
| --- | --- | --- | --- |
| **Person** | A human known by an email address | Invited by someone who manages people, by the installation administrator from the server, or through an application by a person whose grant rule lets them give a role there ([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)) | What their role bindings grant, while they are not disabled |
| **Agent** | A principal a person owns | Made by its owner, any person signed in | What its own role bindings grant, never beyond what its owner holds at that moment |
| **Workload principal** | One application in one environment, acting as itself | Made by EHOS with the first deployment in that environment that asks to read the people directory or to send mail ([D-140](../../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)), or at the application's first request to exchange a signed-in person's credential there ([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)) | Read the people directory and ask what people may do in the application, each as far as a people agreement allows; send mail, as far as a mail agreement allows; present a signed-in person's credential, exchanged, for that person to grant or revoke a role their grant rule names, which is their act and never its own; it can be bound no role |
| **Deployment identity** | An application's pipeline in one GitHub repository; an application may trust several | Made with a trust in that repository | Register that application's builds, and deploy it to its ephemeral environments, for the person who started the run; it can be bound no role |

A person signs in, to the console, to `ehosctl` and to applications, through EHOS
([signing in to an application](application-sign-in.md)). The other kinds prove who they are with a
key or a token of their own ([credentials and keys](credentials-and-keys.md)).

## A person

Nobody joins EHOS by signing up ([D-35](../../adr/0035-people-join-by-invitation.md)). A person
exists because someone invited them: anyone who manages people, in the console or through the API,
or the installation administrator, with a command run on the server ([D-37](../../adr/0037-principals-share-one-key.md)). While nobody administers the whole platform, the first person invited from
the server becomes it. A person may also be brought in through an application, by someone whose
grant rule there lets them give a role ([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)): EHOS invites them with that role alone, and their
sign-in link goes only by mail, never through the application.

A person from outside the company who comes to one application by themselves is not a principal of
EHOS. That application keeps them as an account, and acts for the account as its own `:system`
actor ([D-242](../../adr/0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md)). Someone in the company may still invite that person, which makes a new identity
in EHOS, and the account stays the application's. No application keeps such accounts yet.

A mailed invitation, and a reset of a forgotten password that the person or a people manager
asks for, each come as a link of their own that sets a password ([D-163](../../adr/0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md)).
After it, a person who may not open the console is taken to their application, and sees a page of
EHOS's only to choose between applications or to learn there is none. A link handed to someone
other than the person, by an inviter without mail or by the command on the server, is a short
sign-in link that sets no password. A reset link goes only to the person, and their password signs
in until they set a new one.

Inviting into the installation a person brought in through an application asks the inviter
first, in the console, the API and `ehosctl`: the invitation lets them open the console and ends
the link the application sent. A people manager can instead have EHOS mail that application's link
again: it lands in the same application, binds nothing and ends no link ([D-207](../../adr/0207-an-invitation-into-the-installation-of-a-person-an-application-brought-in-asks-first-and-a-people-manager-may-mail-the-application-s-link-again.md)).

The command on the server is not checked against anyone's role bindings ([D-47](../../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). It works
at any time and for anyone not disabled: for a person who has already joined, it prints a link that
signs in as them. The invitation is recorded, under no principal, as coming from the server; what
is done through the link is recorded as that person. It is the way back in for an
installation whose administrators are locked out, and it is the reach the installation
administrator has over every person. The [people directory](people-directory.md) says who may list and manage them.

The installation administrator is the person who runs the installation's server, with the server's
own access rather than with roles in EHOS. In EHOS's words, operator never names that person:
it names the role in which EHOS's image reads EHOS's cluster objects and produces the cluster's own
([D-109](../../adr/0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md)).

A person is **disabled**, never deleted. A disabled person holds nothing: their role bindings stay
in the record but grant nothing, their sessions in the console end, and EHOS's API refuses their
next call. No new role is bound to them while they are disabled
([#714](https://github.com/EmpoweredHouse/eh-os/issues/714)). Enabling them again restores what
the role bindings grant. The last person who administers the whole platform can be neither
disabled nor unbound.

## An agent

An **agent** is a principal a person owns, bound roles as a person is
([D-07](../../ADR.md#d-07)). Its rule is that it never gains beyond its owner
([D-47](../../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). EHOS checks this twice:

- **when a role is bound to it**, which is refused if the role grants what the owner does not hold,
  and refused as no one while its owner is disabled
  ([#726](https://github.com/EmpoweredHouse/eh-os/issues/726));
- **whenever its authority is asked**, so that what the owner loses later, the agent loses with it,
  and an agent of a disabled owner holds nothing. Its role binding stays, marked as beyond its
  owner.

What runs today departs from this: no agent is issued a credential yet, so an agent is recorded and
bound roles but does not act.

## An application acting as itself

A **workload principal** is one application in one environment acting for nobody but itself
([D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
Its authority does not come from role bindings: no role can be bound to it. The same holds for a
[recipient](recipients.md), which is planned. What a workload may do is read the people directory
and ask which people hold capabilities of its own there, each only while a person who manages people
agrees, as the [people directory](people-directory.md) describes, and send mail, only as far as a
mail agreement allows ([mail an application sends](application-mail.md)). It cannot be disabled; its agreements are
withdrawn instead. It also carries, for a minute, the credential of a person signed in to it,
exchanged so that the person may grant or revoke a role their grant rule names
([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)):
EHOS checks the person's own role bindings and the rule, and what is granted is theirs. A role
binding made from an environment template is no rule to grant by, though it still gives its role's
capabilities
([D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md),
[#1359](https://github.com/EmpoweredHouse/eh-os/issues/1359)).

## A pipeline that deploys

A **deployment identity** lets an application's pipeline deploy without a stored secret
([D-110](../../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)). A person who may both deploy the application and manage its role bindings trusts
one GitHub repository; a run in it exchanges GitHub Actions' token for a credential. That credential
acts for the person who started the run, whose GitHub account is linked to them. They prove the
account by signing in with GitHub, alone, and no one confirms it ([D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)).
The credential reaches only the application's ephemeral
environments, and only while that person, not disabled, may deploy the whole application, so it
never holds what they do not
([D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)). How it deploys is
[a deployment's own identity](../operation/deployment-identity.md).

What runs today: the application template's pipeline acts as one where its repository's trust
accepts the run, as [a deployment's own identity](../operation/deployment-identity.md) says. A
person links an account by sign-in, from the console or with `ehosctl github link`. A link that a
people manager confirmed before holds until the installation's GitHub App first answers, and nothing
but that confirmation checked that the account was the person's.

## What holds

- What a principal does is recorded under that principal's id. What EHOS does on its own, and what
  the installation administrator does from the server, is recorded under no principal, by the way
  it came in.
- Nobody gains through an invitation, an agent or two changes made at once
  ([D-47](../../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)): an inviter in the console, where the installation sends no mail, is handed a person's sign-in link only if they
  could have bound every role binding that person holds, and every change to role bindings,
  invitations and disabling waits for the one before it.
- No principal names itself: who acts is always taken from a credential or a session EHOS issued,
  never from what a request says.

## What is not designed

When one principal acts for another, a person through an application that calls a second one for
example, nothing says how that is authorised nor that the record names both
([G-3](../../ADR.md#g-3)). Two cases are decided: the deployment identity, for deploying and registering builds only,
and a person granting or revoking through their application ([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)), for giving and taking back a role their grant rule names, each
recorded with both names.

How a stranger who needs a role of the company signs in, and whether one account can reach several
applications, stays open ([G-3](../../ADR.md#g-3)).

Nor does anything say how EHOS or an application proves who it is to a system the company already
runs outside the installation: every principal and credential here governs a call coming in
([G-13](../../ADR.md#g-13)).

Part of [Authority](../authority.md).
