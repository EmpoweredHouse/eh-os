---
status: accepted
date: 2026-10-16
decision-makers: [Emil]
consulted: [the platform area's review on #542; eh-os's release workflow; ehos-tools' ehos_app installer; eh-os-contract's eh_os_contract_auth]
---

# D-111 · The `ehos.yaml` schema is served by each installation and carried by `eh_os_contract_auth`, not attached to a release or copied into a project

Amends [D-51](0051-ehos-yaml-is-defined-by-ehos.md) in one clause: where an offline copy of the
schema comes from. D-51's decision, that EHOS alone defines `ehos.yaml` as a versioned JSON Schema
and checks a file against it, is unchanged.

## Context and problem statement

D-51 said each EHOS release carries the `ehos.yaml` JSON Schema as a file of the release, and that the
application template writes the release's copy into a project's `.ehos/`, compared with the release's
by a test. That way a repository, an editor or CI can use a copy pinned to a version without
reaching any installation.

Neither holds today, and the writing of the platform area found it (#542):

- An EHOS release attaches `release.json` and the server modules. It attaches no schema file
  ([releases.md](../releases.md#releasejson)).
- `eh_os_contract_auth`, the eh-os-contract package that writes an application's manifest, carries
  each released version of the schema unchanged in its `priv/schemas/`. A test pins each file's SHA-256
  to EHOS's, and it checks `ehos.yaml` against the schema before it writes the manifest.
- `ehos_app` 0.9 removed the `.ehos/` copy it wrote from 0.2.0 to 0.8.1, and points the file's
  `# yaml-language-server` comment at the same version in the dependency, at
  `deps/eh_os_contract_auth/packages/eh_os_contract_auth/priv/schemas/ehos.yaml/`.
- Each installation still serves every version it accepts at `/schemas/ehos.yaml/<version>.json`.

So D-51's clause describes a mechanism that was never built on the release side and was undone on the
template's side. The question is whether to build it or to record what was built instead.

## Decision drivers

1. **One copy per project.** A project already depends on `eh_os_contract_auth`; a second copy of
   the same file in `.ehos/` is one more thing to keep in step.
2. **Offline and pinned.** An editor and CI can check a file without reaching an installation,
   against the version the project uses.
3. **Byte for byte EHOS's.** Every copy of a version is EHOS's file, checked to be so, never a second
   definition.
4. **Nothing to build for a promise no one uses.** No tool reads a schema attached to a release.

## Considered options

1. **Record what was built**: the schema is served by each installation and carried, pinned by
   checksum, by `eh_os_contract_auth`. Releases attach no schema, and projects keep no copy.
2. **Restore D-51 as written**: attach each version's schema to every EHOS release, and have the
   application template write the release's copy into `.ehos/` again, with a test comparing them.
3. **Attach to releases only**: add the schema to EHOS's release assets, and leave the project to
   find it in `eh_os_contract_auth`.

## Decision outcome

Chosen option: **"Record what was built"**, decided by the user on 16 October 2026, because it meets
every driver with nothing new to build. A project reads the schema from the dependency it already
has, at the version that dependency pins, and a test there holds the copy to EHOS's bytes.

D-51's clause now reads: *Each EHOS installation serves every version of the schema it accepts at
`/schemas/ehos.yaml/<version>.json`. `eh_os_contract_auth` carries each released version unchanged,
pinned by its SHA-256, and a project's editor and CI use that copy. An EHOS release does not attach
the schema, and the application template keeps no copy of it in the project.*

The rest of D-51 is unchanged. That includes:

- EHOS's repository is where every version is defined (`priv/schemas/ehos.yaml/`);
- a released version is frozen;
- EHOS's validator is the only one that decides.

### Consequences

- Good, because a project holds one copy of the schema, the one its manifest's writer already
  checks against (driver 1).
- Good, because the copy a project uses is pinned by the version of `eh_os_contract_auth` it
  depends on, and works offline (driver 2).
- Good, because every copy is held to EHOS's bytes by a checksum test (driver 3), and nothing is
  built (driver 4).
- Bad, because a version EHOS accepts is usable by a project only once `eh_os_contract_auth`
  carries it: the package refuses to write a manifest for a version it has no copy of. Today EHOS
  accepts `ehos.yaml/v4`, which is not released, and `eh_os_contract_auth` carries v1 to v3. This
  holds whatever this record decides, since the package checks the file before it writes the
  manifest; an editor can meanwhile read a newer version from an installation's `/schemas`.
  [docs/ehos-yaml.md](../ehos-yaml.md) keeps its example at the newest version a project can use.
- Bad, because the only pinned offline copy is inside an Elixir dependency. A workload not made
  from the application template, in another language or before its dependencies are fetched, has
  no offline copy pinned to its version and must ask an installation. Its editor's path also
  follows the dependency's layout, which changes if the package moves. Mitigated, for now, by every
  application EHOS runs being made from the application template; a release asset (option 2 or 3)
  is the answer if that stops being so.
- Bad, because the copy's integrity rests on a test in another repository. Mitigated by that test
  pinning each file's SHA-256, and by EHOS's own check at deployment, which is the one that
  decides.

### Confirmation

- `eh_os_contract_auth`'s tests pin each schema file's SHA-256 to EHOS's
  ([`ehos_yaml_test.exs`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_auth/test/ehos_yaml_test.exs)).
- `test/ehos_web/controllers/schema_controller_test.exs` holds the route EHOS serves the schemas
  at.
- ehos-tools' installer tests
  ([`ehos_app_install_test.exs`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_app/test/ehos_app_install_test.exs))
  hold that a new project has no `.ehos/` copy, that an unchanged copy is removed and the comment
  pointed at the dependency, and that a changed copy stays.

## Pros and cons of the options

### Record what was built

- Good, because one copy, already pinned and checked.
- Bad, because a newer version waits for `eh_os_contract_auth` to carry it.

### Restore D-51 as written

- Good, because a release would be self-contained, and a workload in any language would have a
  pinned offline copy.
- Bad, because it rebuilds a second copy in every project, which `ehos_app` removed for being one
  more file to keep in step, and adds a release asset no tool reads.

### Attach to releases only

- Good, because the schema would sit beside each release for anyone who wants it, a workload in
  another language included.
- Bad, because no tool reads it there, and an installation already serves it.

## More information

Decided under [#542](https://github.com/EmpoweredHouse/eh-os/issues/542), where the user's choice is
recorded. Accepted by the user on 16 October 2026. The installer's change is in
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehos_app) (`ehos_app`
0.9). [docs/ehos-yaml.md](../ehos-yaml.md) says where each copy is.

Revisit if a tool needs the schema without `eh_os_contract_auth` and without an installation to ask.
