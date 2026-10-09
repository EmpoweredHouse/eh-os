---
status: accepted
date: 2026-10-09
decision-makers: [Emil]
consulted: [D-64, D-68, D-70, Stage 9's closing test (#198), RFC 8707]
---

# D-88 · A sign-in's granted set is the client's own application and every application whose side agreed, whether or not the authorization request names them

Amends [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md), "The flow" and the
code exchange naming no `resource`, and the order
[D-70](0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)
relies on. D-64 and D-70 stay in force for everything else.

## Context and problem statement

D-64 makes a sign-in's **granted set** the client's own application and the applications its
authorization request names as `resource` (RFC 8707); a later token request may get a credential
only for an application in it. The browser-session Plug in `eh_os_contract_auth` (Stage 9's step 6)
names none: its authorization request carries no `resource`. So the granted set is always the
client's own application alone, and a page's request for another application's credential
(`EhOsContract.Auth.Session.credential/3`) is refused `invalid_target` even after that
application's side agreed (D-70). Stage 9's closing test (#198) found it: `ledger`'s pages were
refused `journal`'s credential before `journal` agreed, as they should be, and after it as well.

Having the Plug name every application it is given does not work either. A workload is given
`EHOS_SIGN_IN_APPLICATIONS` at start (D-68), with every application its `ehos.yaml` declares, agreed
or not, and D-70 deliberately does not hold the deployment, or restart it, until the other side
agrees. An authorization request naming an application not yet agreed is refused `invalid_target`
as a whole (D-64), so naming them all would stop every person signing in to the client's own pages
until each named application agreed.

## Decision drivers

- A person signs in to an application's own pages whatever the other applications decided.
- An application's side keeps the decision about who gets credentials for it (D-70); nothing the
  client sends widens that.
- One place decides the granted set, so the client library and EHOS cannot drift apart again.
- No restart of a workload when an agreement is given or withdrawn (D-56, D-70).

## Considered options

1. **EHOS puts every agreed application in the granted set**, named or not.
2. **The Plug names every application it is given, and EHOS narrows** the granted set to the agreed
   ones, recording the others, instead of refusing the sign-in.
3. **The operator gives a workload only the agreed applications**, and the Plug names them.

## Decision outcome

Chosen option: **"EHOS puts every agreed application in the granted set"**, decided by the user on
9 October 2026, because it changes one function of EHOS, needs no new version of
`eh_os_contract_auth`, and keeps the agreement the only thing that widens what a client's pages
may get.

- The **granted set** of a sign-in is the client's own application, the applications its
  authorization request names as `resource`, then every other application in the client's
  `resources` at the authorization request (D-70: declared by the deployment in force and agreed
  on its side), in the order of their audiences, `<application>/<environment>`.
- An authorization request may still name applications as `resource`. Each must be in the
  client's `resources`, or the request is refused `invalid_target` and recorded, as D-64 says.
- Who may sign in is unchanged: a person needs a role in the client's own application or in one
  the request names (D-64, FM-16), not in any application of the granted set. Someone with a role
  only in an agreed application the request does not name is refused at EHOS, and recorded, as
  before; their sign-in would give the client's pages nothing of their own.
- At the **code exchange** without `resource`, the credential is for the client's own
  application, or, where the person holds no role there, for the first application the
  authorization request named where they hold one, as D-64 says; never for an application only
  this record put in the granted set, even when a role was removed since the code was issued. The
  code keeps the requested set for it.
- An agreement given after a person signed in is in their granted set from their next sign-in at
  EHOS. A withdrawal still takes effect at the next authorization request, code exchange or
  renewal (D-70).

### Consequences

- Good, because pages get another application's credential as soon as its side agreed and the
  person signs in again, with nothing for the application or its library to change.
- Good, because what a client's pages may ask for is decided by EHOS alone, from what the client's
  deployment declares and the other side agreed.
- Bad, because a sign-in's granted set, and so its refresh tokens, cover every agreed application
  even when the pages never call some of them. Mitigation: each credential is still one audience,
  issued only where the person holds a role, and recorded.
- Bad, because an agreement withdrawn and given again counts for the sign-ins that had it before
  the withdrawal, without signing in again: their granted set still names it, and the client's
  `resources` hold it again. Mitigation: the same held under D-64 for a sign-in that named it, and
  the side that agrees again decides it knowingly.
- Neutral: the audit record of an allowed sign-in (`granted`) names every agreed application, not
  only what the request named. Its size is bounded by the applications the client's `ehos.yaml`
  declares.
- Neutral: it departs from RFC 8707's reading in which the request's `resource` bounds the grant;
  RFC 8707 leaves the authorization server's policy for a request naming none to it.

### Confirmation

- `test/cluster/browser_sign_in_test.exs` (#198, D-70): `ledger`'s pages are refused `journal`'s
  credential before `journal` agreed, and get it after, with no `resource` in the authorization
  request.
- `test/ehos_web/sign_in/authorize_test.exs`, "the granted set": a code issued without `resource`
  holds the client's own application and every application in its `resources`; a person with a
  role only in another of them is refused unless the request names it; a `resource` outside them
  is still refused `invalid_target` and recorded.
- `test/ehos_web/sign_in/token_test.exs`: an application agreed after the sign-in is refused
  `invalid_target` at its renewal, and granted from the next sign-in; a code exchange or renewal
  naming an address outside `resources` is refused `invalid_target`.

## Pros and cons of the options

### EHOS puts every agreed application in the granted set

- Good, because it is one change in `Ehos.SignIn`, and no client library has to know which
  applications agreed.
- Good, because a person signs in to the client's own pages before any other side agreed.
- Bad, because the granted set is wider than the pages may need (above).

### The Plug names every application it is given, and EHOS narrows

- Good, because it keeps D-64's model, in which the request names what it wants.
- Bad, because it changes two repositories and needs a new `eh_os_contract_auth` in every
  application, while giving the same granted set as option 1 whenever the Plug names them all.
- Bad, because an authorization request naming an application the client may not have is then
  answered by narrowing, not by RFC 8707's `invalid_target`, for every client.

### The operator gives a workload only the agreed applications

- Good, because the client's configuration is then exactly what it may use.
- Bad, because a workload is given its variables at start (D-56): every agreement and withdrawal
  would restart the client's workload, which D-70 chose not to do.
- Bad, because it still needs the Plug to name them, a change in `eh_os_contract_auth`.

## More information

Decided under #198, Stage 9's closing test, which found it.

Revisit if pages that call many applications need narrower sign-ins than every agreed one: then
the request's `resource` would bound the granted set again, within the agreed applications, and
the Plug would name what its pages call.
