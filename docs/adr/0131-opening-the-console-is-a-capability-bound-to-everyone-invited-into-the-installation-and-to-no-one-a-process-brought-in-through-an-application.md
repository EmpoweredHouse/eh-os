---
status: accepted
date: 2026-10-21
decision-makers: [Emil]
consulted: []
---

# D-131 · Opening the console is a capability, bound to everyone invited into the installation and to no one a process brought in through an application

*Amended by [D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md) (accepted, 6 November 2026):* a log-in that returns nowhere takes a person who may not open the console to the application their invitation was made for, or to their one application, so the bare page is what they get after a sign-in only to choose between applications or to learn there is none; it still answers a console address, and no longer names the console.

*Amended by [D-206](0206-an-invitation-into-the-installation-of-a-person-an-application-brought-in-asks-first-and-a-people-manager-may-mail-the-application-s-link-again.md) (accepted, 27 November 2026):* an invitation into the installation of a person a process brought in through an application waits until the inviter confirms it, and a people manager may instead mail that application's invitation link again, which binds nothing.

Amends three records:

- [D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md): its "everyone else sees only their own access in the console" now holds for those who
  may open the console and hold no platform capability; a platform capability still opens the
  environments and resources;
- [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md): an invitation binds a role, and its rule for handing over a link leaves that role out;
- [D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md): who may sign in to `ehosctl`.

## Context and problem statement

[D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)
let everyone with an account open the console. Someone without a platform capability sees only
their own access there: My roles, Credentials, My activity, the `ehos.yaml` check and their
settings. D-82 considered a capability of its own for that, and rejected it on its driver 4: *no
new role to bind for the ordinary case*. A company with hundreds of employees must not bind each
one something just to see the console. At the time, everyone in EHOS was invited by someone who
manages people ([D-35](0035-people-join-by-invitation.md),
[D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)).

[D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)
changed who comes in. A person holding an application's role whose rule names another can grant
it through that application, and a new address registers a person. So a process now brings people
into EHOS:

- an accounting firm's accountant brings in a client's representative;
- a clinic brings in a patient;
- a buyer brings in a supplier.

They are not the company's employees, and nobody decided to let them into EHOS itself. Since the
first installation that grants this way went into use (#719), they sign in to the one application
they were brought into. They can also open the console at the same address, mint API credentials
there, and read EHOS's vocabulary. #830 and #832 made the pages of an application's sign-in bare,
so such a person no longer meets the console on the way in and out. They can still reach it
deliberately, and land on it after a log-in whose application sign-in had expired (#830).

The question is not whether D-82 was wrong for employees. It is whether the console should be
open to people the company never decided to let into EHOS at all. Decided under #831.

## Decision drivers

1. **Nobody a company did not let into EHOS sees EHOS.** A person brought in through an
   application uses that application; the console, its words and its credentials are not theirs
   ([D-31](0031-roles-and-the-union-credential.md)'s least privilege, D-82's driver 1).
2. **No new role to bind for the ordinary case** (D-82's driver 4). An employee invited into the
   installation opens the console, as today, with nothing more to bind.
3. **What opens the console is visible and revocable.** It can be read on the bindings page and
   in the audit, and taken away like any other binding, not inferred at each request from how
   someone came in.
4. **The console and `ehosctl` agree** ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)): whoever may not open the console does
   not get there through the terminal either.
5. **A person without the console still has a home.** It lists the applications they can open
   (D-82's My roles links), and their account settings.

## Considered options

1. **A capability to open the console, bound by default** to everyone invited into the
   installation, and to no one a grant brought in.
2. **The console for people the company let in**, decided at each request from how a person came
   in: someone an administrator invited keeps D-82's "Your access"; someone EHOS registered
   through a grant does not. No binding.
3. **No console for anyone without an EHOS capability**, whatever their application roles (D-82's
   option 2 turned around).
4. **A per-installation switch** that turns the console off for everyone without a platform
   capability.

## Decision outcome

Chosen option: **"A capability to open the console, bound by default"**. It meets driver 1
without breaking driver 2: the default binding is what keeps the ordinary case free. Unlike
option 2, it rests on a binding anyone can read and remove (driver 3), not on history read at
every request.

1. **A capability, `ehos.console.use`**: open the console and its pages, at the whole platform
   only. Every other EHOS capability implies it, as `ehos.people.manage` implies
   `ehos.people.read` (D-80). Whoever holds any EHOS role opens the console without a second
   binding, and an administrator or operator never lacks it.
2. **A role, `ehos.member`**, holding `ehos.console.use` alone, bound at the whole platform only,
   like `ehos.people_reader`.
3. **Who is bound `ehos.member`, and when:**
   - An invitation into the installation binds it, in the same decision as the invitation. This
     covers the console's and the API's `person.invite` (`ehos.people.manage`) and the release
     command that invites a person. Inviting someone already bound binds nothing again.
   - D-47's rule for an invitation without mail hands the link over only if the inviter could have
     bound each of the invitee's bindings. That rule leaves `ehos.member` out, since an invitation
     binds it anyway. "A new person has no binding" becomes "a new person holds only
     `ehos.member`". The invitation's own binding ends none of the sign-in links D-47 ends when a
     role is bound to someone who has not joined: the link the invitation makes comes after it.
   - A grant through an application (D-112) never binds it, whether it registers the person or
     names someone who exists. A person who holds it already keeps it.
   - Anyone who may bind roles at the whole platform may bind or remove it on the bindings page and
     through the API, like any other role, and the binding is recorded as any other is.
4. **Everyone already on an installation**, when the release that brings this runs, is bound
   `ehos.member` by a migration, except people a grant brought in. Those are the people with an
   allowed `role_binding.grant` naming them and no allowed `person.invite` naming them; the audit
   record ([D-39](0039-audit-record-of-platform-decisions.md)) is the only place that says how a
   person came in. The migration's binding is recorded, naming the release as the actor, as the
   release command's invitation is.
5. **Without `ehos.console.use`:**
   - Every console page answers one bare page, in #830's style: no console navigation, no EHOS
     vocabulary. It says the account has no console, lists each application environment the person
     holds a role in that serves pages, with a link to its address (what D-82's My roles linked),
     and links their settings. The refusal is recorded as `page.open` refused, as any page's is.
   - Their settings (email, password, sign-in links, name) stay theirs, drawn on the same bare page.
   - A log-in at EHOS that returns nowhere lands on that page, not the console's home.
   - Credentials are not minted for them through the console or the API.
   - `ehosctl login` (the terminal's sign-in, D-89) is refused at the authorization endpoint and
     recorded, as a disabled person is. D-89's "any person EHOS knows and has not disabled, a role
     bound or not" becomes "any such person who holds `ehos.console.use`". `ehosctl roles` still
     works for someone who holds nothing else.
   - Signing in to an application ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md))
     is unchanged: it needs a role in the application, not the console.
6. **With it**, D-82 holds unchanged: My roles, Credentials, My activity, the `ehos.yaml` check
   and settings, and the platform's pages only with a platform capability.

### Consequences

- Good, because a person a process brought in sees EHOS only as the sign-in page of their
  application, and their account on a bare page. The company never let them into the console, and
  now they cannot open it.
- Good, because employees notice nothing: their invitation and the migration bind the role, and
  every other EHOS role implies it.
- Good, because a company can close the console to someone, an employee included, by removing a
  binding, and the record shows who did.
- Bad, because an invitation now binds a role, which D-47 kept apart: "an invitation already gives
  nothing". Mitigation: the role gives only what D-82 gave every account, nothing that changes the
  platform. The inviter holds `ehos.people.manage`, which implies `ehos.console.use`, so the
  invitation hands nothing the inviter does not hold, which is D-47's reason for its rule.
- Bad, because a person brought in through an application can no longer sign in to `ehosctl`,
  which D-89 allowed. They had no use for it: the terminal reaches EHOS's API and applications as
  the console's Credentials page does, which they may not open either.
- Bad, because the migration reads history to decide who is bound. An account made before the
  audit record existed, or by a path that recorded neither row, is bound, which is D-82's
  behaviour for them. A wrong guess is fixed by one binding, either way.
- Bad, because an employee who is also brought in through an application keeps the console only
  through their invitation's binding. Someone a grant brought in first, whom an administrator later
  means to let in, has to be bound `ehos.member` explicitly: an invitation of someone who has joined
  sends nothing (D-35).
- Bad, because one more capability joins the catalogue that D-82's test keeps split between
  platform and other capabilities. `ehos.console.use` is not a platform capability; it joins the
  explicit exclusions.
- Neutral: applications are unaffected; their sign-in, credentials and grants are decided as
  before.

### Confirmation

To be written with the code, as tests:

- A person invited from the console, through the API or by the release command holds
  `ehos.member`. A person a grant registered does not, nor does a person a grant names who did not
  hold it. A person who held it keeps it.
- A person without `ehos.console.use` is answered the bare page at every console route. The page
  lists their applications' addresses and links their settings, and each refusal is recorded as
  `page.open` with `missing_capability`. They are refused credentials through the API and the
  terminal's sign-in, and still sign in to an application where they hold a role.
- A person holding any EHOS role, and no `ehos.member`, opens the console.
- Without mail, a people manager who may not bind roles can still invite again someone who holds
  only `ehos.member` (D-47).
- `ehosctl login` is refused, and recorded, for a person without `ehos.console.use`, and
  `ehosctl roles` works for one who holds only `ehos.member` (D-89).
- The migration binds `ehos.member` to everyone but those with an allowed `role_binding.grant` and
  no allowed `person.invite` naming them, and records each binding.
- D-82's catalogue test still passes, with `ehos.console.use` among its explicit exclusions.

## Pros and cons of the options

### A capability, bound by default

- Good, because who opens the console is a binding, visible, audited and revocable.
- Good, because the ordinary case needs nothing bound by hand.
- Bad, because an invitation now binds something, and a migration must decide it for people
  already there.

### Decided from how a person came in

- Good, because nothing is bound and nothing migrates.
- Bad, because access hangs on history read at every request. Nobody can see or change it on the
  bindings page, and an administrator cannot open the console to someone a grant brought in
  except by inviting them again, which sends nothing to someone who has joined.
- Bad, because "how they came in" is only in the audit record, which was never meant to be read on
  every page.

### No console without an EHOS capability

- Good, because there is nothing new to bind or keep.
- Bad, because every employee who uses only applications loses My roles, their list of
  applications and My activity, D-82's point for them, and would need an EHOS role bound just to
  get them back: driver 2 broken for the ordinary case.

### A per-installation switch

- Good, because a company that wants its staff to see "Your access" keeps it.
- Bad, because it is all or nothing. An installation with both employees and clients, the case
  that raised this, has to choose between showing clients the console and hiding it from
  employees.

## More information

Decided under #831, after #830 and #832 made the pages of an application's sign-in bare. The
discussion is on the issue.

The rows of D-47, D-82 and D-89 in [the index](README.md) say "amended by D-131". The
architecture's pages on roles and capabilities and on the people
directory (`docs/architecture/authority/`) change with the code.

Revisit if people a process brings in come to need EHOS itself: for example, to see what was done
in their name across applications. My activity could then become a bare page of its own, rather
than a reason to open the console.
