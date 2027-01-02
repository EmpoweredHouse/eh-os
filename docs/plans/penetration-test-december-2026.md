# The penetration test of December 2026: repairs and answers

Status: planned · 2026-12-22 · target branch `main`

## In short

A penetration test stopped the console of a demo installation for about 10 minutes. The testers had
no account. A person who works in the console could not do anything in that time. The newest
release fixes that attack, but a slower form of it can probably still stop the console. The testers
also reported old libraries, open storage lists and weak settings in other places. This work
updates the installations and the applications, limits what a caller without an account can use,
and corrects the other places. At the end, a report answers each finding with its result and its
proof. The owners then know what is fixed, what is accepted as a risk, and why.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the phase it is on.

A phase's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the phase's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Penetration test of December 2026 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/40).
The plan runs beside the stages.

**Each phase runs in a new session of its own.** The user starts it, and gives a go before the next
one. A phase gets its issue from the "Stage step" template when it starts.

| Phase | State | Needs | Issue and pull requests |
| --- | --- | --- | --- |
| 1 · The demo installations run the newest release | ☐, paused | the user's access to both servers | |
| 2 · A long-poll request is bounded before it is read | ☑ | | [#2799](https://github.com/EmpoweredHouse/eh-os/issues/2799), [#2810](https://github.com/EmpoweredHouse/eh-os/pull/2810) |
| 3 · EHOS runs on a corrected Erlang | ☑ | | [#2800](https://github.com/EmpoweredHouse/eh-os/issues/2800), [#2811](https://github.com/EmpoweredHouse/eh-os/pull/2811) |
| 4 · The applications take the corrected libraries | ◐ | | [#2839](https://github.com/EmpoweredHouse/eh-os/issues/2839) |
| 5 · A release with phases 2, 3 and 6, on every installation | ☐ | 2, 3, 6; the user's access to the servers | |
| 6 · Limits, an alert and headers for callers without an account | ◐ | | [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840), first [#2808](https://github.com/EmpoweredHouse/eh-os/issues/2808): [#2933](https://github.com/EmpoweredHouse/eh-os/pull/2933), [#2976](https://github.com/EmpoweredHouse/eh-os/pull/2976), [#2977](https://github.com/EmpoweredHouse/eh-os/pull/2977), [#2979](https://github.com/EmpoweredHouse/eh-os/pull/2979), [ehos_license#146](https://github.com/EmpoweredHouse/ehos_license/pull/146) |
| 7 · The shared libraries and the application template | ☐ | 4 | |
| 8 · The other repositories, the storage and the domain | ◐ | for the storage and the domain (M2, M6, M7): the user's access to GCP, DNS and mail | [#2842](https://github.com/EmpoweredHouse/eh-os/issues/2842), [eh-ksef#16](https://github.com/EmpoweredHouse/eh-ksef/pull/16), [accrete#8](https://github.com/EmpoweredHouse/accrete/pull/8), [eh-surveys#8](https://github.com/EmpoweredHouse/eh-surveys/pull/8), [process-native-starter#10](https://github.com/EmpoweredHouse/process-native-starter/pull/10), [ehos_contract#828](https://github.com/EmpoweredHouse/ehos_contract/pull/828) |
| 9 · The retest and the report | ☐ | all the others | |

**Current:** phase 2 is merged (#2810): a long-poll request past 512 KiB, or one that does not say its length, is refused before EHOS reads it. Phase 3 is merged (#2811): `main` runs on Erlang/OTP 28.5.0.11 and Elixir 1.20.5. The code of phase 6 is merged: the bound on long-poll sessions (#2933), the limits for callers without an account (#2976), the headers of an answer with an error (#2977) and the alerts (#2979). The answers to M4, L1 to L13 and the load test are on #2840; L12 is corrected in ehos_license#146, which is not merged yet, and L11 waits for phase 1. No release has any of these phases yet.

**Next:** the code. On 23 December 2026 the user had no access keys to the servers of Macgraf and Kestrow,
and chose to correct the code first. Phases 4, 6 and the repositories of phase 8 can start now, side
by side; phase 7 follows phase 4. Phase 6 has the merge of ehos_license#146 left. Phases 1 and 5, and the deployments of
phase 4, wait for the access. **Until then both demo installations keep the faults of the reports.**

## Outcome

- A caller without an account cannot stop the console, or an application of EmpoweredHouse, with an
  attack that the reports describe or with the slower form found on 22 December 2026.
- Each finding of both reports has an answer with its proof.

## Judge

1. The tests that phases 2, 4, 6 and 7 add, in each repository's gate and in CI. The assistant runs
   them.
2. The attacks of the reports, repeated on the Kestrow installation in phase 9. The assistant runs
   them after the user gives a go for that run, with its time and its load. They never run on
   production.
3. The table of the final report, compared with the findings listed under
   [The findings and their phases](#the-findings-and-their-phases).

No row of [TESTING.md](../TESTING.md), "What closes each stage", fits a plan outside the roadmap.

## Expected

- With 64 unfinished long-poll requests from one address, and with 25 full ones of 7.9 MB, the
  console of Kestrow answers its health check, and the restart count of the governance pod stays
  the same.
- A LiveView join with its two tokens exchanged is refused on the console and on each application.
- Past the limits of phase 6, a caller without an account gets 429 with `Retry-After`.
- No row of the final report is without a status and a proof.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | When the demo installations are upgraded | When the user has access again: to the newest release of that day. Changed on 23 December 2026; it was "now to 0.46.0, and again in phase 5" | To wait with the code until the access is back: the code does not need it |
| 2 | How the work runs | Each phase in a new session, with a stop after it | One long session |
| 3 | The report | A record in `docs/evidence/`, in English, and a PDF in Polish for the testers and the owners | One document: the repository keeps English only, and the owners read Polish |
| 4 | The second factor at sign-in | Stays in [its own plan](a-second-factor-at-sign-in.md); the report links it | A copy of it here: two plans for one feature |
| 5 | The limits for callers without an account | Phase 6 writes a decision record first, with its own red team | Numbers chosen here, before they are measured |

The user approved the outcome, the judge, the phases and these choices on 22 December 2026.

## Red team

Skipped: each decision here is about the order of the work and is undone by an edit of this plan,
and the limits of phase 6 get a red team with their own record.

## Current state

The two reports are not in the repository. The user holds them: `ehos-pentest-report.pdf` (v1) and
`ehos-pentest-report-v2.pdf`, which repeats v1 and adds the load test and the denial of service.
What was checked against the code on 22 December 2026:

- **Versions.** The reports read LiveView 1.1.35 on Kestrow and 1.1.34 on Macgraf. By the lock
  files of the tags, that is EHOS 0.41 and 0.39 or earlier. CVE-2026-147458 (exchanged tokens) needs
  LiveView 1.1.36, and CVE-2026-121807 (memory) needs Phoenix 1.8.18; 0.46.0 has both.
- **The outage** was Macgraf's, not Kestrow's. Its cause is probably memory (`OOMKilled`). Nobody
  has read that in the cluster yet.
- **Long-poll.** `lib/ehos_web/endpoint.ex` bounds a WebSocket frame and the decode, not the
  long-poll body: Phoenix reads up to 8 MB, and
  [D-250](../adr/0250-every-request-body-is-read-up-to-64-kib-and-past-it-only-an-api-caller-whose-credential-verifies-sends-up-to-1-mib-two-at-a-time-on-a-node.md)
  names it as open. A bare endpoint with Phoenix 1.8.18 and the same socket limits used 576 MB with
  64 requests that sent all but 10 bytes of 7.89 MB and then waited; it used 266 MB with 25. The
  governance container has 512Mi, and one address may hold 64 connections. EHOS itself was not
  measured.
- **Erlang.** `.tool-versions` and `Dockerfile` pin OTP 28.5.0.7. Two critical TLS advisories are
  corrected later: CVE-2026-124286 in 28.5.0.9 and CVE-2026-129343 in 28.5.0.10. The testers did
  not see this.
- **Applications.** On `main`, ehos_kestrow_sales, ehos_kestrow_field_service, ehos_finance and
  ehos_taxvision lock a Phoenix before 1.8.18. The first two and ehos_taxvision also lock a
  LiveView from 1.2.14 to 1.2.16, which has CVE-2026-147458. ehos_rehmed has both corrections. All
  five accept long-poll with no bound of their own.
- **Limits.** `Ehos.Accounts` already refuses an email address after 10 wrong passwords in 15
  minutes, and a client address after more. The token endpoint counts only a client that proved its
  key.

## The findings and their phases

"First view" is the assessment of 22 December 2026. The phase confirms or changes it.

| Finding | What it says | Phase | First view |
| --- | --- | --- | --- |
| H1 | `ehos_contract_web` locks a LiveView with CVE-2026-147458, and `on_mount` is its only check | 7 | Real: its requirement also admits the faulty versions |
| H2 | eh-ksef has an old Erlang, Elixir and libraries, and parses XML with a DTD | 8 | Real |
| M1 | CVE-2026-147458 on the consoles of Kestrow and Macgraf | 1 | Real, corrected in the newest release |
| M2 | Two storage buckets list their files to anyone | 8 | Real, still open |
| M3 | accrete gives API keys to the code of a pull request | 8 | Real |
| M4 | Sign-in and reset do not check the form of an email address | 6 | Probably unfounded: the mail goes to the stored address, which is validated |
| M5 | `ehosctl` is a client of every installation | 7 | Intended; to be documented |
| M6 | DMARC, SPF, DNSSEC, CAA and MTA-STS of the domain | 8 | Real |
| M7 | Hosts with no route answer with Traefik's certificate | 8 | 5 of the 6 named hosts have no record now; `www.ehos` has one |
| M8 | Applications send a weak CSP, and a cookie without `__Host-` | 7 | Real; the cookie is [ehos-tools#856](https://github.com/EmpoweredHouse/ehos-tools/issues/856) |
| L1 | Password attempts from many addresses | 6 | Partly answered: the limit for each email address exists; the rest is the second factor |
| L2 | No limit on the token endpoint, MCP, `/verify`, `/register`, reset and authorize | 6 | To be checked route by route |
| L3, L4 | Refusals of sign-in name what is wrong with the client or the token | 6 | To be decided: fix or accept |
| L5–L7 | HSTS without subdomains, missing headers, headers lost on 4xx | 6 | To be checked |
| L8–L10 | `security.txt`, two contact addresses, HTTP/2, OCSP | 6 | HTTP/2 is off on purpose |
| L11–L13 | MCP preflight on Macgraf, CSP of `/verify`, `/terms` is a draft | 6 | Preflight may be the old release: phase 1 checks it |
| L14, L15 | Public documents name internal modules; schemas can be listed | 8 | To be checked |
| L16 | eh-surveys passes a variable to a script of a pull request; actions are not pinned in 5 repositories | 8 | To be checked |
| L17–L19 | `ehosctl` and a plain-HTTP address in its file, its token file's mode, 302 or 404 names routes | 7 | To be checked |
| Information | Personal addresses in commits, private names in public files, the other points of that list | 8 | To be answered one by one |
| Load test | About 200 to 250 requests a second, then connections are reset with no 429 and no alert | 6 | To be measured |
| CVE-2026-121807 | A caller without an account stops the console | 1, 2 | Real on Macgraf; the slower form is open in the newest release |
| Not in the reports | The slower long-poll attack; the Erlang version; the applications on Kestrow | 2, 3, 4 | Found on 22 December 2026 |

The numbering of L5 to L19 follows the groups of the reports, which do not number each point.

## Out of scope

- A test with an account: roles, access across companies, refresh tokens. The reports name it as
  their next step. The user orders it after phase 9.
- The second factor: decision 4.
- More than one governance replica, or automatic scaling. Phase 6 measures; a change of that kind
  gets a plan of its own.

## Phase 1: the demo installations run the newest release

Paused on 23 December 2026: the user has no access to the servers. If the release of phase 5 exists
when the access is back, this phase and phase 5 are one upgrade, to that release, with the checks of
both. The cluster may no longer have the reason of Macgraf's restarts by then.

Macgraf first, then Kestrow, from their versions to 0.46.0. The changelog between them has lines
that start with **Breaking:**. The session reads them first, and lists for the user what each one
means for these two installations. The license keys changed in 0.46.0, so an installation may need
a new registration.

Done when: both consoles run 0.46.0, a join with exchanged tokens is refused on both, and the issue
holds the reason of Macgraf's restarts, or says that the cluster no longer has it. Stop after: yes.

- No file of this repository changes, except this plan.
- Before the upgrade, because the upgrade removes it: the last state, the exit code and the restart
  count of Macgraf's governance pod, and its events.
- Before each upgrade: a backup exists, as `docs/INSTALLING.md` says. The user gives a go for each
  server.
- [ ] each version read before and after, with the application on it still answering
- [ ] the join with exchanged tokens, before and after
- [ ] the MCP preflight on Macgraf (L11)

## Phase 2: a long-poll request is bounded before it is read

A request to the long-poll path that says more than 512 KiB, or does not say its length, is
answered 413 and its connection closes. The bound is two of the WebSocket's largest messages: the
browser joins messages into one request, and
[#2799](https://github.com/EmpoweredHouse/eh-os/issues/2799) shows that 256 KiB would refuse a click
on a page of the console. Phoenix has no option for it, so it wraps the endpoint, as `EhosWeb.Plugs.CloseAfterLargeBody` does. A browser whose
WebSocket is blocked keeps the console: the reason D-46 gives to keep long-poll.

Done when: a test holds the bound; a measurement on EHOS itself, not on a bare endpoint, shows that
64 unfinished requests stay far below the container's memory; the console works over long-poll
alone, with a file upload; `mix precommit` is green. Stop after: yes.

- `lib/ehos_web/plugs/long_poll_body.ex` (new); `lib/ehos_web/endpoint.ex` (modified).
- `docs/architecture/cross-cutting/threat-model.md` (modified): the row of the console. A record or
  a note where D-46 and D-250 say that long-poll has no bound.
- Tests first: `test/ehos_web/body_limits_test.exs` (modified): over the bound, chunked, no length,
  a repeated length, and at the bound.
- [ ] the client's batches: whether several messages in one request can pass 256 KiB. If they can,
  the bound changes, and the issue says why
- [ ] `mix precommit`
- [ ] a changelog fragment, kind Security

## Phase 3: EHOS runs on a corrected Erlang

OTP 28.5.0.11, or 28.5.0.10 at least. First, the session checks that the builder image exists for
Elixir 1.20.4 on Debian trixie: one query of 22 December 2026 listed none. If there is none, it
stops and gives the user the options.

Done when: the image is built on the new version, Cluster passes, and the issue says for each
advisory whether it reaches EHOS and how. Stop after: yes.

- `.tool-versions`, `Dockerfile` (modified), with the digest of the image; any other pin in
  `.github/workflows/`.
- A proposal on the issue: what can report an advisory of Erlang in CI, since the audits of `mix`
  read Hex packages alone.
- [ ] `mix precommit`, and CI's Cluster job
- [ ] a changelog fragment, kind Security

## Phase 4: the applications take the corrected libraries

ehos_kestrow_sales, ehos_kestrow_field_service, ehos_finance, ehos_taxvision and ehos_rehmed: Phoenix
1.8.18 or later, LiveView 1.2.17 or later, Plug as the audit asks, and a bound on long-poll. An
application that needs no long-poll turns it off; another takes the bound of phase 2.

Done when: `main` of each repository has the corrected libraries and the bound, a test shows the
bound, and its gate is green. The deployments, and the join with exchanged tokens on each deployed
version, wait for the user's go and access; the issue lists what waits. Stop after: yes.

- In each repository: `mix.exs`, `mix.lock`, the endpoint (modified); one pull request each.
- Tests first: the endpoint's test in each repository (new or modified): a long-poll body past the
  bound is refused, or the path answers 404.
- The session first asks which of the five are deployed, and where. The user gives a go for each
  deployment to production.
- [ ] each repository's own gate

## Phase 5: a release with phases 2, 3 and 6, on every installation

The release also brings the correction of Plug that is on `main` since 22 December 2026.

Done when: Kestrow, Macgraf and production run the release, and 64 unfinished long-poll requests do
not restart Kestrow's console. Stop after: yes.

- The `ehos-dev:release` skill; no code of its own.
- The user gives a go for the release, for each installation and for the attack on Kestrow.
- [ ] the restart count before and after the attack

## Phase 6: limits, an alert and headers for callers without an account

First [#2808](https://github.com/EmpoweredHouse/eh-os/issues/2808): many long-poll sessions, each under
the bound of phase 2, stop the console. It is the most serious open fault, so its limit is decided
and built before the others, in a pull request of its own.

Then a measurement: what each public route costs, and which of them has no limit. Then a decision
record: which limits, where they are counted (the ingress controller or EHOS), and how an office
behind one address keeps working. Then the build.

Done when: a test for each public route shows 429 with `Retry-After` past its limit; a restart of
the governance plane, and a rise of refused connections, reach a person who looks after the
installation; 115 long-poll sessions from one address do not stop the governance image at 512Mi;
each of M4, L1 to L13 and the load test has its answer on the issue, except what only a server can
show (L11), which waits for phase 1. Phase 5 releases and installs the changes. Stop after: yes.

- `docs/adr/` (new record), accepted by the user before the build.
- `lib/ehos_web/router.ex`, `lib/ehos_web/plugs/rate_limit.ex`, `lib/ehos/sign_in/token.ex`,
  `lib/ehos_web/endpoint.ex` (modified); `deploy/charts/ehos/` where the record says so.
- `docs/refusals.md`, `docs/INSTALLING.md`,
  `docs/architecture/cross-cutting/threat-model.md` (modified).
- The license server, `/verify` and `/terms` are not in this repository: the session finds where
  they live before it changes them.
- Tests first: `test/ehos_web/anonymous_limits_test.exs` (new), `test/ehos_web/endpoint_test.exs`
  (modified) for the headers of an answer with an error.
- [ ] `mix precommit`, and CI's Cluster job if the chart changes
- [ ] changelog fragments

## Phase 7: the shared libraries and the application template

`ehos_contract_web` refuses a LiveView with CVE-2026-147458: 1.1.36 or later, or 1.2.17 or later. An
application made from the template sends a full CSP and a cookie named with `__Host-`, and the
applications of phase 4 take both. `ehosctl` answers L17 to L19, and its page says why one client
serves every installation (M5).

Done when: a project that asks for a faulty LiveView with `ehos_contract_web` does not resolve; the
tests of the template hold the CSP and the cookie; the applications send both; the releases are
published. Stop after: yes.

- ehos_contract: `packages/ehos_contract_web/mix.exs`, and the lock files of the packages and of
  `sandbox/` (modified).
- ehos-tools: `packages/ehos_app/` (the installer and its tests), `packages/ehosctl/` (modified).
- Both repositories are public: `CONTRIBUTING.md`, "What leaves eh-os", comes first. An open fault
  of an installation is not described there.
- Tests first, in each package. A new cookie name signs people out of an application once: the
  changelog says so.
- [ ] each repository's gate, and its changelog fragment

## Phase 8: the other repositories, the storage and the domain

The repositories come first and need no access to a server. The storage and the domain wait until
the user has that access; the phase stays open until then.

Done when: a check from outside, with its output on the issue, shows each point corrected, or the
user accepted it as a risk. Stop after: yes.

- eh-ksef: Erlang, Elixir, the libraries, and XML with no DTD, with a test that such a document is
  refused.
- accrete: no key reaches the code of a pull request; actions pinned; `permissions:` set. The user
  decides whether to replace the two keys.
- eh-surveys, and the repositories whose actions are not pinned.
- The buckets `ehos` and `empowered-landings-visuals`: nobody outside can list them. The session
  first finds what reads them, so that no public page loses its pictures.
- The domain: the record of `www.ehos`, CAA, DNSSEC, MTA-STS, and DMARC in steps: read the reports
  of who sends mail, then `quarantine`, then `reject`. The last step can come after this plan; the
  report then says planned, with its date.
- L14, L15 and each point of the information list.
- The user makes each change in GCP, DNS and mail, or gives a go for it.

## Phase 9: the retest and the report

The attacks of the reports run again on Kestrow, and each check from outside runs again on every
host that the reports name.

Done when: the judge shows what is expected, and the user has the report. Stop after: yes.

- `docs/evidence/penetration-test-december-2026.md` (new), in English; the PDF in Polish, with the
  same rows, for the testers and the owners.
- For each finding: what the report said, our assessment, what was done, the proof, the date, and
  one status: **fixed**, **fixed before the test**, **risk accepted**, **unfounded** or **planned**.
  An accepted risk names who accepted it. A planned one links its issue.
- The report also answers the load test, the points of information and the reports' own limits, and
  names what the testers did not find.
- The PDF holds no detail that helps an attack still possible.
- [ ] `mix ehos.docs.check`
- [ ] the `ehos-core:retro` skill, then the milestone is closed

## Docs

`docs/architecture/cross-cutting/threat-model.md` in phases 2 and 6, `docs/INSTALLING.md` and
`docs/refusals.md` in phase 6, the pages of `ehosctl` and of the template in phase 7.
