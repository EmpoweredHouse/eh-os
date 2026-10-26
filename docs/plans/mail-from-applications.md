# Mail from applications

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Mail from applications milestone](https://github.com/EmpoweredHouse/eh-os/milestone/19). The plan
runs beside the stages, as the user decided on 24 October 2026. It builds
[D-140](../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
accepted that day in [#967](https://github.com/EmpoweredHouse/eh-os/pull/967).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-140 in [#967](https://github.com/EmpoweredHouse/eh-os/pull/967) |
| 1 · `ehos.yaml/v6` asks for mail | ☑ | [#969](https://github.com/EmpoweredHouse/eh-os/issues/969); [#971](https://github.com/EmpoweredHouse/eh-os/pull/971) |
| 2 · Someone agrees, per environment | ☑ | [#972](https://github.com/EmpoweredHouse/eh-os/issues/972); [#975](https://github.com/EmpoweredHouse/eh-os/pull/975) |
| 3 · `POST /api/mail` sends | ☑ | [#976](https://github.com/EmpoweredHouse/eh-os/issues/976); [#977](https://github.com/EmpoweredHouse/eh-os/pull/977) |
| 4 · The client, `ehosctl` and the template | ☑ | [#979](https://github.com/EmpoweredHouse/eh-os/issues/979); [EmpoweredHouse/eh-os-contract#437](https://github.com/EmpoweredHouse/eh-os-contract/pull/437), [#438](https://github.com/EmpoweredHouse/eh-os-contract/pull/438); [EmpoweredHouse/ehos-tools#458](https://github.com/EmpoweredHouse/ehos-tools/pull/458), [#461](https://github.com/EmpoweredHouse/ehos-tools/pull/461), [#463](https://github.com/EmpoweredHouse/ehos-tools/pull/463); [#981](https://github.com/EmpoweredHouse/eh-os/pull/981) |
| 5 · On a server: the company's relay, both levels | ☑ | [#982](https://github.com/EmpoweredHouse/eh-os/issues/982); [#985](https://github.com/EmpoweredHouse/eh-os/pull/985), [#987](https://github.com/EmpoweredHouse/eh-os/pull/987) |

**Current:** the plan is done (26 October 2026). An application asks in `ehos.yaml/v6` to send
mail, someone who holds `ehos.mail.manage` agrees per environment, and the workload sends through
`POST /api/v1/mail`, released in EHOS 0.20.0, eh-os-contract 0.10.0 (`eh_os_contract_auth` 0.7.0),
`ehos_app` 0.21.0 and `ehosctl` 0.27.0. Step 5 showed both levels on a trial installation with the
company's relay ([#982](https://github.com/EmpoweredHouse/eh-os/issues/982)).

Every follow-up under the [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/19) is
closed, and the milestone with them:

- [#984](https://github.com/EmpoweredHouse/eh-os/issues/984), under
  [D-141](../adr/0141-ehos-asks-an-installation-to-authenticate-to-its-mail-relay-and-a-deployment-s-review-says-when-a-host-it-reaches-is-that-relay-rather-than-refusing-it.md):
  the reviews of a deployment and a promotion mark a host that is the mail relay, and `ehosctl`
  warns of a relay with no user;
- [#980](https://github.com/EmpoweredHouse/eh-os/issues/980): a large message under a credential
  EHOS no longer accepts gets 401, so the client renews it;
- [#974](https://github.com/EmpoweredHouse/eh-os/issues/974) and
  [#1000](https://github.com/EmpoweredHouse/eh-os/issues/1000), under
  [D-145](../adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md):
  a workload's refusals are recorded within bounds, and those past them counted;
- in ehos-tools, EmpoweredHouse/ehos-tools#466 (a project's image fetches Tailwind with curl) and
  EmpoweredHouse/ehos-tools#460 (sign-in only where `ehos.yaml` declares it).

They are on `main` for the next release of EHOS, and of `ehos_app` and `ehosctl`. What it left,
outside the plan: [#998](https://github.com/EmpoweredHouse/eh-os/issues/998),
EmpoweredHouse/ehos-tools#477, EmpoweredHouse/ehos-tools#480 and
EmpoweredHouse/eh-os-contract#454.

## Context

EHOS sends its own mail over the company's relay ([D-36](../adr/0036-mail-over-verified-smtp.md)),
written as
[D-122](../adr/0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)
says. An application has no way to send mail that EHOS governs. It cannot reach the relay itself:
`gen_smtp` takes no proxy, and a workload reaches nothing outside the installation but the HTTPS
hosts its `ehos.yaml` names (D-125, D-135).

What is there to build on:

- [D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)'s
  workload principal, its `client_credentials` grant and `Ehos.People.Agreements`. An agreement
  there is keyed by the application's and the environment's ids, given by a capability at the
  platform, recorded, and checked at each call. Mail's agreement is the same, with a level and reply
  domains.
- `EhosWeb.Plugs.APIAuth`'s scope for a workload, which every `/api` route but the people directory
  refuses today.
- `Ehos.Mailer` and `Ehos.Mailer.SMTP`: the relay's settings, `enabled?/0` and `from/0`.
- Hammer, which already limits the people API per principal (D-80).
- How `ehos.yaml` grows (D-51): a frozen schema per version, a parser and a conversion from the one
  before. D-135's `needs.egress` was the latest need added end to end.

## Steps

### 1 · `ehos.yaml/v6` asks for mail

eh-os, and eh-os-contract for the schema `eh_os_contract_auth` carries (D-111). Depends on nothing.
[#969](https://github.com/EmpoweredHouse/eh-os/issues/969).

- `priv/schemas/ehos.yaml/v6.json` with `needs.mail`: a `level`, `internal` or `external`, and
  `reply_domains`, DNS names checked as `needs.egress`'s hosts are.
- `EhosYaml.V6` with `from_v5`, and the next `ehos.manifest` version. `mail` is a `:runtime` need,
  as `people` is.
- The deployment's review shows the level and the domains. `docs/ehos-yaml.md` regenerated, and a
  line in `CHANGELOG.md`.
- Done when a `v6` document is read, a `v5` one converts to no mail, a malformed level or domain is
  refused with its reason, and the review shows what is asked.

### 2 · Someone agrees, per environment

eh-os, and ehos-tools for `ehosctl`. Depends on step 1.

- `ehos.mail.manage` in the capability catalogue, at the platform only. `ehos.administrator` holds
  it, as it holds every capability.
- `Ehos.Mail.Agreements`, after `Ehos.People.Agreements`. An agreement has a level no wider than the
  one asked for and the reply domains it covers. It is keyed by ids and recorded when given,
  changed or withdrawn. `sending/2` answers, at each call, the level and the domains in force: the
  lower of what is asked and what is agreed, and only the domains both name.
- A deployment's review says what it changes of mail against the deployment in force: mail asked
  for or no longer, a level widened or narrowed, reply domains added or removed. Step 1's review
  shows only what is asked.
- The cluster spec and the `EhosDeployment` CRD carry `mail`, and the operator gives the workload
  its client key, as it does for `people` (#969's decision).
- A client whose deployment asks for mail is given the `client_credentials` grant, as one that asks
  for people is (D-81, point 5).
- The console:
  - the Installation page lists the requests and agreements, with agree, change and withdraw for
    `ehos.mail.manage`. That is where #658 would show the mail settings;
  - the application's environment tab shows the request and its state.
- EHOS's API gets the same actions, with their rows in `docs/ehosctl.md`, and an issue in ehos-tools
  for `ehosctl`.
- `docs/architecture/authority/application-mail.md` and `principals.md` updated with the
  `ehos-dev:architecture` skill. A line in `CHANGELOG.md`.
- Done when an agreement is refused without `ehos.mail.manage` and recorded either way. It also needs
  to be shown that a level wider than the request is refused, and that a domain the deployment adds
  is not in force until agreed. Last, a withdrawal shows at once in `sending/2`, and an environment
  made again under a removed one's name has none.

### 3 · `POST /api/mail` sends

eh-os. Depends on step 2. Two pull requests: the message without attachments, then attachments.

**3a · A message to recipients, at the level in force.**

- The route lets a workload's credential in only while `sending/2` allows it. Every other
  credential is refused there, and the workload is still refused everywhere else.
- Recipients, up to 50, each sent a message of its own:
  - a person's id, resolved by EHOS, refused if disabled or unknown;
  - at `external`, also an address.
  - A recipient outside the level refuses the whole call, and nothing is sent.
- The message:
  - `subject`, `text`, and `html` cleaned by `html_sanitize_ex`, a new dependency with its reason
    in `mix.exs`;
  - `reply_to`, checked against the level and the reply domains;
  - `in_reply_to` and `references`, checked as message ids;
  - `MAIL_FROM` under the application's name, and the `X-EHOS-Application` and
    `X-EHOS-Environment` headers.
- The answer, per recipient: whether the relay accepted the message, its `message_id`, and the
  relay's `relay_response` as written. `mail_disabled` without SMTP.
- Hammer limits per workload, per minute and per day, from chart values. Each call is in the audit
  record, as D-140 says, with no content and no external address.
- A page `docs/mail-api.md` beside `docs/people-api.md`, and a line in `CHANGELOG.md`.
- Done when each of D-140's confirmations about recipients, levels, HTML, headers, the answer and the
  audit record has a test.

**3b · Attachments.**

- `attachments`, in base64, with a `filename`, a `content_type`, and for an inline one a
  `content_id`. They are given to `Swoosh.Attachment` from data.
- The endpoint's parser leaves this route to one of its own, bounded by the chart's limit, 10 MB
  decoded by default. Every other route keeps `Plug.Parsers`' default.
- Refused: a name with a path, an executable or script extension or content type, an encrypted
  archive, and attachments over the limit. The audit record keeps their number, types and total
  size.
- Done when an attachment arrives with its name and type, and an inline one is shown where the HTML
  references it. Each refusal also needs a test, as does a body over the limit, which is refused
  before it is read in full.

### 4 · The client, `ehosctl` and the template

eh-os-contract and ehos-tools, with one issue here that links theirs. Depends on step 3.

- **eh-os-contract.** `eh_os_contract_auth` sends mail through `POST /api/v1/mail` with the
  workload's credential, the one it already takes for the people directory, and returns the answer
  per recipient (EmpoweredHouse/eh-os-contract#436). The schema copy and `ehos.manifest/v7` (EmpoweredHouse/eh-os-contract#429) wait for
  an EHOS release that carries `ehos.yaml/v6`, since the library copies only a released schema
  (D-111).
- **ehos-tools.** `ehosctl deploy`'s review shows the mail asked for (EmpoweredHouse/ehos-tools#452),
  and `ehosctl mail agreements | agree | withdraw` drives step 2's routes
  (EmpoweredHouse/ehos-tools#454). `ehos_app` pins the eh-os-contract release with the client. The
  template's guide says how to ask for mail, what each level allows, and how an application reads
  the answers sent to its reply domain, as D-140's "More information" says.
- **eh-os.** `docs/ehosctl.md`'s rows for the mail agreement routes name the commands.
- Done when the client's tests send through a stubbed EHOS, `ehosctl`'s tests drive the routes, and
  the packages are released. The releases are the user's call.

### 5 · On a server: the company's relay, both levels

eh-os, with `tryout`, the trial application `ehosctl init` made. Depends on step 4, whose releases
it installs: EHOS 0.20.0, `ehosctl` 0.27.0 and `ehos_app` 0.21.0.

- **The installation.** A trial server on Oracle, made and installed with `ehosctl` 0.27.0, sending
  through the company's relay: the Google Workspace SMTP relay, which admits the server by its
  reserved address, from the installation's `MAIL_FROM`.
- **The application.** `tryout` moves to `ehos_app` 0.21.0. Its `ehos.yaml/v6` asks for mail at
  `external` with one reply domain. It gets a function that sends a message through
  `EhOsContract.Auth.Mail.deliver/1`, run in its workload over `kubectl exec`, so that the check
  adds no page to the application.
- **The check**, each recorded on the step's issue:
  - agreed `internal`, a person in EHOS's directory gets a message with an attachment, under the
    application's name, with the `X-EHOS-Application` and `X-EHOS-Environment` headers;
  - an address is refused (`beyond_agreement`), and nothing is sent;
  - agreed `external`, the address gets its message;
  - after the agreement is withdrawn, the next message is refused (`not_agreed`);
  - each call is in the audit record, with no content and no address.
- **The documents.** `docs/INSTALLING.md` says what applications' mail needs of the relay: the same
  `MAIL_FROM`, and recipients outside the company where an application is agreed `external`. It
  also says where the agreements are made. `application-mail.md` becomes Built, citing the step's
  issue. They reach an installation with the next release of EHOS.
- Done when each of those is shown on the installation and recorded on the step's issue, and the
  trial server is removed.

## Not in this plan

- Bounces and delivery status, and mail coming in: one later record, which reads what comes back to
  `MAIL_FROM` (D-140, "Revisit when").
- A queue and retries: the application retries, until volume calls for one.
- A footer EHOS adds to an application's messages, or a sending address per application: only if
  messages that look like EHOS's own become a problem.
- Scanning attachments for malware: the company's relay does it if it scans.
