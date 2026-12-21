# Licensing

Status: planned · 2026-12-16 · target branch `main`

## In short

Today a company can run EHOS, but EmpoweredHouse cannot tell which installations exist. It also
cannot turn on paid features for one company. This work gives each installation a license. The
administrator registers the installation one time, with a short code. The installation then gets a
free license that never ends. Staff of EmpoweredHouse give a paid license to a company that buys
one. The installation receives it at its next report, or when the administrator asks for it. The
installation checks each license itself, without a connection, so it does not stop when the
license server stops. The administrator sees the license and each report in the console and in
`ehosctl`.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the phase it is on.

A phase's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the phase's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Licensing milestone](https://github.com/EmpoweredHouse/eh-os/milestone/37). The plan runs beside
the stages. It builds
[D-211](../adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)
and
[D-212](../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md),
accepted on 15 December 2026 in [#1970](https://github.com/EmpoweredHouse/eh-os/pull/1970), and
replaces
[D-213](../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md)
by the record phase 1 writes. A phase with no issue yet gets one from the "Stage step" template
when it starts. Each phase runs in a session of its own, started from this plan; the session that
wrote the plan briefs it and checks its result.

| Phase | State | Issue and pull requests |
| --- | --- | --- |
| 0 · eh-os under the Elastic License 2.0 | ◐ | [#2578](https://github.com/EmpoweredHouse/eh-os/issues/2578), [#2617](https://github.com/EmpoweredHouse/eh-os/pull/2617) (merged while eh-os is private), [#2622](https://github.com/EmpoweredHouse/eh-os/issues/2622) (waits for the lawyer) |
| 1 · The license server's key is a secret: the record that replaces D-213 | ☑ | [#2587](https://github.com/EmpoweredHouse/eh-os/issues/2587), [#2594](https://github.com/EmpoweredHouse/eh-os/pull/2594) |
| 2 · The core in eh-os, with no network | ☑ | [#2589](https://github.com/EmpoweredHouse/eh-os/issues/2589), [#2595](https://github.com/EmpoweredHouse/eh-os/pull/2595), [ehos-tools#1667](https://github.com/EmpoweredHouse/ehos-tools/pull/1667) |
| 3 · The protocol's examples | ☑ | [#2588](https://github.com/EmpoweredHouse/eh-os/issues/2588), [#2592](https://github.com/EmpoweredHouse/eh-os/pull/2592) |
| 4 · The license server in `ehos_license` | ◐ | [#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616), [#2685](https://github.com/EmpoweredHouse/eh-os/pull/2685), [#2687](https://github.com/EmpoweredHouse/eh-os/pull/2687), [#2691](https://github.com/EmpoweredHouse/eh-os/pull/2691), [#2693](https://github.com/EmpoweredHouse/eh-os/pull/2693); in `ehos_license` the staff-first plan's pull requests (the phase's section lists them); [ehos-tools#1708](https://github.com/EmpoweredHouse/ehos-tools/pull/1708) |
| 5 · eh-os online: registration and the report | ☑ | [#2607](https://github.com/EmpoweredHouse/eh-os/issues/2607), [#2613](https://github.com/EmpoweredHouse/eh-os/pull/2613), [ehos-tools#1668](https://github.com/EmpoweredHouse/ehos-tools/pull/1668) |
| 6 · Live, and the run on Kestrow | ◐ | [#2665](https://github.com/EmpoweredHouse/eh-os/issues/2665), [#2675](https://github.com/EmpoweredHouse/eh-os/pull/2675) (the chart names the license server by default) |

**Current:** phases 1, 2, 3 and 5 are done (16 December 2026): an installation checks and installs a license offline, registers with the license server by a code a person enters there, and sends its report, whose answer brings its licenses and revocations. The License page, the API and `ehosctl license` do each of these. The license server answers at `get-license.empowered.house` (18 December 2026), and the chart names it by default (#2665). On 20 December 2026 the user accepted D-254 (#2723), which supersedes D-236: five keys, each marked online or not; the license server signs EE licenses that report, at each answer; a closed-network key, offline, signs licenses that allow no report. That work runs under the plan "Enterprise licenses signed online" in `ehos_license` (`docs/plans/2026-12-20-enterprise-licenses-signed-online.md` there). Its phase 2 is merged on `main` (#2727) and not released: EHOS reads the new `keys.json` format and refuses what a key marked online may not sign, and `keys.json` still holds the four public keys of D-236, now under the new roles, until that plan's phase 6 makes the five keys. Releases 0.44.0 and 0.45.0 carry D-236's keys. In `ehos_license`, the staff-first plan (`docs/plans/2026-12-18-staff-first.md` there) is done (19 December 2026): an installation registers with no account, staff work in a back office, and an installation asks for EE, also for the next period, in a request it signs. Its judge ran end to end against a local server. EHOS 0.45.0 and `ehosctl` 0.74.0 (`ehosctl license request-enterprise`) send that request. Production runs that build since 20 December 2026.

**Next:** phases 4 and 6 wait on the plan "Enterprise licenses signed online" in `ehos_license`: its phase 3, the server signing EE licenses online (ehos_license#60), and its phase 6, the five keys, the releases and its judge. The checks that D-236 asked of EmpoweredHouse's installation no longer apply. Then the user moves EmpoweredHouse's installation to the release that carries the five keys, registers it, and gets a CE license and then an EE license from `get-license.empowered.house`. Phase 4 is ☑ when that is recorded on #2616. Phase 6's run on Kestrow follows. Phase 0's files are merged while eh-os is private, and the lawyer has them. eh-os stays private until #2622 is closed: the text agrees with the lawyer's answer, and the CLA check runs.

Phase 0 runs at any time and blocks nothing. Phases 1, 2 and 3 touch different files and run
beside each other. Phase 4 needs phase 1's record accepted and phase 3's examples. Phase 5 needs
phases 2 and 3. Phases 4 and 5 run beside each other, in different repositories. Phase 6 needs all
the others but phase 0.

## Outcome

An installation registers with `get-license.empowered.house` and holds a CE license. Staff of
EmpoweredHouse issue an EE license, which the installation picks up at its next report or at
"Check now". The console's License page and `ehosctl license show` show the license in force and
the exact body of the last report. The license server signs CE licenses with a key that is a
secret of the license server on EmpoweredHouse's installation; the founders sign EE licenses
offline. No application, and no deployment, depends on the license
server.

## Judge

1. **The tests of both repositories on the same examples of the protocol**, which CI runs: eh-os's
   `mix test` replays the examples against its client, with a fake server that answers from them,
   and `ehos_license`'s CI checks that the real server answers as the examples say. `ehos_license`'s
   own tests also run sign-in, entering the code and issuing a license from start to end.
2. **The records' Confirmation tests** of D-212 and of phase 1's record, in eh-os's `mix test`.
3. **A run on the Kestrow installation** against the real `get-license.empowered.house`, by the
   checklist in phase 6. The user, or the assistant with the user's access, starts it. Its record
   goes on phase 6's issue.

## Expected

- Both repositories' CI is green on the same commit of the examples.
- On Kestrow, the License page shows "unregistered", then CE after registration, then EE after
  staff prepare it, a founder signs it offline and the administrator clicks "Check now".
- The report body the License page shows hashes to the SHA-256 that `get-license` keeps for
  Kestrow.
- With the license server scaled to zero, and with a server that accepts the connection and never
  answers:
  - the governance plane restarts;
  - the License page still shows EE;
  - "Check now" fails within its bound of 10 seconds and the page says so;
  - a deployment to Kestrow succeeds.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | Order of work | The core in eh-os first, on a test key, with `ehosctl license install` as the first path a test can take; then the license server; then registration, the report and the run on Kestrow | Strictly in sequence: the longest time to a first result. Thin slices across three repositories at once: more switching and pull requests that depend on each other |
| 2 | The license server's signing key | Changed on 16 December 2026 by the red team of phase 1's record: two keys, one per edition. The license server signs CE licenses, which turn nothing on, with a secret of its production environment; the founders sign EE licenses offline, with a key that never enters an installation; each key has an offline standby (D-236, [#2587](https://github.com/EmpoweredHouse/eh-os/issues/2587)). Before that: an ordinary secret of `ehos_license`'s production environment (`needs.secrets`, D-99 as it is). A new record replaces D-213 and amends D-212 where it names OpenBao. The standby key stays offline and becomes the secret's new value when needed. **Risk accepted:** a copy of the CE key signs only CE licenses, which turn nothing on; a copy of the EE key or the EE standby signs an EE license for any period until its `kid` is revoked. Four eyes on promotions stays off. Only the founders hold the roles that approve a promotion or set secrets of `ehos_license`'s production, `ehos_license`'s `main` needs a second person's review, and non-production environments hold throwaway keys. Cluster administrators and backups stay an accepted risk for the CE key until the security review. Revisit after it | A key in OpenBao's transit engine (D-213): a new `ehos.yaml` field, operator, admission and network changes, an OpenBao upgrade step and two threat-model rows, all for one application. The same mechanism granted by an administrator: most of that work stays. A cloud provider's KMS: a dependency outside EHOS |
| 3 | How a governance node learns of a new license (nodes are not clustered: `rel/env.sh.eex` sets `RELEASE_DISTRIBUTION=none`) | Each node holds every license in memory and computes the license in force from the clock. When a paid feature is asked and memory says off, the node first reads the database, at most once every few seconds. Every hour, as D-212 says, it checks for a revocation or a narrower license. A version number that every write raises tells it cheaply whether anything changed. The License page reads the database | A read every minute: the user's design reaches the same at the moment it matters. A read at every check: D-212 asks for none. Postgres `LISTEN`/`NOTIFY`: a second mechanism that still needs a periodic read |
| 4 | Sign-in to `get-license` | Changed on 18 December 2026 by D-251: no customer accounts. A person registers on a page with no account and proves their email with a link sent through EHOS's mail at the `external` level (D-140); an installation asks for Enterprise with a request it signs. Before that: customers' administrators with accounts of the application, by a link sent by email. EmpoweredHouse's staff sign in through EHOS, as every `ehos_app` application | Customers as people in EmpoweredHouse's EHOS: the company's directory fills with outsiders, and no one registers alone. GitHub or Google sign-in: identity providers outside EHOS |
| 5 | What shows that eh-os and the license server understand each other | Examples of the protocol, as files in eh-os, that eh-os's tests replay and `ehos_license`'s CI checks its server against, copied there by pull request when the protocol changes; then the run on Kestrow | A test in CI's Cluster job with the real server: it needs a DNS override, a network rule for the proxy, files swapped in a running release and a tier of its own, and it is slow and breaks often. Fast tests with no shared examples: a fake server can drift from the real one |
| 6 | How a release carries the public keys and the revocations | A data file in `priv/`, changed by pull request, read at start. Revoked `kid`s stay for good; a revoked EE `jti` carries its `exp` and may go a day after it; no CE `jti`. A test compares the file with `main`'s. Installations that report get revocations earlier, in the answers to their reports (D-212) | The release workflow fetching a signed list from `get-license`: a release would depend on the server, and the list would skip review |
| 7 | The device authorization grant | Written by hand on both sides, from RFC 8628 | A library: none on hex.pm covers the server and the client for Phoenix, and the flow is a few requests |

## Red team

The decisions were attacked by two read-only subagents, Red without the author's intent and Blue
with it, in two rounds, on 16 December 2026. 15 findings: 14 change the plan and one is an
accepted risk (decision 2). The closing test in CI's Cluster job was replaced by decision 5
because of what the red team found it needs.

| Finding | Severity | Outcome |
| --- | --- | --- |
| The governance egress proxy reaches only public addresses (`deploy/charts/ehos/templates/governance-egress.yaml`, its own network rule), so it cannot reach a test server in the cluster | high | Changes the plan: decision 5 |
| A released image cannot trust a test key or a test CA without a setting that exists only for a test (D-160) | high | Changes the plan: decision 5; the client passes `cacerts: :public_key.cacerts_get()` and reads the keys file at start |
| Who can read the signing key is not written, and D-203's second person's approval neither applies nor exists | high | Risk accepted and recorded: decision 2 |
| Reading only "the license in force" misses changes made by the clock, such as a license bought ahead | medium | Changes the plan: decision 3 |
| The new record must also amend D-212 where it names OpenBao, and revert D-213's amendments everywhere | medium | Changes the plan: phase 1 |
| "No revoked entry ever disappears" contradicts D-212 | medium | Changes the plan: decision 6 |
| "With the server stopped, a deployment works" checks a path that never touches licensing | medium | Changes the plan: "Expected" |
| The core, merged first, would ask people to register at a host that does not answer yet | medium | Changes the plan: an empty license address turns the call off, phase 2 |
| Adding the host to `allowedHosts`'s default loses it for an installation with a list of its own | medium | Changes the plan: the chart appends it, phase 2 |
| The role binding expirer's lock is D-47's lock, which every grant takes | medium | Changes the plan: the report takes a lock of its own, phase 5 |
| Patching the governance Deployment in a test clashes with modules that roll the release back | medium | Dropped: decision 5 removes the test |
| Email sign-in needs a D-140 agreement, an SMTP relay and an `ehos.yaml` version with `needs.mail` | low | Changes the plan: phase 4 |
| No lock picks the node that reports, and "byte for byte" has nothing on the server to compare with | low | Changes the plan: phases 4 and 5 |
| Approving the code inside the server skips sign-in | low | Changes the plan: `ehos_license`'s own end-to-end tests are part of the judge |
| A SHA-256 of a small report is not data minimisation | low | Changes the plan: the record does not call it that |

## Current state

- Nothing named `licens*` exists in `lib/`, `test/`, `deploy/` or `priv/`.
- The governance plane has no Erlang cluster (`rel/env.sh.eex`, `RELEASE_DISTRIBUTION=none`), so
  `Phoenix.PubSub` reaches one node. `lib/ehos/deployment_identities/trusted.ex` shares state
  through ETS and `:persistent_term` with a database read every minute.
- An installation's singleton rows: `lib/ehos/installation.ex` (`insert_all` with
  `on_conflict: :nothing`). The chart's settings: `lib/ehos/installation/settings.ex`.
- Keys the chart generates are loaded into `:persistent_term` by `lib/ehos/credentials/keys.ex`.
  JOSE and Joken are dependencies.
- Periodic work: GenServers with `send_after`, started through `started_if` in
  `lib/ehos/application.ex`. `lib/ehos/role_bindings/expirer.ex` decides under D-47's lock and
  skips while an upgrade is in progress. `lib/ehos/assistants.ex` takes a lock of its own with
  `pg_advisory_xact_lock(hashtextextended(...))`.
- A page for the whole platform's administrators to copy:
  `lib/ehos_web/live/assistant_clients_live.ex`, its context `lib/ehos/sign_in/assistant_clients.ex`
  and `lib/ehos_web/controllers/assistant_client_controller.ex`.
  `test/ehos_web/ehosctl_routes_test.exs` holds `docs/ehosctl.md` to the router;
  `docs/installation-api.md` lists the routes and no test holds it.
- The governance egress proxy: `deploy/charts/ehos/templates/governance-egress.yaml` admits
  `governance.egress.proxy.allowedHosts` and appends the hosts the chart needs, such as GitHub's
  with a GitHub App (`ehos.githubAppHosts` in `_helpers.tpl`). `lib/ehos/egress_proxy.ex` gives
  the proxy and a 10-second bound.
- Outbound TLS with the public CAs: `lib/ehos/mailer/smtp.ex` passes
  `cacerts: :public_key.cacerts_get()`.
- Secrets: `needs.secrets` in `docs/ehos-yaml.md`; a deployment is refused while a secret it names
  has no value in its environment (D-99).
- D-213's amendments are in D-99 and D-136, `docs/adr/README.md`, `docs/architecture/maturity.yml`,
  `docs/architecture/cross-cutting/threat-model.md`, and the pages `given-at-start.md`,
  `secrets.md`, `network.md`, `governance-plane-trust.md`, `operation.md`,
  `operator-and-cluster-objects.md` and `platform/editions-and-licenses.md` under
  `docs/architecture/`.
- `EmpoweredHouse/ehos_license` is a private, empty repository.

## Out of scope

- Buying a license through a web page with a payment: staff issue EE under an agreement.
- The first EE feature: this plan builds the license, not what it turns on. What every Enterprise
  feature gets when it is off is [enterprise-features-off.md](enterprise-features-off.md).
- Issuing a license offline, as a request and a license exchanged as files. `ehosctl license
  install` installs a license from a file, as D-212 lists, and nothing more.
- A signing key in OpenBao or a KMS: decision 2, until the security review.
- A test in CI's Cluster job: decision 5.

## Phase 0: eh-os under the Elastic License 2.0

D-211's files: `LICENSE`, `docs/licensing.md`, the README's license section and the check that each
contributor signed the CLA. The lawyer reads how the FAQ explains the license before it is
published; the material is in [#2578](https://github.com/EmpoweredHouse/eh-os/issues/2578).

Done when: the lawyer's answers are a comment on #2578, `LICENSE` and the README's links are on
`main`, and a pull request from a contributor with no CLA gets a failing check. Stop after: yes.

- `LICENSE` (new), `docs/licensing.md` (new), `README.md` (modified).
- The CLA's text and its check, as #2578 says.
- [ ] `mix ehos.docs.check`
- [ ] a pull request from an account with no CLA shows the failing check

## Phase 1: the license server's key is a secret

A record replaces D-213: the license server signs with a key that is a secret of its production
environment. It amends D-212 where D-212 names OpenBao: where the key is kept, how the standby key
comes into use, and the mitigation of the leak risk, which now names the people who can read the
key. It says that a leak is permanent until the `kid` is revoked, that the server keeps a SHA-256
of each installation's last report and that this is not minimisation, and that a cluster
administrator can make an installation trust a key of their own by changing the keys file, a
circumvention D-212 already accepts. It reverts D-213's amendments. After the record's red team,
the user chose two keys, one per edition (decision 2), and the record says so.

Done when: the docs checks pass and the user accepts the record. Stop after: yes.

- `docs/adr/0236-…md` (new; the next free number when the phase starts), with the
  `ehos-dev:write-adr` skill, red-teamed on its own as `ehos-core:red-team` says for a record.
- `docs/adr/0213-…md` (modified): `superseded by D-236` and one line to it.
- `docs/adr/0212-…md` (modified): "Amended by" and the places it names.
- D-99 and D-136 (modified): the D-213 amendment notes go.
- `docs/adr/README.md`, `docs/architecture/maturity.yml`, the threat model and the seven pages under
  "Current state" (modified), with the `ehos-dev:architecture` skill.
- [x] `mix ehos.docs.check`
- [x] `mix ehos.gen.diagrams --check`
- [x] the user accepts the record

## Phase 2: the core in eh-os, with no network

`Ehos.Licensing` holds an installation's licenses and answers whether a feature is on, from memory
and the clock. A person installs a license from a file. Nothing calls the license server yet.

Done when: `mix test` runs D-212's Confirmation tests that need no network, `mix precommit` is
green, and the `ehosctl` pull request in ehos-tools is merged. Stop after: yes.

- `lib/ehos/licensing.ex` and `lib/ehos/licensing/` (new):
  - the installation's key pair, made at first start and kept in the database; its RFC 7638
    thumbprint is the installation's identifier;
  - the check of a license, every rule of D-212's "The governance plane checks a license with no
    network call";
  - the queue of licenses and the license in force, computed from the clock;
  - revoked `kid`s and `jti`s;
  - a version number that every write raises in the same transaction;
  - a process on each node that holds the licenses in memory, reads the database when a paid
    feature is asked and memory says off (at most once every few seconds), and checks every hour;
  - `enabled?/1`, which reads no database and checks no signature when memory says on.
- `priv/licensing/keys.json` (new): the public keys, each marked with the edition it may sign and
  its role (signing or standby), and the revocations, read at start. In this phase it holds no
  production key. The check refuses a license whose `kid` is not marked for its `edition`, except a
  CE license with `report` `none`, which only a key marked `ee` signs; and a `kid`'s revocation not
  signed by the standby of that edition, without the statement's own `typ`, or naming a `kid` the
  release does not carry (D-236).
- A migration (new) for the installation's key pair, licenses, revocations and the version.
- The License page (new), copied from the assistant clients' page: the license in force, its
  features and dates, and "Install a license". Only a person bound to `ehos.administrator` for the
  whole platform; each action audited.
- The routes in the API (new) for `show` and `install`, their rows in `docs/ehosctl.md` and
  `docs/installation-api.md`.
- `deploy/charts/ehos/` (modified): the license server's address, empty by default, which turns the
  call off; the chart refuses an address that is not `https` and accepts an empty one; the chart
  appends the address's host to the proxy's hosts only when the address is set.
- ehos-tools: `ehosctl license show` and `ehosctl license install`, in a pull request there.
- Tests first:
  - `test/ehos/licensing_test.exs` (new): each refusal of D-212's check; the order of arrival does
    not change the license in force; a license bought ahead takes over at its `nbf` with no write;
    an EE license holds until a day after its `exp`; a revoked `kid` or `jti` is refused;
  - a test with two processes standing for two nodes: a license installed through one turns a
    feature on in the other at the first refused check;
  - `test/ehos/licensing/keys_test.exs` (new): each `kid` is the thumbprint of its key, and against
    `main`'s file no `kid` disappears and no `jti` disappears before its `exp` plus a day;
  - the LiveView test of the page and the controller test of the routes;
  - `deploy/charts/ehos/tests/` (modified): the address's check and the appended host.
- [ ] `mix test test/ehos/licensing_test.exs`
- [ ] `mix precommit`
- [ ] a changelog fragment

## Phase 3: the protocol's examples

Example exchanges between an installation and `get-license`, as files that both sides test against.

Done when: a test in eh-os checks that each example is well formed, that each valid license and
statement in it verifies with the test key D-236 names for it (the key of its edition, a key
marked `ee` for a CE license with `report` `none`, and for a statement with its own `typ` the
standby of the `kid`'s edition), and that phase 2's check refuses the EE license signed by the
CE key. Stop after: yes.

- `test/support/fixtures/licensing/protocol/` (new): the device authorization request and its
  answer, the token polls, a report and its answers (nothing new, a new license, revocations, a
  statement that a `kid` is revoked with licenses signed again by the standby key of its edition),
  an EE license signed by the CE key, which is refused, and a refusal.
- `docs/licensing-protocol.md` (new): the protocol as a reference page, linking the examples.
- Tests first: `test/ehos/licensing/protocol_examples_test.exs` (new).
- [ ] `mix test test/ehos/licensing/protocol_examples_test.exs`
- [ ] `mix precommit`

## Phase 4: the license server in `ehos_license`

`get-license.empowered.house`, an application generated from `ehos_app`, deployed on
EmpoweredHouse's installation.

Done when: `ehos_license`'s CI is green on the examples and on its own end-to-end test, and
`get-license.empowered.house` answers on EmpoweredHouse's installation. Stop after: yes.

- First, check whether `ehos_app` gives accounts of the application's own. If it does not, the
  sign-in by email link is Phoenix's `phx.gen.auth` with its magic link.
- Staff sign in through EHOS; customers' administrators sign in by a link sent by email.
- The device authorization grant (RFC 8628) on the server's side: the code, the page where a person
  enters it and compares the installation's identifier, a rate limit on attempts.
- Issuing: CE on registration, with no `exp`, signed by the server; EE prepared by staff, with an
  `exp`, signed offline by a founder and uploaded, stored only if its signature holds under the EE
  `kid` (D-236), with the CE license the server signs for an installation that has none (D-212);
  each issue audited. An EE license with `report` `none` is uploaded with the CE
  license with `none` that D-212 says always comes with it, both signed offline. The server checks
  the CE license as the governance plane does (signed by a key marked `ee`, `edition` `ce`, the same
  `sub`, `report` `none`, an `iat` later than any CE license it issued that installation), and
  stores and first delivers the two together or neither, so it never delivers the EE license
  without the CE license; the CE license stays deliverable alone once the EE license ends.
- Revocation by `jti` and by `kid`; each revocation reminds the staff member to open the pull
  request in eh-os that adds it to the release's file.
- Reports: the signed report checked (`aud`, replay by `jti`), the answer with revocations and new
  licenses, the SHA-256 of the last body kept per installation.
- The CE key read from its secret, whose version `ehos.yaml` does not pin. Production holds the
  real key; staging, a second production environment, and previews hold throwaway keys whose
  `kid` never enters eh-os's file.
- A test that replays the examples from phase 3, copied into the repository, against the server.
- On EmpoweredHouse's installation: the production and staging environments; the CE key made, and
  the EE key and both standby keys made and kept in 1Password (D-248); only the founders hold the roles D-236
  names; review by a second person on `main`, enforced for administrators; the D-140 `external` mail agreement for
  production and the SMTP relay.

What shipped (19 December 2026). On 18 December 2026, the staff-first plan in `ehos_license`
(`docs/plans/2026-12-18-staff-first.md` there) replaced the customers' accounts and their sign-in
by email above: an installation registers with no account, by a code and a link sent by email, and
staff work in a back office at `/`. The rest of this list holds.

- In `ehos_license`: the contract [#32](https://github.com/EmpoweredHouse/ehos_license/pull/32); registration with no account [#33](https://github.com/EmpoweredHouse/ehos_license/pull/33); the back office
  and erasure [#35](https://github.com/EmpoweredHouse/ehos_license/pull/35), [#43](https://github.com/EmpoweredHouse/ehos_license/pull/43), [#47](https://github.com/EmpoweredHouse/ehos_license/pull/47), [#50](https://github.com/EmpoweredHouse/ehos_license/pull/50); a key's revocation refused while a license it
  signed is held [#44](https://github.com/EmpoweredHouse/ehos_license/pull/44); the Enterprise request [#41](https://github.com/EmpoweredHouse/ehos_license/pull/41), renewal for the next period [#51](https://github.com/EmpoweredHouse/ehos_license/pull/51), and
  their review [#52](https://github.com/EmpoweredHouse/ehos_license/pull/52); the judge's local run, end to end, and the docs [#54](https://github.com/EmpoweredHouse/ehos_license/pull/54). The server replays
  the protocol's examples 01 to 25.
- In eh-os: the protocol and D-212 amended
  ([#2685](https://github.com/EmpoweredHouse/eh-os/pull/2685)); the request from the License page
  and EHOS's API ([#2687](https://github.com/EmpoweredHouse/eh-os/pull/2687),
  [#2691](https://github.com/EmpoweredHouse/eh-os/pull/2691)); the docs for `ehosctl` 0.74.0
  ([#2693](https://github.com/EmpoweredHouse/eh-os/pull/2693)); release 0.45.0
  ([#2692](https://github.com/EmpoweredHouse/eh-os/pull/2692)).
- In ehos-tools: `ehosctl license request-enterprise`
  ([ehos-tools#1708](https://github.com/EmpoweredHouse/ehos-tools/pull/1708)), released in
  `ehosctl` 0.74.0.

- [x] `ehos_license`'s CI
- [x] `curl https://get-license.empowered.house/` answers
- [x] production runs the build with the Enterprise request (20 December 2026)
- [ ] the license server signs EE licenses online, under the plan "Enterprise licenses signed
  online" in `ehos_license`
- [ ] EmpoweredHouse's installation, on the release that carries the five keys of D-254, registers
  and gets a CE license, then an EE license, from `get-license.empowered.house`

## Phase 5: eh-os online — registration and the report

The installation registers, reports, and picks up what the answer brings.

Done when: `mix test` is green on the examples, including a server that refuses the connection and
one that never answers, `mix precommit` is green, and the `ehosctl` pull request in ehos-tools is
merged. Stop after: yes.

- `lib/ehos/licensing/` (modified):
  - registration: the device authorization grant on the client's side, through the egress proxy,
    with `cacerts: :public_key.cacerts_get()`, no redirect, the 10-second bound and a bounded size;
  - the report: one node sends it, under a lock of its own (`pg_advisory_xact_lock` on a key of its
    own, as `lib/ehos/assistants.ex` does), claiming `next_report_at` and committing before the
    call, recording the result after it, and skipping while an upgrade is in progress;
  - the answer: new licenses, revoked licenses and a revoked `kid`, each written with the version
    raised;
  - the exact body of the last report, kept.
- The License page (modified): "Register", "Check now", the last report's body and its result.
- The routes for `register`, `refresh` and `report`, their rows in `docs/ehosctl.md` and
  `docs/installation-api.md`.
- ehos-tools: `ehosctl license register`, `refresh` and `report`, in a pull request there.
- Tests first: the client against a fake server that answers from the examples; a refused
  connection and a server that never answers leave the license in force and fail within the bound;
  two report processes send one report.
- [ ] `mix test test/ehos/licensing`
- [ ] `mix precommit`
- [ ] a changelog fragment

## Phase 6: live, and the run on Kestrow

The production keys go into a release, the address is set by default, and Kestrow runs the
checklist.

Done when: each item of "Expected" holds on Kestrow, recorded on this phase's issue. Stop after: yes.

- `priv/licensing/keys.json` (modified): the five public keys of D-254, made in phase 6 of the plan
  "Enterprise licenses signed online" in `ehos_license`.
- `deploy/charts/ehos/values.yaml` (modified): the address defaults to
  `https://get-license.empowered.house`. This merges only once the server answers.
- Releases of EHOS and `ehosctl`, as `docs/releases.md` says.
- On Kestrow: upgrade, then the checklist:
  - [ ] the License page shows "unregistered";
  - [ ] `ehosctl license register`: the code, the page on `get-license`, then CE;
  - [ ] staff issue EE, and the license server signs it at the next answer; "Check now"; the page
    shows EE;
  - [ ] the last report's body hashes to the server's SHA-256;
  - [ ] the server scaled to zero: the governance plane restarts, the page shows EE, "Check now"
    fails within 10 seconds, a deployment succeeds;
  - [ ] the same with a server that accepts the connection and never answers.
- The architecture, with the `ehos-dev:architecture` skill: `editions-and-licenses` moves to Built.

## Docs

- `docs/licensing.md` (phase 0) and `docs/licensing-protocol.md` (phase 3), new.
- `docs/ehosctl.md` and `docs/installation-api.md`: the `license` routes (phases 2 and 5).
- `docs/INSTALLING.md`: the license server's address, registration, and turning the call off for an
  installation with no internet access.
- `docs/architecture/platform/editions-and-licenses.md`: what runs (phases 1, 2 and 6).
- When the plan ships, what outlives it moves to those pages, and the status line here says
  `shipped`.
