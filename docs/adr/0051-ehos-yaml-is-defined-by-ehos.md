---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [ehos-tools packages/ehos_app/priv/templates/ehos_app.install/ehos.yaml.eex; eh-os-contract PLAN.md (commit 8854df2)]
---

# D-51 · `ehos.yaml` is defined by EHOS alone, as a versioned JSON Schema it publishes, and the console checks a file against it before anything is deployed

*Extended by [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) (accepted, 1 October
2026):* a new version of `ehos.yaml` gains a key naming the other applications a workload's pages
get a signed-in person's credentials for.

*Amended by [D-111](0111-the-ehos-yaml-schema-is-served-by-each-installation-and-carried-by-eh-os-contract-auth-not-attached-to-a-release-or-copied-into-a-project.md) (accepted, 16 October 2026):* an EHOS release does not attach the schema, and
the application template keeps no copy in `.ehos/`; a project's editor and CI use the copy
`eh_os_contract_auth` carries, pinned by its SHA-256, and each installation still serves it.

## Context and problem statement

`ehos.yaml` is how a developer says what their workload needs in order to run
([ARCHITECTURE.md §5.1](../architecture/ARCHITECTURE-legacy.md#51-what-a-workload-asks-for)). It is described today in
three places, and they already differ:

- ARCHITECTURE §5.1 gives an example with `app`, `needs` (database, secrets, capabilities),
  `publishes`, `serves` and `health`, and says EHOS reads it from Stage 6;
- the template in `ehos-tools` writes its own copy of that example and calls it a guess
  (`packages/ehos_app/priv/templates/ehos_app.install/ehos.yaml.eex`);
- `eh-os-contract` proposes a smaller file that holds only what the contract cannot know, from which
  the build generates the manifest (PLAN.md, 29 September 2026).

No schema exists anywhere, and nothing validates the file. Stage 5 is the first stage that acts on
it: a deployment's ports, exposure, health checks and database come from it
([ROADMAP](../ROADMAP.md#stage-5--the-first-deployment), [FM-28](../TESTING.md#environments-and-promotion)).
On 29 September 2026 the user asked for one owner and a hard decision: the format belongs to EHOS,
it is written down in a record, and the console checks a file against it.

## Decision drivers

1. One definition. Everything else (the template, the generator, an editor) refers to it and never
   restates it.
2. EHOS decides policy, so the file that asks EHOS for things is EHOS's to define. The contract is
   the process owner's, and `ehos.yaml` is the developer's runtime intent (§5.1).
3. A developer finds a mistake before a deployment is refused: in the editor, in CI, or in the
   console.
4. Language-neutral: a workload written in Go or Python declares its needs the same way
   ([§5.4](../architecture/ARCHITECTURE-legacy.md#54-what-the-platform-already-provides)).
5. Standard tools: a schema format editors and CI already understand.

## Considered options

1. **EHOS defines it as a versioned JSON Schema, published by EHOS**, and validates with it.
2. **`eh-os-contract` defines and validates it**, since its generator reads the file first.
3. **The template defines it**, and EHOS accepts what the template writes.
4. **No `ehos.yaml`**: runtime intent goes into the application's own configuration, read by the
   library.

And for the checker: in EHOS behind its API (chosen, above), in `ehosctl`, or as a package shared
by EHOS, `ehosctl` and the generator.

## Decision outcome

Chosen option: **"EHOS defines it as a versioned JSON Schema"**, because it is the only option with
one owner that also decides what the file asks for, and JSON Schema is what YAML editors and CI
tools already validate against.

**The definition.** `ehos.yaml` is YAML whose document satisfies the JSON Schema
`ehos.yaml/v1`, kept in this repository. Each EHOS installation serves it at
`/schemas/ehos.yaml/v1.json`, and each EHOS release carries it as a file of the release, so a
repository, an editor or CI can use a copy pinned to a version without reaching any installation. The page
`docs/ehos-yaml.md` explains it field by field and is checked against the schema in CI. Nothing
else describes the format. ARCHITECTURE §5.1 points to it. The template's file and
`eh-os-contract`'s generator point to it too, and their tests validate what they write against the
published schema.

**Version 1 holds what Stage 5 acts on:**

```yaml
# yaml-language-server: $schema=.ehos/ehos.yaml.v1.json
schema: ehos.yaml/v1
needs:
  database:
    engine: postgres
    version: ">= 16"
    migrate: [/app/bin/migrate]   # run before the workload starts, as the schema's owner
serves:
  - name: web
    port: 4000
    public: true                  # a request; EHOS decides whether to expose it
health:
  port: 4001                      # never exposed
  ready: /health/ready
  live: /health/live
```

- The schema's copy in `.ehos/` is the one the release carries, unchanged, as the template writes
  it. It is a copy of the definition, not another one, and a test compares it with the release's.
- **One `ehos.yaml` per image.** A repository holds one Elixir project, which may be an umbrella of
  many OTP applications, and builds one image: one workload. EHOS never sees the OTP applications
  inside it. What it sees is what listens: each endpoint that opens a port is one entry in `serves`,
  public or not, and an OTP application that opens none is not mentioned (§2.5).
- It names no application by default: an application's name is its domain's name
  ([D-43](0043-verifier-as-built-authorizes-in-the-engine.md)), and the generator takes it from
  there. Only a project whose contracts declare more than one domain says which of them this image
  is, in an optional `application` that must name one of those domains. With several domains and no
  `application`, the generator refuses rather than guess. It has no `publishes` and no
  capabilities of its own: those are the contract's, and the generator adds them
  ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)).
- It is strict. An unknown key, a duplicate key, an anchor or alias, or a value of the wrong type is
  refused, as a manifest is ([D-38](0038-manifest-schema-and-digest.md)).

**What is required, and what depends on what.** Each key is required, optional with a default, or
required only when another key is present. The schema says which, so a reader, an editor and the
validator see the same thing, and `docs/ehos-yaml.md` shows it as a table generated from the
schema. In v1:

| Key | Status |
| --- | --- |
| `schema` | Required |
| `application` | Optional. Required when the project's contracts declare more than one domain, which only the generator can see (above) |
| `needs` | Optional: a workload may need nothing |
| `needs.database` | Optional. When present, `engine` is required, and `version` and `migrate` are optional; without `migrate`, no migration runs |
| `serves` | Optional: a workload may listen on nothing but its health port. Each entry requires `name` and `port`; `public` is optional, `false` by default |
| `health` | Required, with `port`, `ready` and `live`: EHOS never starts a workload it cannot probe |

- The dependencies go into the schema itself, with JSON Schema 2020-12's `required`,
  `dependentRequired`, `dependentSchemas` and `if`/`then`. They are checked by the same validator
  and published with the schema, so an editor sees them too.
- What JSON Schema cannot express EHOS checks beside it, and the page listing the fields says so:
  serve names and ports are unique, and the health port is not a served port. That a port is an
  integer from 1024 to 65535 is in the schema.
- A default is applied when EHOS reads the file into its internal model, never written into the
  file or the manifest. So the developer's keys keep their values in the manifest, and a default
  that changes in a later version changes nothing a stored manifest says.
- Secrets (Stage 8) and the capabilities a workload needs from another application (the second
  application) are added when a stage needs them, each in a new version (below).

**Versions, and moving a file between them.** The format will change. The rules are those
Kubernetes follows for its API versions, where every version converts through one internal model:

- `schema` is required, and names the version the file is written in. A file without it is refused,
  never guessed at.
- A released version is frozen. Its JSON Schema is never edited, a correction included. Any change
  is a new version, adding a key too. The format is strict, so an EHOS that does not know a key
  refuses it rather than ignoring what it was asked for, such as a secret it would not provision.
- Every version EHOS accepts has its own schema and a parser into one internal model, the one the
  governance plane acts on. A newer version is reached from an older one by a conversion, a pure
  function kept beside the two schemas, so EHOS reads a file of any accepted version the same way.
- **A conversion never changes meaning.** For each old file of the corpus, the converted file is
  checked against one written by hand, and reading the old file and reading the converted one give
  the same internal model.
- EHOS accepts every version from the oldest one no record has retired. The checking page and the
  API say when a file is in an older version, and give the same file converted to the newest. That
  conversion is how a developer migrates, and `ehosctl` calls it from Stage 7. A version is retired
  by a record, after a period that record states, during which EHOS keeps accepting it and says so.
- What EHOS has stored is never rewritten. A manifest records the version of `ehos.yaml` it was
  generated from ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)), and EHOS reads
  a stored deployment's manifest through that version's parser, however old it is.

**The developer edits it; the deployment extends it.** `ehos.yaml` is the only file about runtime
the developer writes. At deploy, `eh-os-contract` reads it together with the contracts and generates
the application manifest. Every key of `ehos.yaml` appears in the manifest at the same path with the
same value, `schema` alone replaced by the manifest's, and the contract adds keys but never changes
one the developer wrote
([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)). The developer never edits the
generated manifest.

**The console checks it.** Two places, both calling the one validator:

- **A checking page**, open to anyone signed in: paste or upload an `ehos.yaml` and see each error
  with its path, or that the file is valid, and the manifest keys the generator will add. A bare
  `ehos.yaml` usually names no application, because the name is the contract's, so the page shows
  it as "from the contract, when the manifest is generated". Pasting a generated manifest instead
  shows the name, with everything else EHOS will act on. The page decides nothing, so it records
  nothing. The API offers the same check, for CI and, from Stage 7, for `ehosctl`.
- **The deployment page**, before a person confirms, validates the submitted manifest as a whole,
  shows what the application's authority adds or loses in that environment, and shows which need
  would be bound to what, or refused (FM-28). This is [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)'s
  check, and it is the only one that decides.

**Where the checker lives.** There is one validator, in EHOS, because the definition, the internal
model and the conversions between versions live there. The console's page and the API both call
it. `ehosctl` (Stage 7) calls the API, as it does for everything else, since no surface has a
private path ([ARCHITECTURE.md §5.7](../architecture/ARCHITECTURE-legacy.md#57-how-the-platform-itself-is-operated)).
Without an EHOS to ask, in an editor or in CI, the published schema checks the structure, required
keys and dependencies included, with any JSON Schema tool. `eh-os-contract`'s generator does the
same before it writes a manifest. Only the few rules beside the schema, and conversions, need
EHOS. A second implementation of those, in `ehosctl` or the generator, is not written: it would
drift.

### Consequences

- Good, because there is one definition, and three repositories that disagree today now refer to it.
- Good, because an editor with a YAML language server validates the file as it is typed, and CI can
  run the same schema without EHOS.
- Good, because the checking page lets someone who has never deployed see what EHOS will make of
  their file.
- Bad, because a change to the format now needs a pull request here and a matching change to the
  template and the generator. That is the cost of one owner, and the published schema is what their
  tests check against.
- Bad, because EHOS now reads `ehos.yaml` from Stage 5, a stage earlier than ARCHITECTURE said. The
  corpus of refusals in [TESTING.md A.3](../TESTING.md#a3-testing-the-checkers) starts in Stage 5
  with what v1 refuses, and Stage 7 completes it.
- Bad, because a JSON Schema validator becomes a dependency of the governance plane. It is chosen in
  the step that adds it, from what hex.pm maintains for draft 2020-12.
- Bad, because every version EHOS still accepts is a schema, a parser and a conversion it keeps
  and tests, until a record retires it. Freezing each version is what makes that bounded.
- Neutral: YAML is parsed into JSON's data model first, so the schema never sees YAML-only features.
  They are refused before validation.

### Confirmation

- A unit test validates the example in `docs/ehos-yaml.md` against the schema, and CI fails if they
  differ.
- The corpus of `ehos.yaml` refusals (unknown key, duplicate key, alias, a served port equal to the
  health port, a missing `schema`, and the rest) is tested one refusal per file, and grows into
  A.3's corpus in Stage 7.
- From the first `v2` on: every file of the `v1` corpus converts to the `v2` file written for it,
  and both read into the same internal model.
- LiveView tests of the checking page by element ID: a valid file, and a refused one with its path.
- The template's generated `ehos.yaml` and `eh-os-contract`'s fixtures validate against the
  published schema in their own CI.

## Pros and cons of the options

### EHOS defines it as a JSON Schema

- Good, because the owner of the policy owns the request format, and editors understand the schema.
- Bad, because two other repositories follow a schema they do not own.

### `eh-os-contract` defines and validates it

- Good, because the generator is the first to read it.
- Bad, because a workload that is not built on `eh-os-contract` would have no definition to follow.
- Bad, because EHOS would enforce a format another repository decides.

### The template defines it

- Good, because the developer sees it first there.
- Bad, because a template is a starting point that gets copied and edited, not a definition.

### No `ehos.yaml`

- Good, because an Elixir application would have one fewer file.
- Bad, because runtime intent would be Elixir configuration, which a workload in another language
  cannot write, and which EHOS could only read through the library.

### The checker in EHOS, behind its API

- Good, because the one implementation sits beside the definition, the internal model and the
  conversions, and every surface reaches it the same way.
- Bad, because the rules beside the schema need an EHOS to ask; offline, only the schema's own
  checks run.

### The checker in `ehosctl`

- Good, because it works offline.
- Bad, because it is a second implementation in another repository, and the console would still
  need the first.

### A package shared by EHOS, `ehosctl` and the generator

- Good, because one implementation runs everywhere, offline included.
- Bad, because it is a published package to version and release before anything needs it offline.
  It is the answer when `ehosctl verify` does (More information).

## More information

- Revisit when a field is needed that a workload cannot know before it is built (it belongs in the
  environment's binding instead), or when `ehosctl verify` (Stage 7) must run the rules beside the
  schema with no EHOS to ask. That is when a package shared by EHOS and `ehosctl`, built from this
  repository, would earn its keep. Until then, a checker in `ehosctl` would be a second
  implementation, and the published schema covers the offline case.
