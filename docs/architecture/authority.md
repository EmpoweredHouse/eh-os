# Authority

Who may do what in EHOS: the principals that act, the roles they are bound, the credentials they
carry, and where a request that is not allowed is refused.

A company that runs its applications on EHOS decides access in one place. Each application says
what can be done in it, as capabilities and roles generated from its contract. People who may decide
access bind those roles to people, for one application in one environment. Everyone the company
lets in signs in through EHOS, and every application decides each call from a short credential
EHOS signed, without asking EHOS again. A person who comes to one application by themselves holds
an account of that application instead
([signing in to an application](authority/application-sign-in.md)).

![Who acts, on the left: a person, a deployment identity and a workload principal; EHOS's governance plane in the middle, with its OpenID Connect provider issuing credentials, the role bindings, and its console and API; an application on the right, whose ehos_contract_auth checks the credential; numbered connectors for what each one presents to which](img/authority.svg)

The picture leaves out agents, AI assistants, the mail an application sends and the role `ei`,
which is planned ([what leaves to a recipient](authority/recipients.md)).

## How it holds together

- **Authority comes from role bindings, never from the caller.** A request never says what it may
  do. EHOS works it out from the role bindings in force: at each call for its own console and API,
  and when it issues a credential for an application
  ([D-31](../adr/0031-roles-and-the-union-credential.md)).
- **An application decides alone.** A credential names one application in one environment and the
  capabilities its holder has there. The application checks it with EHOS's public key and refuses
  in its engine what it does not allow, so it keeps deciding while EHOS is down, until the
  credentials it holds expire
  ([D-34](../adr/0034-verifier-in-ehos-contract.md),
  [D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **A credential is short, and renewed.** It lasts ten minutes, and each renewal is decided again.
  That, give or take the application's clock, is how long a removed role binding may still be
  honoured by an application
  ([D-33](../adr/0033-credential-format-and-keys.md)).
- **Nobody gains through someone else.** An agent never holds beyond its owner, an inviter in the
  console hands out nothing they could not bind, a platform role is bound only by someone who holds
  what it grants, a person granting through their application gives only what their grant rule
  there names ([D-112](../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)), and changes to role bindings are made one at a time
  ([D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
- **Machines are principals too, with narrow reach.** An application acting as itself reads only
  the people directory, asks what those people may do in it, each as far as a people agreement
  allows ([D-259](../adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)), and sends mail only as far as a mail agreement for its environment allows
  ([D-140](../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)), and carries a signed-in person's credential only for that person to grant
  or revoke under their grant rule; a pipeline deploys only to its application's ephemeral environments.
  Neither can be bound a role.
- **What EHOS decides is recorded.** Every change, allowed or refused, and the reads it refuses,
  under the principal that asked ([D-39](../adr/0039-audit-record-of-platform-decisions.md)).

## What it does not protect against

The governance plane holds the key that signs every credential. A governance plane that is
compromised can act in any application as any person
([D-104](../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)),
and so can whoever reads that key from the cluster. The installation administrator, who holds the
cluster's own access, can do the same, and can sign in from the server as any person not disabled.
Only the invitation is recorded, under no principal; what they then do is recorded as that person
([who can act](authority/principals.md)).
The network does not refuse one business application calling another; the call is decided where it
arrives. A [utility service](application/workload-kinds.md) checks no credential. Only a
network rule guards it, and admits the applications whose service agreement holds
([D-175](../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
`test/cluster/utility_service_test.exs`). [Where a permission stops something](authority/enforcement-points.md) lists each place a
refusal happens and what none of them covers.

## Concepts

<!-- generated: area authority -->

| Concept | Maturity |
| --- | --- |
| [Who can act](authority/principals.md) | Built |
| [Roles, capabilities and role bindings](authority/roles-and-capabilities.md) | Built |
| [Credentials and the keys that sign them](authority/credentials-and-keys.md) | Built |
| [Signing in to an application](authority/application-sign-in.md) | Built |
| [A second factor at sign-in](authority/second-factor.md) | Building |
| [The people directory](authority/people-directory.md) | Built |
| [Mail an application sends](authority/application-mail.md) | Built |
| [Reaching applications from an AI assistant](authority/assistants.md) | Built |
| [What leaves to a recipient](authority/recipients.md) | Planned |
| [Where a permission stops something](authority/enforcement-points.md) | Built |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, its page says how.

## Where the rest is

- What a refusal says to a person: [refusals.md](../refusals.md).
- The people API: [people-api.md](../people-api.md).
- `ehosctl`'s commands for people, role bindings and signing in: [ehosctl.md](../ehosctl.md).
- The verifier inside an application: ehos_contract's `ehos_contract_auth`.
