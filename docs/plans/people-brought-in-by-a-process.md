# People brought in by a process (D-112)

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue, and those that span the plan on
[#719](https://github.com/EmpoweredHouse/eh-os/issues/719), the issue D-112 is built under
(`CONTRIBUTING.md`, "Where the work is recorded"). Everything this plan opens goes under the
[People brought in by a process milestone](https://github.com/EmpoweredHouse/eh-os/milestone/15).
It runs beside Stage 8, as the user decided on 20 October 2026, because a pilot application needs
it now.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · EHOS reads a grant rule in the manifest | ☑ | [#721](https://github.com/EmpoweredHouse/eh-os/issues/721); [#723](https://github.com/EmpoweredHouse/eh-os/pull/723), EmpoweredHouse/ehos-tools#329; follow-up [#722](https://github.com/EmpoweredHouse/eh-os/issues/722), done in [#822](https://github.com/EmpoweredHouse/eh-os/pull/822) and EmpoweredHouse/ehos-tools#375 |
| 2 · The contract says which roles an actor may grant | ☑ | [#729](https://github.com/EmpoweredHouse/eh-os/issues/729); EmpoweredHouse/eh-os-contract#392 |
| 3 · EHOS exchanges a person's credential presented by their application | ☑ | [#736](https://github.com/EmpoweredHouse/eh-os/issues/736); [#737](https://github.com/EmpoweredHouse/eh-os/pull/737) |
| 4 · A person grants and revokes a role through their application | ☑ | [#744](https://github.com/EmpoweredHouse/eh-os/issues/744); [#754](https://github.com/EmpoweredHouse/eh-os/pull/754) |
| 5 · The application's side of a grant, in `eh_os_contract_auth` | ☑ | [#773](https://github.com/EmpoweredHouse/eh-os/issues/773); EmpoweredHouse/eh-os-contract#397, EmpoweredHouse/ehos-ledger#11, [#792](https://github.com/EmpoweredHouse/eh-os/pull/792), [#797](https://github.com/EmpoweredHouse/eh-os/pull/797); follow-ups [#777](https://github.com/EmpoweredHouse/eh-os/issues/777) (done in [#821](https://github.com/EmpoweredHouse/eh-os/pull/821)), [#796](https://github.com/EmpoweredHouse/eh-os/issues/796) |
| 6 · The console and `ehosctl` show the rules and the grants | ☑ | [#798](https://github.com/EmpoweredHouse/eh-os/issues/798); [#800](https://github.com/EmpoweredHouse/eh-os/pull/800), EmpoweredHouse/ehos-tools#363 |
| 7 · The architecture, the releases, and the pilot application taking it up | ◐ | [#810](https://github.com/EmpoweredHouse/eh-os/issues/810); [#811](https://github.com/EmpoweredHouse/eh-os/pull/811); releases [#812](https://github.com/EmpoweredHouse/eh-os/pull/812) (EHOS 0.14.0), EmpoweredHouse/eh-os-contract#398 (v0.8.0), EmpoweredHouse/ehos-tools#368 (ehosctl 0.19.0); EmpoweredHouse/ehos-ledger#12 |

**Current:** step 7 waits only for the pilot application to take it up on an installation upgraded to EHOS 0.14.0 ([#810](https://github.com/EmpoweredHouse/eh-os/issues/810)); the architecture is merged and every release is made.

## Context

[D-112](../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md),
accepted on 16 October 2026, lets a person bring someone into an application from the
application's own page: an accountant who names a client's representative in an accounting office's
application has also invited them, with `office.client` and nothing else. A rule in the contract,
`may_grant: [:client]` on the granting actor, says which roles of the same application an actor
may grant. The application presents the signed-in person's credential, exchanged for one addressed
to EHOS (RFC 8693); EHOS checks the rule against a role the person holds there, invites and binds
under [D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)'s lock, and
records the person, the workload and the rule. The application's own credential grants nothing.

**The call is made in the person's request**, as the user decided on 20 October 2026 (#719): the
application exchanges the credential and grants while the person's request is handled, after its
own command is recorded. A person's credential is never kept so that a job can grant later; when
EHOS cannot be reached, the application's page says the person was not invited and offers to try
again. Delivering the mail, and trying it again, is EHOS's.

It changes eh-os (the manifest, the token endpoint, the grant routes, the console),
eh-os-contract (the DSL, the manifest generator, the client in `eh_os_contract_auth`) and
ehos-tools (`ehosctl`). The steps are ordered so that `main` of each repository stays deployable:
EHOS reads the new manifest before the contract writes it, and serves the exchange and the grant
before the client calls them. An application that declares no rule sees no change.

What is there to build on: the token endpoint already serves one RFC 8693 exchange, D-110's for a
pipeline (`Ehos.DeploymentIdentities.Exchange`), and a workload already authenticates with
`private_key_jwt` as client `<application>/<environment>`; binding, inviting, the lock and the
audit are `Ehos.RoleBindings`, `Ehos.Accounts.invite_person/4`, `Ehos.Authority.lock_bindings/1`
and `Ehos.Audit.decide/4`; on the application's side `EhOsContract.Auth.Session.credential/3`
gives the person's credential and `EhOsContract.Auth.People` the client assertion.

## Steps

### 1 · EHOS reads a grant rule in the manifest

eh-os.

- A new manifest schema version in which a role may carry `may_grant`: the names of other human
  roles of the same application. `Ehos.Applications.Manifest.Role` refuses a rule that names
  itself, a role the manifest does not declare, a platform role or another application's role.
- The rule is part of the authority form and its digest (D-38, D-52), so a deployment that adds or
  widens one asks for `ehos.application.register` as any widening does (D-10), and
  `Applications.diff/2` reports it.
- `docs/manifest.md` describes the field; the console's application page lists, beside each role,
  the roles it may grant.
- Done when a manifest with a rule is accepted and one that breaks it refused, each case tested;
  a widened rule changes the authority digest; and manifests of the earlier versions read as
  before.

### 2 · The contract says which roles an actor may grant

eh-os-contract.

- `actor` takes `may_grant:`, a list of the domain's other `:human` actors. The domain's rules
  (D4) refuse a rule on a `:system` actor, one naming the actor itself, a name twice, an actor
  the domain does not declare or a `:system` one, and rules that lead back to an actor, as
  step 1 does in EHOS.
- The manifest generator in `eh_os_contract_auth` writes each role's `may_grant` and
  `ehos.manifest/v5` when some role has a rule, and the version it writes today otherwise. A
  rule naming an actor that holds no capability, and so is no role, raises with what to change.
- Done when the DSL's and the generator's tests cover each refusal, a domain with a rule
  generates a manifest step 1's EHOS accepts, and one without keeps its version and digest.
  Releasing the packages is the user's decision.

### 3 · EHOS exchanges a person's credential presented by their application

eh-os.

- The token endpoint tells its RFC 8693 exchanges apart by the subject token's type, so D-110's
  pipeline exchange keeps its path unchanged.
- The new exchange takes, from a workload's client authenticated with `private_key_jwt`, the
  credential that client's sign-in got for a person, and issues one addressed to EHOS: `sub` the
  person, `act` the workload (RFC 8693 §4.1), a minute at most and never past the subject token.
  It is refused for the terminal, a credential of another client or audience, an expired one, a
  disabled person, and a person whose roles there carry no grant rule; each exchange past the
  client's authentication is recorded.
- `EhosWeb.Plugs.APIAuth` admits such a credential only on a pipeline that says so, which step 4
  adds, and refuses and records it everywhere else.
- Done when tests, tagged `D-112`, show the exchange issued, each refusal, the D-110 exchange
  unchanged, and the credential refused on every existing route; `docs/` says what the endpoint
  accepts.

### 4 · A person grants and revokes a role through their application

eh-os.

- `POST /api/v1/role-bindings/grants` with the email, the name and the role, and
  `DELETE /api/v1/role-bindings/grants/:person/:role`, naming the person by id, under the same rule. Under D-47's lock EHOS checks that the person holds, in that
  application and environment, a role whose rule names the role asked for; creates the person
  if they are new and mails them the sign-in link, or binds the role to the person who exists,
  without a second person; refuses as `mail_required` when the installation sends no mail.
  Revoking unbinds the named role in that application and environment, whoever bound it.
- Each grant, revocation and refusal is an audit row naming the person, the workload and the
  rule; the invitation mail names the person who invited.
- A workload's own credential, and a person's credential not presented through the exchange, are
  refused on these routes. Admitted there, a presented scope holds the person, so the routes check
  the rule themselves and nothing else: a test shows that a presented credential cannot do there
  what the person's own could (#736's review). The routes keep the workload's calls apart from the
  person's in the API's rate limit.
- Done when D-112's Confirmation passes as tests tagged `D-112`, FM-18 in `docs/TESTING.md` has its
  row, and the routes are in `docs/ehosctl.md`'s table as routes a workload calls.

### 5 · The application's side of a grant, in `eh_os_contract_auth`

eh-os-contract, then eh-os.

- A client that, for the signed-in person of a request, exchanges their credential for this
  application at EHOS's token endpoint, authenticated as the application's sign-in client, and
  grants or revokes a role ([grants-api.md](../grants-api.md)). It returns EHOS's answer as data
  the page can show: the person and whether they are new, whether the link was mailed or held, a
  refusal by its code, or EHOS unreachable.
- It keeps no credential beyond the call and retries nothing on its own; the sign-in's client is
  all it needs, with no configuration of its own.
- Done when its tests in eh-os-contract run against a stand-in for EHOS built from
  `grants-api.md`, each answer and refusal covered; and when ehos-ledger's pages, which eh-os's
  Cluster tests sign a person in to, grant and revoke through it against EHOS itself
  (`test/cluster/browser_sign_in_test.exs`): a grant refused as `mail_required`, since that
  EHOS sends no mail, one beyond the rule refused, and a revocation made. eh-os-contract's
  sandbox has no EHOS to call. Releasing `eh_os_contract_auth` is the user's decision, and step
  7's.

### 6 · The console and `ehosctl` show the rules and the grants

eh-os and ehos-tools.

- A binding made by a grant keeps what it was made under: the rule, the role of the granting
  person whose rule names it, and the workload it came through, beside `granted_by`, which it
  already keeps. Today only the audit record holds them.
- Wherever the console shows role bindings (the bindings page, a person's roles, an environment's
  people), such a binding says so and names who made it and through which application; the
  application's page already lists each role's rule (step 1). `GET /api/v1/role-bindings` answers
  the same, and `ehosctl role-bindings list` shows it.
- Whether a person may also grant under a rule from `ehosctl`, without the application, is settled
  on this step's issue before it is built.
- Done when the console's and `ehosctl`'s tests cover what they show, and `docs/ehosctl.md` and
  its tests agree with the router.

### 7 · The architecture, the releases, and the pilot application taking it up

- The architecture's pages say what is built (`ehos-dev:architecture`): who may invite a person and
  how a workload principal comes to exist, where a grant is refused, and that the manifest's rule
  is written by hand until eh-os-contract is released. The concepts that cite D-112 are already
  Built.
- The releases, each the user's decision (`docs/releases.md`): EHOS, whose changes are under
  `## [Unreleased]`; `eh_os_contract` and `eh_os_contract_auth`, after which ehos-ledger moves off
  its pin to eh-os-contract's `main`; and `ehosctl`.
- The pilot application's page names a representative and invites them in the accountant's
  request, on an installation upgraded to the release; that is the application's own work, which
  this step waits for and links.

## Not in this plan

- Narrowing a granted role to one company: it waits for
  [D-40](../adr/0040-queries-in-the-contract-with-scope.md)'s scope values.
- Who controls the personal data of people from outside the company (#100), and erasing a person
  (#570).
- How the console tells people brought in by a process apart from the company's staff, which
  D-112 leaves open.
