---
status: accepted
date: 2026-12-18
decision-makers: [Emil]
consulted: [D-212, D-236, D-247, "RFC 8628", "the license server's staff-first plan and its red team"]
---

# D-251 · An installation registers on a page with no account, under a company name it declares, and asks for Enterprise with a request it signs

*Amended by
[D-254](0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
(accepted, 20 December 2026, not built yet):* the promises of a decision in 2 days and of a license
in 1 day become internal targets. A release from the one that builds D-254 on does not show them; an
earlier release keeps showing them on its License page as times EmpoweredHouse promises, until it
upgrades; the state of a request gains `terms_agreed`, and keeps `decide_by` and `license_by` while
a supported release needs them.

*Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)), chosen by the process owner in [ehos_license#115](https://github.com/EmpoweredHouse/ehos_license/issues/115):* the registration
link no longer counts only in the browser that filled the page. In another browser, it first shows
the installation's identifier and the company's name, and asks the person to compare the identifier
before they confirm or refuse. A stranger who types a victim's email on the page is now held back
only by that comparison, which the person can skip: harder, not impossible. "Registration",
"Consequences" and "More information" say what a stranger gets, and what was rejected.

*Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)), chosen by the process owner in [ehos_license#97](https://github.com/EmpoweredHouse/ehos_license/issues/97):* the
Enterprise page asks for no contact. An issuer writes to the email of the registration that the
request was asked under, to which the registration link was sent. The license server keeps no
contact, so it has less personal data to keep and to erase. "Decision drivers", "Registration",
"Asking for Enterprise", "Personal data", "Consequences", "Confirmation" and "More information"
say what changes.

*Amended on 22 December 2026 ([#2773](https://github.com/EmpoweredHouse/eh-os/issues/2773)), chosen by the process owner:* the Enterprise page shows
no installation identifier, as the license server built it: the token proves the installation.
The amendment of 20 December 2026 named that comparison as what limits a stolen address of the
page. "Consequences" now names what does.

*Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)), chosen by the process owner:* an issuer closes an
Enterprise request under a registration with no email on record, and the administrator registers
again (built, [ehos_license#132](https://github.com/EmpoweredHouse/ehos_license/pull/132)). An administrator can replace the registration's email on the Enterprise page with no
erasure (parked on 22 December 2026, [ehos_license#129](https://github.com/EmpoweredHouse/ehos_license/issues/129)): a link proves the new address, the old address is told and can
refuse, and the new one takes effect after 7 days. Until it is built, the administrator changes
the address with **Register again**, which keeps the licenses. "Asking for Enterprise",
"Personal data", "Consequences", "Confirmation" and "More information" say what changes.

## In short

Today a person must make an account on EmpoweredHouse's web site before an installation of EHOS
gets its free license. Most administrators use the command line, and do not need the site. Under
this decision, the administrator starts registration in EHOS as before. On one short page, they
type the company name and an email, and accept the terms. Then they click a link that
EmpoweredHouse sends. The installation then gets its free license. To ask for a paid license, the
administrator sends a request from EHOS. EHOS shows the progress of the request. The company name
is what the person typed, so EmpoweredHouse checks the legal name before it issues a paid license.

## Context and problem statement

Amends
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
in two places: how a person gets and changes a license, and what the license server keeps of a
person.

D-212 has the person sign up or sign in at `get-license.empowered.house`, enter the code, and
choose CE. The [licensing protocol](../licensing-protocol.md) takes the company's name, a
license's `org`, from that account, "so a code that a stranger sends does not give a license in
the name of another company". A person who buys EE does so on the same site. The license server,
`EmpoweredHouse/ehos_license`, was built that way: customers' accounts, their sign-in, their pages,
and staff pages under `/staff` on the same public host.

The server's production is deployed and empty. Its staff-first plan (in `ehos_license`,
`docs/plans/2026-12-18-staff-first.md`, not yet merged) makes it EmpoweredHouse's back office
first, behind EHOS's sign-in, with no customer accounts. Two facts make the accounts cost more than
they give. A CE license turns nothing on (D-212), so an account that vouches for `org` protects
nothing that a CE license holds. And an EE license needs a check of the company anyway, which an
account does not make. The red team of that plan found that D-212 and the protocol describe the
account (its finding R2), and that the first design changed a protocol that eh-os 0.42.0 and
`ehosctl` 0.72.0 already ship (R1). This record keeps that protocol and describes the new flow
before the server builds it.

## Decision drivers

- The registration that eh-os 0.42.0 and `ehosctl` 0.72.0 ship keeps working: the device
  authorization grant and its examples do not change.
- Registration stays a few clicks, and needs no account and no password.
- The license server never registers an installation under an email address that nobody
  controls.
- Every EE license names a company that EmpoweredHouse checked.
- EHOS knows that it asked for Enterprise, and shows how the request progresses, so a promise
  counts from when the request arrived, not from when someone reads a mail.
- Each promise starts once the company has done its part, so a company that answers late does
  not make EmpoweredHouse break it, and a company that is ready is not kept waiting.
- The installation sends as little as it can about the company's people: at most one contact
  email, when a person asks for Enterprise.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* no contact email: a request for Enterprise adds no
  personal data to the registration's.

## Considered options

1. An anonymous page at the address of the device authorization grant, with the email proved by a
   link; Enterprise asked by a request the installation signs
2. Customers' accounts, as D-212 says
3. The company name, the email and the terms sent by the installation in the device authorization
   request
4. Enterprise asked on a public form on the license server, confirmed by a link

## Decision outcome

Chosen option: **"An anonymous page at the address of the device authorization grant, with the
email proved by a link; Enterprise asked by a request the installation signs"**, because it keeps
the protocol that is already shipped, needs no account, and still checks every company before it
gets an EE license.

### Registration

- The installation asks for a code with the device authorization grant of RFC 8628, exactly as
  D-212 and the protocol say. The page at `verification_uri` (`/register`) needs no account.
- On the page, a person types the company's name and an email, accepts the terms, and compares the
  installation's identifier that the page shows with the console's. The license server then sends
  a link to that email. The mail shows the installation's identifier and the company's name.
- The link holds for 15 minutes and once, never after the code expires, and counts only in the
  browser that filled the page. Its click approves the registration, and the next poll of the
  installation receives a CE license, with no step by EmpoweredHouse's staff.
  *Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)):* the link counts in any browser. In the browser that
  filled the page, its click approves the registration, as before. In another browser, the
  link's first press uses nothing: it shows the installation's identifier and the company's name,
  and asks the person to confirm only if the identifier is the one their installation shows and
  they started the registration. Then **Confirm the registration** approves it, and **This was not
  me** uses the link and refuses the code. A used or expired link says so in any browser.
- The company's name is the license's `org`, as the person declared it: from 1 to 200 bytes, with
  no control or format characters, and quoted in the mail as data. The license server's staff
  see it marked "declared, not verified". Nothing links two registrations: a company may register
  several installations, with the same email or another.
- The page limits how many tries a code, an email and a client get, and registration mail has a
  cap of its own, separate from the staff's mail. The limit per code also counts refusals. A
  person who sees or guesses a code can still refuse that registration once; the administrator
  then starts again. This is an accepted nuisance, since a refusal gives that person nothing.
- A stranger can send a victim a link that carries the stranger's code (RFC 8628, section 5.4).
  The mail names the installation, but the victim has no console to compare it with, so the
  registration does not prove that the person who approved it runs the installation. Before an
  issuer accepts an Enterprise request, they ask the registration's email to read the
  installation's identifier from its console, and do not accept an answer of yes or no.
- *Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)):* a stranger can also fill the page with the stranger's
  code and a victim's email. The license server then sends the victim a real mail, with no lure
  from the stranger. The link's binding to the browser stopped this attack, since the victim's
  browser did not fill the page. The comparison in another browser only makes it harder, as
  RFC 8628, section 5.4, recommends. A victim can press **Confirm the registration** without a
  comparison, and a mail scanner that presses it twice approves with no person at all. The stranger then
  gets a CE license for the stranger's installation, under a company name the stranger typed,
  with the victim's email as the installation's address on record. That is the address an erasure
  is asked from, and the one an issuer writes to for an Enterprise request with no contact. An EE
  license still needs an issuer, who confirms the contact first. The victim can choose **This was
  not me**, and the limits per email bound how many such mails one address gets.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* an Enterprise request names no contact, so an issuer
  always writes to that address, and asks it for the installation's identifier before an EE
  license.

### Asking for Enterprise

- An installation asks for Enterprise with a request signed by its own key, from the console's
  License page or with `ehosctl license request-enterprise`. The request carries the company's
  legal name, its country, and a contact email, which is the registration's email when the request
  names none. The license server checks that the contact is an email address, not that its owner
  asked; an issuer confirms it with its owner, and agrees the terms only with an address they have
  tied to the legal name.
  *Amended on 20 December 2026 ([#2710](https://github.com/EmpoweredHouse/eh-os/issues/2710)),
  accepted by Emil:* the installation no longer sends the request. "Ask for Enterprise", on the License
  page or with `ehosctl license request-enterprise`, opens a page of the license server,
  `<license server>/enterprise#<token>`. The token is a JWT that the installation's key signs
  (`typ` `ehos-enterprise-page+jwt`, `aud` the license server's address followed by
  `/enterprise`, an `exp` at most 600 seconds after its `iat`, a `jti` that the license server
  accepts once), so whoever opens the page administers the installation. EHOS signs it only for a
  person who holds `ehos.license.manage`. The page shows the company name of the registration as
  the legal name, and asks for the country, the address, an optional tax number and an optional
  contact: the invoice needs the address, and the registration never asked for a country. The
  person sends the request there, and the license server records it for the installation. The
  signed request message, its refusals and the fields EHOS kept of the last request it sent go.
  The state of the request still comes in each answer to a report, unchanged. The token is in the
  fragment of the address, so no log and no `Referer` carries it.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)), chosen by the process owner in [ehos_license#97](https://github.com/EmpoweredHouse/ehos_license/issues/97):* the page
  asks for no contact. It says that EmpoweredHouse writes to the registration's email, and shows
  that address masked when one is on record. An issuer writes to that address, and agrees the terms only with an address
  they have tied to the legal name. If another person of the company handles the terms, the person
  who registered forwards the mail. The license server keeps no contact.
- The license server answers with the state of the request, and every answer to a report carries
  it, so the License page and `ehosctl license show` show it. The EE license arrives in the answer
  to a report, as every license does.
- EmpoweredHouse promises a decision within 2 days of the request: an issuer checks the legal
  name and the country, and accepts the request or closes it. The confirmations of the identifier
  and the contact come after the decision and before the terms are agreed, so they run on the
  company's time, not inside a promise. Once the company and EmpoweredHouse
  agree the terms, such as a signed agreement or a payment, EmpoweredHouse promises the EE license
  within 1 day. Signing it takes a founder one command; the days go to the check and the terms,
  which depend on the company too.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* there is no contact to confirm. An issuer asks the
  registration's email for the installation's identifier, as "Registration" says; a click on the
  link does not prove who runs the installation.
  *Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)), chosen by the process owner:* if the registration has no
  email on record, as one from before the license server kept emails, an issuer closes the
  request, and says to use **Register again** on the License page. That keeps the licenses the
  installation holds. The administrator then asks again. The new registration's email is proved
  by its link, and the issuer asks it for the identifier.
- An issuer closes an accepted request whose terms are not agreed within 30 days of the decision,
  and any request still open 30 days after its last promise passed. This is not a promise to the
  company, so the state carries no time for it.
- The EE license's `org` is the legal name checked.
- An installation has at most one open request. It may ask again once its request has an EE
  license or is closed.
  *Amended on 19 December 2026 ([#2690](https://github.com/EmpoweredHouse/eh-os/issues/2690)):*
  an installation that holds an EE license in force may ask too, and its request asks for the
  next period: an issuer issues an EE license whose `nbf` is the `exp` of the last EE license the
  installation holds, so the periods follow each other with no gap. The License page offers the
  request as before and says it asks for the next period. The license server refuses a request
  from an installation that holds no CE license in force (`no_community_license`), and the
  protocol names the code.
  *Amended on 20 December 2026 ([#2710](https://github.com/EmpoweredHouse/eh-os/issues/2710)),
  accepted by Emil:* the page, not a refusal of the protocol, says that a request is open or that no CE
  license is in force; the protocol no longer names `no_community_license` or `request_open`.

### Personal data

- The license server keeps personal data per registration of an installation, not per person or
  company: the email, the company name and the Enterprise request's contact, and it links each
  report to the registration.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* the email and the company name; an Enterprise
  request keeps no contact.
- Only an issuer erases a registration, on a request from the email on record or confirmed from
  it. The page warns when the installation holds an EE license. Erasure revokes the installation's
  licenses and deletes what the server keeps of that registration. The installation can register
  again.
  *Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)), chosen by the process owner (not built yet, [ehos_license#129](https://github.com/EmpoweredHouse/ehos_license/issues/129)):* an
  administrator can also replace the email with no erasure. On the Enterprise page, which the
  installation's signed token opens, they type a new address, and the license server mails a link
  to it. When the link is opened, the license server mails the old address, which can refuse the
  change with a link of its own for 7 days. If the old address does not refuse, the new address
  takes the place of the old one after 7 days, and the server deletes the old one. A refusal keeps
  the old address and deletes the new one. While the change waits, an issuer does not ask the new
  address for the identifier, and does not erase on its request. No license is revoked, and an
  open request stays open. A registration with no email on record has no address to tell, so the
  page refuses the replacement there, and the administrator uses **Register again**, as for an
  Enterprise request. **Register again** is also the way out when the old address refuses every
  change.
- A person named as a contact may ask to have that address erased. An issuer deletes it from the
  request, which revokes no license.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* no request names a contact, so this erasure no longer
  exists. The registration's email is erased with the registration.

### Consequences

- Good, because the registration that eh-os 0.42.0 and `ehosctl` 0.72.0 ship works with no new
  release, and its examples stay as they are.
- Good, because an administrator registers without an account or a password, and the license server
  keeps no customer sign-in to protect.
- Good, because EHOS sees the progress of its own Enterprise request, and each promise counts from
  a moment that EmpoweredHouse controls: the request for the decision, the agreed terms for the
  license.
- Bad, because anyone can register an installation under any company's name. Accepted: a CE license
  turns nothing on, and the staff see the name as declared. Mitigation: no EE license is issued
  before an issuer checks the legal name.
- Bad, because an anonymous page can be used to guess codes or send mail. Mitigation: the limits per
  code, email and client, a mail cap of its own that alerts the staff when reached, and a code that
  ends in 900 seconds.
- Bad, because the protocol gains a message and a field that the installation must implement before
  an administrator can ask for Enterprise from EHOS. Accepted: until a release has it, the
  administrator writes to EmpoweredHouse, and the issuer issues the license as D-212 allows. An
  installation that does not know the new field ignores it.
- Bad, because the request carries a contact email, which is personal data that the installation
  sends, and which nobody checks when it arrives. Mitigation: it is optional, an issuer confirms it
  with its owner before EmpoweredHouse uses it, the license server keeps it with the registration
  and erases it with it or on its owner's request, and no report carries it.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* this no longer holds: the request carries no contact.
- Bad, because the state of a request carries a sentence that an issuer wrote, which reaches the
  console and a terminal. Mitigation: the protocol bounds it, and the installation shows each
  control or format character as a code.
- *Amended on 20 December 2026, accepted by Emil:* Bad, because a release of EHOS from before the
  amendment cannot ask for Enterprise: the license server no longer takes the signed request.
  Accepted by the process owner: no installation has asked yet. Mitigation: the administrator
  writes to EmpoweredHouse, as before a release had the request. Bad, because whoever holds the
  page's address within its 10 minutes can open the page for the installation. Mitigation: the
  token works once, the address is shown only to an administrator, and the page shows the
  installation's identifier to compare with the console.
  *Amended on 22 December 2026 ([#2773](https://github.com/EmpoweredHouse/eh-os/issues/2773)), chosen by the process owner:* the page shows no identifier,
  so there is no comparison. Mitigation: the token opens the page once, within at most 10 minutes, EHOS
  shows the address only to a person who holds `ehos.license.manage`, and an issuer asks the
  registration's email for the installation's identifier before an EE license. Whoever opens the
  page in time can send a request with wrong invoice data, which an issuer checks against the
  legal name before the terms.
- *Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)):* Bad, because a stranger who types another person's email
  becomes harder to stop rather than blocked: a stranger can have the license server mail any address, a person can confirm
  that link in another browser without a comparison, and the stranger's installation then has the
  person's email on record. A mail scanner that presses **This was not me** rather than the second
  **Confirm the registration** refuses an
  administrator's own code, and the administrator starts again. Accepted by the process
  owner ([ehos_license#115](https://github.com/EmpoweredHouse/ehos_license/issues/115)): mail often opens a link in another browser or on a phone, and the binding
  refused people who did each step right ([ehos_license#96](https://github.com/EmpoweredHouse/ehos_license/issues/96)). Mitigation: another browser shows the
  installation's identifier and the company's name and offers **This was not me**, the limits per
  email bound the mails to one address, a CE license turns nothing on, and an issuer confirms the contact before an EE
  license.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* there is no contact: an issuer asks the registration's
  email for the installation's identifier before an EE license.
- *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)), chosen by the process owner in [ehos_license#97](https://github.com/EmpoweredHouse/ehos_license/issues/97):* Good,
  because the license server keeps and erases less personal data: the registration's email, to
  which the registration link was sent, is the only address on record. Good, because a person fills one field less, and
  an issuer does not confirm a second address before they write.
- *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)), chosen by the process owner in [ehos_license#97](https://github.com/EmpoweredHouse/ehos_license/issues/97):* Bad,
  because an issuer can write only to the address of the person who registered, who may not handle
  the terms. Accepted by the process owner. Mitigation: the page shows that address masked before
  the request is sent, and the person who registered forwards the mail.
- *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* Bad,
  because the registration's email is now the only address that EmpoweredHouse writes to, and it
  is erased only with the registration, which revokes the installation's licenses, an EE license
  too. If the person who registered leaves the company, the company loses its address for the
  terms; if that person asks for erasure, it loses the license too. This record gives no way to replace the address. Bad,
  because a registration from before the license server kept emails has no address on record, and
  this record does not say how an issuer then confirms the identifier.
  *Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)), chosen by the process owner:* both have a rule now. An
  issuer closes a request with no email on record, and the administrator registers again. An
  administrator replaces the email with a link, which takes effect after 7 days unless the old
  address refuses, and keeps the licenses. Until the license server builds the replacement, which
  waits ([ehos_license#129](https://github.com/EmpoweredHouse/ehos_license/issues/129)), the administrator changes the address with **Register again**, which keeps the
  licenses, or the person who registered forwards the mail. An erasure still revokes the licenses, before and after
  the replacement exists.
- *Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)), chosen by the process owner (not built yet, [ehos_license#129](https://github.com/EmpoweredHouse/ehos_license/issues/129)):* Bad,
  because whoever opens the Enterprise page can ask to replace the address that EmpoweredHouse
  writes to. The token in the page's address holds the installation's identifier, and the page
  stays open for 30 minutes, so a person who reads the address in time can type their own address
  and open its link. The link proves only that they hold the new address. Then they could answer
  the issuer's question about the identifier, and ask for an erasure that revokes an EE license.
  Mitigation: the old address is told and can refuse for 7 days, and while the change waits an
  issuer neither asks the new address for the identifier nor erases on its request. If the person
  who registered left the company, nobody refuses, and the change takes effect after 7 days.
  Accepted by the process owner: if nobody refuses the change within 7 days, a thief gets the
  address on record. The thief can then answer the issuer's question about the identifier, and ask
  for an erasure that revokes the installation's licenses, an EE license too. An issuer still agrees
  the terms only with an address tied to the legal name.
- *Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)), chosen by the process owner:* Bad, because an administrator who registers
  again to give an email starts a new registration, with a new link to confirm. Accepted by the
  process owner: it concerns only registrations from before the license server kept emails.
- Neutral: the License page gains "Ask for Enterprise", EHOS's API its route and `ehosctl` its
  command `license request-enterprise`, each with its row in [ehosctl.md](../ehosctl.md), in the
  step that builds them.

### Confirmation

- The examples in `test/support/fixtures/licensing/protocol/` hold the Enterprise request, its
  refusal while another request is open or while the installation holds no CE license in force,
  a request taken while an EE license is in force, and answers to a report that carry each state of a
  request.
  `test/ehos/licensing/protocol_examples_test.exs` checks them, and fails if the examples of the
  device authorization grant change.
- The license server replays the same examples against its routes, and its tests show the page,
  the link, its binding to the browser and the limits (its plan, judges 1 and 2).
  *Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)):* instead of the binding, its tests show the link's one
  click in the browser that filled the page, and in another browser the comparison, **Confirm the
  registration** and **This was not me** (`test/ehos_license_web/registration_test.exs`, [ehos_license#105](https://github.com/EmpoweredHouse/ehos_license/pull/105)).
- *Amended on 20 December 2026 ([#2710](https://github.com/EmpoweredHouse/eh-os/issues/2710)),
  accepted by Emil:* the examples hold the page's token, one the license server accepts and ones it
  refuses, instead of the request and its refusals. A test of the License page and of
  `POST /api/v1/license/enterprise-page` checks that EHOS gives the page's address, with a token of
  exactly the protocol's header and claims, only to a person who holds `ehos.license.manage`.
- *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* the license server's tests show that the
  page asks for no contact and names where EmpoweredHouse writes, also for a registration with no
  email on record (`test/ehos_license_web/enterprise_page_test.exs`), and that the approval page
  names the registration's email (`test/ehos_license_web/approval_live_test.exs`,
  [ehos_license#110](https://github.com/EmpoweredHouse/ehos_license/pull/110)).
- *Amended on 22 December 2026 ([#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774)):* tests to write in the license server ([ehos_license#129](https://github.com/EmpoweredHouse/ehos_license/issues/129)): the
  Enterprise page replaces the email only after the link to the new address is opened and 7 days
  pass with no refusal from the old address. Opening that link mails the old address a link to
  refuse, which works for 7 days and for that change only. A refusal keeps the old address and
  deletes the new one. The replacement deletes the old address and revokes no license. While the
  change waits, the back office treats the old address as the one on record. The page refuses a
  replacement for a registration with no email on record.
- Tests to write with the client: the installation sends a request with exactly the protocol's
  claims; it shows each state that an answer carries; it ignores an `enterprise_request` outside
  the protocol's bounds and keeps the rest of the answer; it reads an answer with no
  `enterprise_request` as one with `null`; it never prints a control character of `reason` to a
  terminal.

## Pros and cons of the options

### An anonymous page at the address of the device authorization grant, with a request for Enterprise

- Good, because the shipped protocol does not change.
- Good, because EHOS knows of the request and shows its state.
- Bad, because the page is open to anyone, so it needs limits that an account would make simpler.

### Customers' accounts

- Good, because an account could vouch for the company's name and collect its people.
- Bad, because the account vouches for a name that a CE license does not need, and an EE license
  needs a check that the account does not make.
- Bad, because the license server keeps a customer sign-in, its sessions and its pages, beside the
  staff's.

### The company name, the email and the terms in the device authorization request

- Good, because no page is needed: everything is typed in EHOS.
- Bad, because it departs from RFC 8628, where a person enters the code on the server's page, and
  changes a protocol that eh-os 0.42.0 and `ehosctl` 0.72.0 already ship.

### A public form for Enterprise, confirmed by a link

- Good, because no change to the protocol or the installation is needed.
- Bad, because EHOS does not know of the request and cannot show its progress, and the form does
  not prove which installation asks.

## More information

No issue in eh-os. Decided by the process owner on 18 December 2026 in the staff-first plan of the
license server (`EmpoweredHouse/ehos_license`, `docs/plans/2026-12-18-staff-first.md`, decisions
S1, S2, S4, S5, S6, S8 and S10), after two rounds of red team, whose report is in that plan's
section "Red team".

The amendment of 20 December 2026 was decided under
[#2710](https://github.com/EmpoweredHouse/eh-os/issues/2710), from the license server's plan
`docs/plans/2026-12-20-enterprise-request-on-get-license.md` in `EmpoweredHouse/ehos_license`
(decisions E1 to E6), whose section "Red team" attacked the token and the page. The options it
rejected: a link mailed to the registration's email, which proves the email and not the
installation; the request message kept with the invoice's fields, which makes two places to type
the same data; a form that the console posts to the license server, which `ehosctl` cannot print
and the console's `form-action 'self'` refuses.

The amendment of 22 December 2026 was decided under [#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764), from [ehos_license#115](https://github.com/EmpoweredHouse/ehos_license/issues/115), which the process
owner chose after [ehos_license#96](https://github.com/EmpoweredHouse/ehos_license/issues/96) reported people refused in another browser; [ehos_license#105](https://github.com/EmpoweredHouse/ehos_license/pull/105) builds it. The options
it rejected:

- the binding, with a page that shows the link to copy: moving a long link from a phone to a
  computer is still hard;
- a code in the mail, typed in the browser that filled the page: one more step for every person;
- registration at once, with the mail only as a notice: it changes when the license is issued, a
  change to the contract;
- no binding and no comparison: a forwarded mail approves with no question.

The amendment of 22 December 2026 under [#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767) and [#2754](https://github.com/EmpoweredHouse/eh-os/issues/2754) records what the process owner
chose in [ehos_license#97](https://github.com/EmpoweredHouse/ehos_license/issues/97), which [ehos_license#110](https://github.com/EmpoweredHouse/ehos_license/pull/110) builds and [ehos_license#116](https://github.com/EmpoweredHouse/ehos_license/pull/116) completes
when it drops the table of contacts. A founder who tested the page typed a name into the optional
contact, and an address the page accepted was wrong. The options it rejected:

- an optional contact, checked as the registration's email is: a second address that nobody
  proved, which an issuer confirms by hand before they write, and which the license server keeps
  and erases;
- a contact that the person proves with a link, as the registration's email: one more mail and
  step for each request, for an address the registration already has.

The amendment of 22 December 2026 under [#2773](https://github.com/EmpoweredHouse/eh-os/issues/2773) records what the process owner chose: the
documents follow the license server, whose Enterprise page shows no identifier. The option it
rejected: the license server shows the identifier again, which adds a comparison that the token
already makes needless.

The amendment of 22 December 2026 under [#2774](https://github.com/EmpoweredHouse/eh-os/issues/2774) records what the process owner chose; [ehos_license#129](https://github.com/EmpoweredHouse/ehos_license/issues/129) builds
the replacement of the email. The options it rejected:

- for a registration with no email, an issuer's own procedure, such as the address from which the
  company writes: no link proves that address;
- for the replacement, a new registration: it starts over a step that the installation already
  passed;
- for the replacement, an accepted risk with no way to replace the address: a company whose person
  leaves keeps an address of a person who left, or loses its license;
- for the replacement, a change at once with only a notice to the old address: a person who steals
  the page's address gets the address on record at once, and the person who registered can only
  report it afterwards;
- for the replacement, a change at once with no notice: the review of this amendment showed that a
  person who steals the page's address could then answer the issuer's question about the identifier
  and ask for an erasure.

Revisit if registrations under another company's name become common, if the license server needs
to know which installations belong to one company, or if an installation with no internet access
needs to ask for Enterprise.
