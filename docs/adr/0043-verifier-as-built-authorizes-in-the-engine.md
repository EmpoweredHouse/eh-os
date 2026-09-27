---
status: proposed
date: 2026-09-27
decision-makers: []
consulted: [ehos-contract v2, §16 D14; eh_os_contract_auth as merged]
---

# D-43 · Applications are authorized by the engine, which asks `eh_os_contract_auth` before a command runs, and an application's name in EHOS is its domain's name

Amends [D-34](0034-verifier-in-ehos-contract.md), which is accepted and is not rewritten. Touches
[D-32](0032-application-manifest.md) on one point, the name a capability is derived from.

## Context and problem statement

`ehos-contract` built the verifier D-34 asks for. It is the package `packages/eh_os_contract_auth`,
merged to that repository's `main` on 27 September 2026 in two pull requests:

- [EmpoweredHouse/eh-os-contract#19](https://github.com/EmpoweredHouse/eh-os-contract/pull/19),
  verification and the key store (merge `737428f`);
- [EmpoweredHouse/eh-os-contract#20](https://github.com/EmpoweredHouse/eh-os-contract/pull/20),
  authorization, the Plug and the test helper (merged into #19's branch as `a2a056b`, and into
  `main` with it).

Its [README](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_auth/README.md)
is the reference for what follows. On most points it is D-34 as written:

- `verify/2` accepts `alg: "Ed25519"` only, takes the `kid` as the RFC 7638 thumbprint, compares
  `iss` and `aud` exactly and checks `exp`. It returns D-34's six reasons;
- keys live in a table in the application's database. They are loaded at start and then fetched,
  every five minutes, and early on an unknown `kid` at most once per thirty seconds. A failed fetch
  changes nothing, a first start without EHOS refuses with `:no_keys`, and
  `EhOsContract.Auth.ready?/0` answers for the health check;
- every decision is one row in `eh_os_contract_auth_decisions`, refusals included.

On five points it differs from D-34. An accepted record is not rewritten
([README](README.md)), so the differences are recorded here, and one of them needs an answer from
EHOS's side before the manifest task is built.

1. **Authorization is a gate, not a call.** There is no `authorize/3` for the host to call. The
   engine's `dispatch` and `query` ask an `EhOsContract.Authorizer` behaviour,
   `authorize(actor, request)`, before the dispatch transaction opens, and `EhOsContract.Auth`
   implements it. D-34 chose a call because a gate would make every job and backfill carry a
   credential. Contract v2 answers that differently. What the application's own code issues, a
   reaction or a `:system` actor of the domain, is checked against the contract's `by:` or
   `recorded_by:` and never reaches the `Authorizer`. Only a call that arrives with a credential
   does (v2 §16, D14, and its note of 26 September).
2. **The test helper is keyed by capability, not by command.**
   `assert_every_entry_refuses(contracts, %{"<capability>" => fn token -> ... end})` fails on a
   declared capability with no entry and on an entry that is not declared. It calls each entry
   with a credential holding every other capability, and asserts a `refused` row with
   `missing_capability` and nothing new in the engine's log or in `eh_os_contract_commands`.
   `credential(sub, cap, scp \\ %{})` signs with a key that can be pinned only in tests.
3. **Capabilities are named after the domain, not the application.** v2 derives
   `<domain>.<command>` and `<domain>.<query>` for capabilities and `<domain>.<actor>` for roles,
   where `<domain>` is the `name:` of the application's one `EhOsContract.Domain` (v2 §4.1, §16
   D14). D-32 and D-34 say `<application>.<command>`, and EHOS enforces it: the manifest refuses a
   capability or role outside the application's namespace ([manifest.md](../manifest.md#the-document),
   [C-2](../ADR.md#c-2)). For TaxVision the two coincide. For an application whose domain is not
   named as the application, a generated manifest would be refused, or EHOS would issue
   capabilities the verifier never matches.
4. **An allowed command leaves two rows.** The package's row records that the credential allowed
   the call. The engine's row in `eh_os_contract_commands` records what became of the command,
   which can still fail an invariant. D-34 speaks of one row per call.
5. **The engine has more than five tables.** D-34 says the audit table joins "the other five". On
   `main` at `6aacc53` the engine's migrations create nine: five in V01, `eh_os_contract_commands`
   in V03, and three in V04. The package adds two of its own, for keys and for decisions.

One further difference is only a name. A token that is not in EHOS's shape is `:bad_signature` in
the package, where EHOS's own verifier says `:malformed`. The package keeps D-34's six reasons, and
this record keeps them too.

## Decision drivers

1. A host cannot let a credential through unchecked by forgetting a line
   ([FM-21](../TESTING.md#authority), [P-4](../TESTING.md#a1-the-nine-properties)).
2. A job, a reaction or a backfill never needs a credential ([D-07](../ADR.md#d-07)).
3. One name for one capability, from the contract to the manifest, the console, the credential and
   the verifier ([D-15](../ADR.md#d-15), P-2). Nothing typed by hand can drift.
4. An application's namespace in EHOS stays a DNS label that names the application, since it is
   also the audience `<application>/<environment>` ([D-33](0033-credential-format-and-keys.md)).
5. Records say what the code does. A reader who checks D-34 against the package should not find it
   wrong without a record that says why.

## Considered options

Differences 1, 2, 4 and 5 are recorded as built, since the code exists and meets D-34's drivers
better than D-34's own text. Nothing else was on the table for them, and the reasons are below.
Difference 3 has three options:

1. **An application's name in EHOS is its domain's name.** The manifest task writes the domain's
   `name:` as the manifest's `application`. EHOS keeps `<application>.<command>` and checks it as
   today, and the two conventions become one.
2. **The manifest names the domain separately.** `ehos.manifest/v2` gains a `domain` field, EHOS
   checks capability and role names against it rather than against `application`, and the console
   shows `<domain>.<command>` under an application of another name.
3. **`ehos-contract` names capabilities after the application.** The engine takes the application's
   name from configuration, for example the application part of the audience, and derives
   `<application>.<command>`.

## Decision outcome

**Authorization is the engine's gate.** The seam D-24 called "the resolver" and D-34 called
`authorize/3` is `EhOsContract.Authorizer`, which the engine asks before the dispatch transaction
opens, and `EhOsContract.Auth` is its implementation for EHOS's credentials. The criterion is where
a call comes from, not the kind of actor making it: a call with a credential is asked of the
`Authorizer`, and what the application's own code issues is held to `by:` and `recorded_by:`. An
implementation can narrow what a credential grants but not widen it, since the engine runs
`Authorizer.check/2` again after `:ok` and raises if it refuses. D-34's revisit condition, "if
hosts are found skipping `authorize/3`", is settled the other way before anyone could skip it.

**The helper replaces the generated denial test.** D-34, [D-15](../ADR.md#d-15)'s consequence and
[D-40](0040-queries-in-the-contract-with-scope.md) (proposed) speak of a denial test the engine
generates per command. The engine cannot drive a host's entry point, so the helper takes one
function per capability from the host and fails on any capability left out. It proves the
missing-capability refusal at every entry point the host maps. D-40's second refusal, a scope value
outside the grant, is `:outside_scope` in the engine's `check/2`, tested in `ehos-contract`'s own
suite. Whether the helper drives it too is left to D-40.

**Two rows for an allowed command, one for a refused one.** A refusal is written by the package
and stops the call before the engine's transaction opens, so no fact and no command row follows. An
allowed call writes the package's row, then the engine's `eh_os_contract_commands` row with the
command's outcome. FM-21's evidence is the package's table.
[TESTING.md](../TESTING.md#authority) is unchanged: FM-21 asks for the decision's row, and that
row is the package's.

**Chosen for the name: option 1, "an application's name in EHOS is its domain's name"**, because it
keeps one string for the namespace, the audience and the prefix of every capability and role, and
changes nothing EHOS has built. The manifest and the console go on assuming
`<application>.<command>`, and `<application>` is the domain's `name:` for any application built
on `ehos-contract`. A domain's name must therefore also be a DNS label, which leaves lowercase
letters and digits, starting with a letter, since an atom cannot hold a hyphen and a DNS label
cannot hold an underscore. The manifest task refuses a domain name outside that set when it is
built (`ehos-contract` E10). This is the naming question the user answers with this record:
option 2 is the alternative if an application's name must be free of its code.

### Consequences

- Good, because a host cannot forget to authorize. D-34's worst consequence, "a host that forgets
  to call `authorize/3` is unprotected", no longer applies.
- Good, because jobs and reactions still need no credential, which was D-34's reason for a call.
- Good, because the helper fails when a capability is added without an entry, and when an entry
  names one that no longer exists, so the list cannot rot in either direction.
- Good, because one name travels unchanged from `by:` to the console, the credential and the row.
- Bad, because the gate trusts the actor the host hands it. Verifying the credential is still the
  host's wiring, through `EhOsContract.Auth.Plug` or `verify/2`. A host that builds a `:system`
  actor for a call that came from outside, or a credential actor from a token it never verified,
  passes the engine. The helper catches the first when the entry is mapped, since no `refused` row
  appears. It does not catch the second, because a token that lacks the capability is still
  refused. Mitigated by the Plug being the documented path, and by the sandbox using it.
- Bad, because every call with a credential writes one more row, committed before the engine's
  transaction, and for a query it is the only write. The package's README documents the cost and
  leaves retention to the application.
- Bad, because an application's name is fixed by its code. Renaming an application is renaming its
  domain, and a name with a separator, such as `tax-vision`, cannot come from a domain at all.
- Bad, because the helper covers only the entry points the host maps. It proves that each mapped
  one refuses, not that no other path reaches the engine with a credential actor. That is D-34's
  limit, unchanged.
- Neutral: when this record is accepted, three texts that speak of a generated denial test are
  corrected in the same way D-40 did, with a dated note: D-15's consequence in
  [ADR.md](../ADR.md#d-15), the "Generated denial tests" row of
  [TESTING.md §A.3](../TESTING.md#a3-testing-the-checkers), and D-40's confirmation if D-40 is
  still open. They are left as they are while this record is proposed.

### Confirmation

- In `ehos-contract`, already on `main`: the package's tests of `verify/2`, of the key store's
  branches listed in D-34, and of the helper failing on a missing and on an undeclared entry.
- [FM-19](../TESTING.md#authority) and [FM-21](../TESTING.md#authority), in the closing test of
  Stage 4: a credential without the capability leaves a `refused` row in
  `eh_os_contract_auth_decisions` and nothing in `eh_os_contract_commands`; one with it leaves an
  `allowed` row and the command's own row.
- For the name, once the manifest task exists: a test in `ehos-contract` that a domain named
  outside the DNS-label set is refused by the task, and the acceptance already planned there, that
  the manifest generated for TaxVision equals EHOS's fixture
  `test/support/fixtures/manifests/taxvision.json`.

## Pros and cons of the options

### The application's name is its domain's name

- Good, because one string is the namespace, the audience and the prefix, as D-32 and D-33 assumed.
- Good, because nothing changes in EHOS's schema, its validation or its console.
- Bad, because the domain's name is constrained to the intersection of atoms and DNS labels.
- Bad, because an application cannot be renamed in EHOS without renaming its domain in code.

### The manifest names the domain separately

- Good, because an application's name in EHOS is free of its code.
- Bad, because a person reads `rehmed.reception` under an application called `clinic-desk`, and the
  prefix no longer says whose capability it is.
- Bad, because it changes an accepted schema and its validation: `ehos.manifest/v2` would carry the
  field and C-2's namespace check would move to it.
- Bad, because two applications could declare the same domain name, and so the same capability
  names. Bindings are per application, so nothing leaks, but the audit record and the console would
  show two different capabilities under one name.

### `ehos-contract` names capabilities after the application

- Good, because EHOS's text stays exactly right.
- Bad, because the contract would no longer derive its own names. They would depend on
  configuration, so the same contract would produce different capabilities in two applications, and
  its generated documentation could not print them.
- Bad, because it reverses a decision `ehos-contract` has taken and built (v2 D14), for a case no
  application has yet.

## More information

- `EmpoweredHouse/eh-os-contract`, `main` at `6aacc53`:
  - `packages/eh_os_contract_auth/README.md`;
  - `docs/adr/contract-v2.md` §4.1 (one domain per application), §11 as corrected by D14, §16 D14
    and its note of 27 September on the two rows;
  - `packages/eh_os_contract/lib/eh_os_contract/migrations/v01.ex`, `v03.ex` and `v04.ex`, the
    engine's tables.
- The package's refusal of a credential that lives too long, its refusal of `crit`, and its limits
  on the key fetch are not agreements with EHOS but constraints it imposes.
  [D-44](0044-issuer-publishes-credential-metadata.md) (proposed) takes them up.
- Revisit the name if an application needs a name its domain cannot have, or if one application
  ever holds two domains.
