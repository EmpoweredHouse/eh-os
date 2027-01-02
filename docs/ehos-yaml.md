# `ehos.yaml`, what a workload needs

`ehos.yaml` is how a developer tells EHOS what their workload needs in order to run: a database,
the ports it listens on, where it is probed, whether it signs people in, whether it reads the
company's people, whether it sends mail, and which utility services it calls. EHOS defines the format, and nothing else does
([D-51](adr/0051-ehos-yaml-is-defined-by-ehos.md)). This page explains it field by field. The
definition itself is a JSON Schema, and the table of fields below is generated from it.

What the workload *offers*, its capabilities and roles, is not written here: it comes from its
contracts. At deploy, `ehos_contract` reads `ehos.yaml` with the contracts and generates the
application manifest, which keeps every key of this file at the same path with the same value
([D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)).

## An example

```yaml
# yaml-language-server: $schema=deps/ehos_contract_auth/packages/ehos_contract_auth/priv/schemas/ehos.yaml/v3.json
schema: ehos.yaml/v3
needs:
  database:
    engine: postgres
    version: ">= 16"
    migrate: [/app/bin/migrate]   # run before the workload starts, as the schema's owner
  people: read                    # reads the company's people once a people manager agrees
serves:
  - name: web
    port: 4000
    public: true                  # a request; EHOS decides whether to expose it
sign_in: {}                       # its pages sign people in through EHOS
health:
  port: 4001                      # never exposed
  ready: /health/ready
  live: /health/live
```

One `ehos.yaml` describes one image, however many OTP applications the project holds. Each endpoint
that opens a port is one entry in `serves`, public or not; an application that opens none is not
mentioned. The file names no application: the manifest takes the name from the contract's domain.
Only a project whose contracts declare several domains says which one this image is, in
`application`.

## The schema

Each version's JSON Schema is kept in this repository at `priv/schemas/ehos.yaml/<version>.json`,
and:

- every EHOS installation serves it at `/schemas/ehos.yaml/<version>.json`, to anyone, for an
  editor or a tool that fetches it;
- `ehos_contract_auth`, which writes an application's manifest, carries each released version
  unchanged, pinned by its SHA-256, and a project uses that copy: the first line of the example
  points an editor's YAML language server at it. An EHOS release does not attach the schema, and a
  project keeps no copy of its own ([D-111](adr/0111-the-ehos-yaml-schema-is-served-by-each-installation-and-carried-by-eh-os-contract-auth-not-attached-to-a-release-or-copied-into-a-project.md)).

With it, any JSON Schema tool checks a file's structure, its required keys and what depends on what,
without EHOS: an editor as the file is typed, CI before anything is deployed.

## The fields of `ehos.yaml/v9`

`ehos.yaml/v9` is v8 with a new form of `needs.people`
([D-259](adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)).
To v8, the only value is `read`, which asks for everyone in the company. From v9, a file says whose
people the application lists, and whether it also asks what they may do:

```yaml
needs:
  people:
    list: application             # or company
    capabilities: check           # optional
```

| Key | Value | What the application asks for |
| --- | --- | --- |
| `list` | `application` | To list only the people with a role in this application, in the environment it runs in |
| `list` | `company` | To list everyone in the people directory, as `read` does |
| `capabilities` | `check` | To ask whether a person holds capabilities of this application, in the environment it runs in |

A people manager agrees to each part, or to less
([the agreements API](agreements-api.md#the-people-d-81-d-259)). The application then lists the
people as far as both allow, and names the list in each request
([the people API](people-api.md#whose-people-an-application-lists)). Under either list, it can also
read a person whose id it has, also one who is not on its list. **Before you move an
application from `people: read` to v9, make sure that its code names the list.** When the v9
deployment is active, EHOS refuses a request for a list that does not name it.

With `capabilities: check`, the application can ask which people hold capabilities that it declares
([the people API](people-api.md#what-people-may-do-in-the-application)). A yes does not say that the
role gives the capability for each record.

- `list` is required when `needs.people` is given.
- `needs.people` is not part of the authority of the application. A deployment that changes it
  needs only the right to deploy.
- A utility service cannot give `needs.people`, as in v8.

`ehos.manifest/v11` carries a v9 file ([the application manifest](manifest.md#ehosmanifestv11)).

<!-- BEGIN fields of ehos.yaml/v9: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v9` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `kind` | `application` or `service` | Optional, `"application"` by default | What the workload is (D-175): `application`, which has a contract, or `service`, a utility service, which has none and which the applications of its environment share. A file without it is an application's. |
| `application` | a string of at most 63 characters | Optional | The workload's name: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. For an application, it says which of the project's contract domains this image is: only a project whose contracts declare more than one domain names it, and otherwise the generator takes the name from the one domain. A utility service has no contract to take a name from, so its file must name it, in the same space of names as applications. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.database.seed` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments that fill the schema with data to try the workload on, run after the migration, as the schema's owner, in an ephemeral environment only and never in production (D-98). It runs at every start of the workload, so it must be idempotent. `EHOS_SEED_PROFILE` names the profile of the template the environment was made from, when it names one. Without it, nothing is seeded. |
| `needs.people` | a mapping | Optional | Present when the workload asks EHOS about people, by itself, through EHOS's API (D-259): whose people it lists, and whether it may also ask what they may do in it. Each part waits, in each environment, until someone who manages people agrees to it there, and they may agree to less. The workload is given the key it identifies itself with, whether or not it signs people in. |
| `needs.people.list` | `company` or `application` | Required when `needs.people` is given | Whose people the workload lists: `application`, only the people with a role in this application in the environment it runs in, or `company`, everyone in EHOS's people directory, which includes them. |
| `needs.people.capabilities` | `check` | Optional | Present when the workload also asks whether people hold capabilities of this application in the environment it runs in: `check` is the only value. The answer says what their roles grant, not which roles they have. |
| `needs.secrets` | a list of entries, at most 32 | Optional | The secrets the workload is given, each as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD` (D-99). People set each value per environment, or as a template's default for its ephemeral environments; a deployment is refused while a secret it names has none there. Each name once. |
| `needs.secrets[].name` | a string | Required in each entry of `needs.secrets` | The secret's name: a lowercase word of at most 63 letters, digits and underscores, starting with a letter, and not one EHOS gives every workload or the runtime reads or sets in every container (`ehos_*`, `database_*`, `phx_*`, `otel_*`, `pg*`, `release_*`, `erl_*`, `elixir_*`, `ld_*`, `lc_*`, `kubernetes_*`, `secret_key_base`, `path`, `home`, `hostname`, `lang`, `shell`, `user`, `tmpdir`). |
| `needs.secrets[].version` | an integer from 1 to 2147483647 | Optional | The version the workload is given, kept through every rotation (FM-25). Without it, the newest, and a rotation gives the workload the new one. |
| `needs.egress` | a list of entries, at most 32 | Optional | The hosts outside the installation the workload reaches, each over TLS on its port, through a proxy of its own that admits only these names (D-135). Every other connection outside the installation is refused. The list is part of the application's authority: a deployment that adds, removes or changes a host needs `ehos.application.register`. It holds in every environment the application runs in. Each host and port once. |
| `needs.egress[].host` | a string of at most 253 characters | Required in each entry of `needs.egress` | The host's DNS name, in lowercase: labels of letters, digits and dashes, separated by dots, ending in a label of letters, as `registry.example.org`. Never an address, and never a pattern such as `*.example.org`: the proxy admits names, and checks this one in the TLS handshake as well as in the request. Never a name that cannot be outside the installation either: one under a name reserved for a network inside or for no network (`local`, `localhost`, `localdomain`, `internal`, `intranet`, `private`, `svc`, `arpa`, `invalid`, `test`, `example`, `onion`, `alt`, `home`, `corp`, `lan`), which EHOS refuses beside this schema, such as a cluster's `*.svc.cluster.local`. |
| `needs.egress[].port` | an integer from 1 to 65535 | Optional, `443` by default | The TCP port the host is reached on, over TLS. |
| `needs.mail` | a mapping | Optional | Present when the workload sends mail through EHOS's API, by itself, over the company's mail relay (D-140). The sending waits until someone who holds `ehos.mail.manage` agrees, for each environment, at a level no wider than `level`. |
| `needs.mail.level` | `internal` or `external` | Required when `needs.mail` is given | Whom the workload writes to: `internal`, only people in EHOS's directory, named by their id, or `external`, any address as well. |
| `needs.mail.reply_domains` | a list of strings of at most 253 characters, at most 8 | Optional | The domains where the workload receives the answers to its mail, which a message's reply address may be in at `internal` as well as at `external`. EHOS receives no mail: the workload reads what arrives there itself. Part of what is agreed: a domain no agreement covers is not used. Each domain once. |
| `needs.compute` | a mapping | Optional | How much CPU and memory the workload's containers ask for (D-143): its serving container, and its migration and seed with the same values. A key left out takes the environment's default for every container, as a file without `compute` does. |
| `needs.compute.cpu` | a string of at most 20 characters | Optional | The CPU the workload asks for, as a request: `250m` for a quarter of a core, `1` or `1.5` for whole cores. EHOS sets no CPU limit, so the workload may use more when the node has it, and is slowed down, never stopped, when it does not; an environment whose limits give containers a CPU limit holds it to that. |
| `needs.compute.memory` | a string of at most 20 characters | Optional | The memory the workload asks for, which is also the most it may use: a whole number of bytes with a suffix, `512Mi` or `1Gi`, of at least 16Mi. Its own limit never stops it below what it asked for; above it, the container is stopped and started again. |
| `needs.services` | a list of entries, at most 16 | Optional | The utility services the workload calls, by name (D-175). The calling waits, in each environment, until a service agreement for that service holds there. Each service once, and never the application this file names. |
| `needs.services[].name` | a string of at most 63 characters | Required in each entry of `needs.services` | The utility service's name, as its own file's `application` gives it. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. A utility service has no public entry. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v9 -->

## The fields of `ehos.yaml/v8`

`ehos.yaml/v8` is v7 with two keys more, `kind` and `needs.services`
([D-175](adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).
With them, a file says what the workload is, and an application names the utility services that
it calls. The [glossary](architecture/glossary.md) defines a utility service and a service
agreement.

A utility service is a workload with no contract, which the applications of its environment
share. An example is a converter that makes a PDF from the XML of an invoice. Its file says
`kind: service` and names the service:

```yaml
schema: ehos.yaml/v8
kind: service
application: invoice-pdf          # the name of the service; a utility service must give it
needs:
  egress:
    - host: convert.office.example.org
serves:
  - name: http
    port: 8080                    # never public
health:
  port: 8081
  ready: /ready
  live: /live
```

An application that calls the service names it:

```yaml
needs:
  services:
    - name: invoice-pdf
```

- `kind` is `application` or `service`. A file without it is the file of an application.
- `needs.services` lists each utility service once, by the name in the `application` key of the
  service's own file. An entry is a mapping, so that a later version can add a key to it.
- A request for a service gives the application no access. In each environment, the call waits
  until a service agreement for that service holds. A person who may deploy the service gives
  it. If the service names a host outside the installation, a person who approves releases of
  the application there must agree too.
- `needs.services` is not part of the authority of the application. A deployment that changes
  the list needs only the right to deploy.

A utility service gives `health`, as every file does. It can give `serves`, `needs.compute`,
`needs.secrets` and `needs.egress`. The schema refuses the file of a utility service that gives
one of the keys below, so an editor and CI refuse it without EHOS. EHOS refuses the same file,
and gives the reason.

| A utility service's file | Is refused because |
| --- | --- |
| has no `application` | A utility service has no contract to take its name from. |
| gives `needs.database` | A utility service keeps no data of its own. |
| gives `needs.people` | A utility service does not read the people directory. |
| gives `needs.mail` | A utility service sends no mail through EHOS. |
| gives `needs.services` | A utility service calls no other utility service. |
| gives `sign_in` | A utility service signs nobody in. |
| has an entry of `serves` with `public: true` | Only the applications of its environment reach a utility service, each with a service agreement. |

`ehos.manifest/v9` carries a v8 file. A utility service's manifest is its `ehos.yaml` with
`schema` and `ehos_yaml` alone, and offers no role
([the application manifest](manifest.md#ehosmanifestv9)). The console registers a utility
service from its `ehos.yaml`, on the **Applications** page. EHOS deploys and promotes a utility
service as it does an application. A utility service can name hosts outside the installation in
`needs.egress`, and reaches them through a proxy of its own.

A person who can deploy a utility service in an environment gives a service agreement on the
environment tab of the service, or with `ehosctl services agree`. While it holds, EHOS gives the
application the address of the service in the variable `EHOS_SERVICE_<NAME>_URL`: the name of the
service in upper case, with `_` for `-`. The address names the first entry of the service on port
8080, whatever port the service serves it on. It stays the same when that port changes. EHOS
refuses to deploy an application to a production environment where a service that it asks for
has no active deployment. While the service rolls out there, ask again once its deployment is
active. An ephemeral environment of the application can hold a copy of the service. EHOS makes
it when the environment template holds a service entry for the service, and gives the application
its address. The copy runs the
build of the service that is active in the production environment the entry names. Without such
an entry, or when EHOS skips it, EHOS deploys the application there and gives it no address
([service agreements](agreements-api.md#service-agreements)).

<!-- BEGIN fields of ehos.yaml/v8: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v8` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `kind` | `application` or `service` | Optional, `"application"` by default | What the workload is (D-175): `application`, which has a contract, or `service`, a utility service, which has none and which the applications of its environment share. A file without it is an application's. |
| `application` | a string of at most 63 characters | Optional | The workload's name: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. For an application, it says which of the project's contract domains this image is: only a project whose contracts declare more than one domain names it, and otherwise the generator takes the name from the one domain. A utility service has no contract to take a name from, so its file must name it, in the same space of names as applications. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.database.seed` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments that fill the schema with data to try the workload on, run after the migration, as the schema's owner, in an ephemeral environment only and never in production (D-98). It runs at every start of the workload, so it must be idempotent. `EHOS_SEED_PROFILE` names the profile of the template the environment was made from, when it names one. Without it, nothing is seeded. |
| `needs.people` | `read` | Optional | Present when the workload reads the company's people from EHOS, by itself, through EHOS's API (D-81): `read` is the only value. The reading waits until someone who manages people agrees, and the workload is given the key it identifies itself with, whether or not it signs people in. |
| `needs.secrets` | a list of entries, at most 32 | Optional | The secrets the workload is given, each as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD` (D-99). People set each value per environment, or as a template's default for its ephemeral environments; a deployment is refused while a secret it names has none there. Each name once. |
| `needs.secrets[].name` | a string | Required in each entry of `needs.secrets` | The secret's name: a lowercase word of at most 63 letters, digits and underscores, starting with a letter, and not one EHOS gives every workload or the runtime reads or sets in every container (`ehos_*`, `database_*`, `phx_*`, `otel_*`, `pg*`, `release_*`, `erl_*`, `elixir_*`, `ld_*`, `lc_*`, `kubernetes_*`, `secret_key_base`, `path`, `home`, `hostname`, `lang`, `shell`, `user`, `tmpdir`). |
| `needs.secrets[].version` | an integer from 1 to 2147483647 | Optional | The version the workload is given, kept through every rotation (FM-25). Without it, the newest, and a rotation gives the workload the new one. |
| `needs.egress` | a list of entries, at most 32 | Optional | The hosts outside the installation the workload reaches, each over TLS on its port, through a proxy of its own that admits only these names (D-135). Every other connection outside the installation is refused. The list is part of the application's authority: a deployment that adds, removes or changes a host needs `ehos.application.register`. It holds in every environment the application runs in. Each host and port once. |
| `needs.egress[].host` | a string of at most 253 characters | Required in each entry of `needs.egress` | The host's DNS name, in lowercase: labels of letters, digits and dashes, separated by dots, ending in a label of letters, as `registry.example.org`. Never an address, and never a pattern such as `*.example.org`: the proxy admits names, and checks this one in the TLS handshake as well as in the request. Never a name that cannot be outside the installation either: one under a name reserved for a network inside or for no network (`local`, `localhost`, `localdomain`, `internal`, `intranet`, `private`, `svc`, `arpa`, `invalid`, `test`, `example`, `onion`, `alt`, `home`, `corp`, `lan`), which EHOS refuses beside this schema, such as a cluster's `*.svc.cluster.local`. |
| `needs.egress[].port` | an integer from 1 to 65535 | Optional, `443` by default | The TCP port the host is reached on, over TLS. |
| `needs.mail` | a mapping | Optional | Present when the workload sends mail through EHOS's API, by itself, over the company's mail relay (D-140). The sending waits until someone who holds `ehos.mail.manage` agrees, for each environment, at a level no wider than `level`. |
| `needs.mail.level` | `internal` or `external` | Required when `needs.mail` is given | Whom the workload writes to: `internal`, only people in EHOS's directory, named by their id, or `external`, any address as well. |
| `needs.mail.reply_domains` | a list of strings of at most 253 characters, at most 8 | Optional | The domains where the workload receives the answers to its mail, which a message's reply address may be in at `internal` as well as at `external`. EHOS receives no mail: the workload reads what arrives there itself. Part of what is agreed: a domain no agreement covers is not used. Each domain once. |
| `needs.compute` | a mapping | Optional | How much CPU and memory the workload's containers ask for (D-143): its serving container, and its migration and seed with the same values. A key left out takes the environment's default for every container, as a file without `compute` does. |
| `needs.compute.cpu` | a string of at most 20 characters | Optional | The CPU the workload asks for, as a request: `250m` for a quarter of a core, `1` or `1.5` for whole cores. EHOS sets no CPU limit, so the workload may use more when the node has it, and is slowed down, never stopped, when it does not; an environment whose limits give containers a CPU limit holds it to that. |
| `needs.compute.memory` | a string of at most 20 characters | Optional | The memory the workload asks for, which is also the most it may use: a whole number of bytes with a suffix, `512Mi` or `1Gi`, of at least 16Mi. Its own limit never stops it below what it asked for; above it, the container is stopped and started again. |
| `needs.services` | a list of entries, at most 16 | Optional | The utility services the workload calls, by name (D-175). The calling waits, in each environment, until a service agreement for that service holds there. Each service once, and never the application this file names. |
| `needs.services[].name` | a string of at most 63 characters | Required in each entry of `needs.services` | The utility service's name, as its own file's `application` gives it. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. A utility service has no public entry. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v8 -->

## The fields of `ehos.yaml/v7`

`ehos.yaml/v7` is v6 with one key more, `needs.compute`
([D-143](adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)):
the CPU and memory the workload's containers ask for. Without it, every container takes the
defaults of the environment it runs in: 100m of CPU and 256Mi of memory requested, and 512Mi at
most, on an installation that keeps the chart's. An office application that builds large reports
and needs 1 GiB says so here.

```yaml
needs:
  compute:
    cpu: 250m     # requested; the workload may use more when the node has it
    memory: 1Gi   # requested, and the most it may use
```

- `cpu` is each container's request: `250m` is a quarter of a core, `1` or `1.5` whole cores. EHOS
  sets no CPU limit, so a workload that needs more is slowed down when the node is busy, and never
  stopped for it.
- `memory` is both the request and the limit: a whole number of bytes with a suffix, `768Mi` or
  `1Gi`, of at least 16Mi. The environment's quota counts the workload's peak, and its own limit never stops it
  below what it asked for. A workload that uses more is stopped and started again.
- Either key may be left out, and takes the environment's default.
- The serving container, the migration and the seed all ask for the same.

What the workload asks for counts against its environment's quota, which an administrator sets.
Before a deployment or a promotion reaches the cluster, EHOS counts one pod of each application in
force in the environment, this one in place of the version it replaces, and room for one more pod,
which a rollout runs beside the old one. A deployment that does not fit every key the quota bounds,
or whose container the environment's limits do not take, is refused, `no_room`, and its preview
says how much is needed and how much the quota holds. The refusal also says how to make room, and
whom to ask:

- the installation administrator, for the ceiling of the installation or the chart's quota;
- a person who holds `ehos.environment.manage`, for the quota or the limits of an environment;
- a person who holds `ehos.environment.manage` on the whole platform, for an environment template
  with more room. An ephemeral environment keeps the
  quota that it got from its environment template, so you then make a new one from that template;
- nobody, for `needs.compute`: whoever deploys the application asks for less, or for a value the
  limits take.

The limits do not take a container above the most they give one, or below the least they let one
ask for. A rotation of a secret is never refused for it. A pod that fits the quota but no server still waits in the cluster, and its rollout
is reported stalled.

An environment's limits give no container a CPU limit: EHOS refuses limits naming a default or a
most for `cpu`, the chart's, a template's or an environment's own, so asking for more CPU is never
refused by a limit no workload named.

<!-- BEGIN fields of ehos.yaml/v7: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v7` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.database.seed` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments that fill the schema with data to try the workload on, run after the migration, as the schema's owner, in an ephemeral environment only and never in production (D-98). It runs at every start of the workload, so it must be idempotent. `EHOS_SEED_PROFILE` names the profile of the template the environment was made from, when it names one. Without it, nothing is seeded. |
| `needs.people` | `read` | Optional | Present when the workload reads the company's people from EHOS, by itself, through EHOS's API (D-81): `read` is the only value. The reading waits until someone who manages people agrees, and the workload is given the key it identifies itself with, whether or not it signs people in. |
| `needs.secrets` | a list of entries, at most 32 | Optional | The secrets the workload is given, each as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD` (D-99). People set each value per environment, or as a template's default for its ephemeral environments; a deployment is refused while a secret it names has none there. Each name once. |
| `needs.secrets[].name` | a string | Required in each entry of `needs.secrets` | The secret's name: a lowercase word of at most 63 letters, digits and underscores, starting with a letter, and not one EHOS gives every workload or the runtime reads or sets in every container (`ehos_*`, `database_*`, `phx_*`, `otel_*`, `pg*`, `release_*`, `erl_*`, `elixir_*`, `ld_*`, `lc_*`, `kubernetes_*`, `secret_key_base`, `path`, `home`, `hostname`, `lang`, `shell`, `user`, `tmpdir`). |
| `needs.secrets[].version` | an integer from 1 to 2147483647 | Optional | The version the workload is given, kept through every rotation (FM-25). Without it, the newest, and a rotation gives the workload the new one. |
| `needs.egress` | a list of entries, at most 32 | Optional | The hosts outside the installation the workload reaches, each over TLS on its port, through a proxy of its own that admits only these names (D-135). Every other connection outside the installation is refused. The list is part of the application's authority: a deployment that adds, removes or changes a host needs `ehos.application.register`. It holds in every environment the application runs in. Each host and port once. |
| `needs.egress[].host` | a string of at most 253 characters | Required in each entry of `needs.egress` | The host's DNS name, in lowercase: labels of letters, digits and dashes, separated by dots, ending in a label of letters, as `registry.example.org`. Never an address, and never a pattern such as `*.example.org`: the proxy admits names, and checks this one in the TLS handshake as well as in the request. Never a name that cannot be outside the installation either: one under a name reserved for a network inside or for no network (`local`, `localhost`, `localdomain`, `internal`, `intranet`, `private`, `svc`, `arpa`, `invalid`, `test`, `example`, `onion`, `alt`, `home`, `corp`, `lan`), which EHOS refuses beside this schema, such as a cluster's `*.svc.cluster.local`. |
| `needs.egress[].port` | an integer from 1 to 65535 | Optional, `443` by default | The TCP port the host is reached on, over TLS. |
| `needs.mail` | a mapping | Optional | Present when the workload sends mail through EHOS's API, by itself, over the company's mail relay (D-140). The sending waits until someone who holds `ehos.mail.manage` agrees, for each environment, at a level no wider than `level`. |
| `needs.mail.level` | `internal` or `external` | Required when `needs.mail` is given | Whom the workload writes to: `internal`, only people in EHOS's directory, named by their id, or `external`, any address as well. |
| `needs.mail.reply_domains` | a list of strings of at most 253 characters, at most 8 | Optional | The domains where the workload receives the answers to its mail, which a message's reply address may be in at `internal` as well as at `external`. EHOS receives no mail: the workload reads what arrives there itself. Part of what is agreed: a domain no agreement covers is not used. Each domain once. |
| `needs.compute` | a mapping | Optional | How much CPU and memory the workload's containers ask for (D-143): its serving container, and its migration and seed with the same values. A key left out takes the environment's default for every container, as a file without `compute` does. |
| `needs.compute.cpu` | a string of at most 20 characters | Optional | The CPU the workload asks for, as a request: `250m` for a quarter of a core, `1` or `1.5` for whole cores. EHOS sets no CPU limit, so the workload may use more when the node has it, and is slowed down, never stopped, when it does not; an environment whose limits give containers a CPU limit holds it to that. |
| `needs.compute.memory` | a string of at most 20 characters | Optional | The memory the workload asks for, which is also the most it may use: a whole number of bytes with a suffix, `512Mi` or `1Gi`, of at least 16Mi. Its own limit never stops it below what it asked for; above it, the container is stopped and started again. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v7 -->

## The fields of `ehos.yaml/v6`

`ehos.yaml/v6` is v5 with one key more, `needs.mail`
([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)): the
mail the workload asks to send through EHOS's API, as itself, over the company's own mail relay. An
office application asks for it to tell a person that a document waits for their approval, or a
client that their case has moved. `level` says whom it writes to:

- `internal`: only people in EHOS's directory, each named by their id. EHOS looks up the address,
  and the mail API never gives it to the workload.
- `external`: any address as well.

`reply_domains` names the domains where the workload receives the answers to its mail, such as
an address that names one of its tasks. A message's reply address may be in one of them at
`internal` too. EHOS receives no mail: the workload reads what arrives there itself, from a mail
provider's API through its egress proxy. A domain is a DNS name in lowercase, never an address or a
pattern, and never one under the names `needs.egress` refuses, which no mail from outside reaches.
Each domain is named once, and at most eight.

```yaml
needs:
  mail:
    level: internal                            # or external, to any address as well
    reply_domains: [reply.office.example.org]  # optional
```

Asking is not sending. The workload sends only once someone who holds `ehos.mail.manage` agrees, for
one environment, at a level no wider than the one asked for, and only to reply domains that
agreement covers. A new environment, such as a preview, has no agreement until someone gives one.
`needs.mail` is not part of the application's authority, as `needs.people` is not: a deployment's
review shows what it asks, and the agreement is decided apart. A file without it, and every v1 to v5
file, sends no mail.

The workload sends through EHOS's API, as [the mail API](mail-api.md) says.

<!-- BEGIN fields of ehos.yaml/v6: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v6` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.database.seed` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments that fill the schema with data to try the workload on, run after the migration, as the schema's owner, in an ephemeral environment only and never in production (D-98). It runs at every start of the workload, so it must be idempotent. `EHOS_SEED_PROFILE` names the profile of the template the environment was made from, when it names one. Without it, nothing is seeded. |
| `needs.people` | `read` | Optional | Present when the workload reads the company's people from EHOS, by itself, through EHOS's API (D-81): `read` is the only value. The reading waits until someone who manages people agrees, and the workload is given the key it identifies itself with, whether or not it signs people in. |
| `needs.secrets` | a list of entries, at most 32 | Optional | The secrets the workload is given, each as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD` (D-99). People set each value per environment, or as a template's default for its ephemeral environments; a deployment is refused while a secret it names has none there. Each name once. |
| `needs.secrets[].name` | a string | Required in each entry of `needs.secrets` | The secret's name: a lowercase word of at most 63 letters, digits and underscores, starting with a letter, and not one EHOS gives every workload or the runtime reads or sets in every container (`ehos_*`, `database_*`, `phx_*`, `otel_*`, `pg*`, `release_*`, `erl_*`, `elixir_*`, `ld_*`, `lc_*`, `kubernetes_*`, `secret_key_base`, `path`, `home`, `hostname`, `lang`, `shell`, `user`, `tmpdir`). |
| `needs.secrets[].version` | an integer from 1 to 2147483647 | Optional | The version the workload is given, kept through every rotation (FM-25). Without it, the newest, and a rotation gives the workload the new one. |
| `needs.egress` | a list of entries, at most 32 | Optional | The hosts outside the installation the workload reaches, each over TLS on its port, through a proxy of its own that admits only these names (D-135). Every other connection outside the installation is refused. The list is part of the application's authority: a deployment that adds, removes or changes a host needs `ehos.application.register`. It holds in every environment the application runs in. Each host and port once. |
| `needs.egress[].host` | a string of at most 253 characters | Required in each entry of `needs.egress` | The host's DNS name, in lowercase: labels of letters, digits and dashes, separated by dots, ending in a label of letters, as `registry.example.org`. Never an address, and never a pattern such as `*.example.org`: the proxy admits names, and checks this one in the TLS handshake as well as in the request. Never a name that cannot be outside the installation either: one under a name reserved for a network inside or for no network (`local`, `localhost`, `localdomain`, `internal`, `intranet`, `private`, `svc`, `arpa`, `invalid`, `test`, `example`, `onion`, `alt`, `home`, `corp`, `lan`), which EHOS refuses beside this schema, such as a cluster's `*.svc.cluster.local`. |
| `needs.egress[].port` | an integer from 1 to 65535 | Optional, `443` by default | The TCP port the host is reached on, over TLS. |
| `needs.mail` | a mapping | Optional | Present when the workload sends mail through EHOS's API, by itself, over the company's mail relay (D-140). The sending waits until someone who holds `ehos.mail.manage` agrees, for each environment, at a level no wider than `level`. |
| `needs.mail.level` | `internal` or `external` | Required when `needs.mail` is given | Whom the workload writes to: `internal`, only people in EHOS's directory, named by their id, or `external`, any address as well. |
| `needs.mail.reply_domains` | a list of strings of at most 253 characters, at most 8 | Optional | The domains where the workload receives the answers to its mail, which a message's reply address may be in at `internal` as well as at `external`. EHOS receives no mail: the workload reads what arrives there itself. Part of what is agreed: a domain no agreement covers is not used. Each domain once. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v6 -->

## The fields of `ehos.yaml/v5`

`ehos.yaml/v5` is v4 with one key more, `needs.egress`
([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)):
the hosts outside the installation the workload reaches, such as a public register an office
application looks companies up in. Every environment refuses a connection from a workload to
anywhere outside the installation; a host named here is reached over TLS, on its port, 443 when the
file gives none, through a proxy of the application's own that admits these names and no other.
The proxy checks the name twice, in the request that opens the tunnel and in the TLS handshake
inside it, so a host is a DNS name in lowercase, `registry.example.org`, never an address and never
a pattern such as `*.example.org`. Nor is it a name that only a network inside answers, or none,
under `local`, `localhost`, `localdomain`, `internal`, `intranet`, `private`, `svc`, `arpa`,
`invalid`, `test`, `example`, `onion`, `alt`, `home`, `corp` or `lan`, such as a cluster's
`kubernetes.default.svc.cluster.local`: what is inside the installation is reached as it always
was, and the proxy will refuse private addresses whatever a name resolves to. Each host and port is
named once.

```yaml
needs:
  egress:
    - host: registry.example.org               # port 443
    - host: test.registry.example.org
      port: 8443
```

The list is part of the application's authority, as its capabilities and roles are: a deployment
or a promotion that adds, removes or changes a host needs `ehos.application.register` as well as
`ehos.application.deploy`, and its review names the hosts added and removed. The list holds in
every environment the application runs in, so an application that calls a service's test host from
its previews and its production host from production names both, and keeps the service's keys
apart in each environment's secrets. A file without it, and every v1 to v4 file, reaches no host
outside the installation.

The workload is given its proxy's address in `EHOS_EGRESS_PROXY`, and in `HTTPS_PROXY` for a
client that reads it; a client that reads neither, Req and Mint among them, is given the proxy by
the application, and without it is refused. An application made from the template attaches
`EhosContract.Auth.Egress` to the Req client that calls outside (`EhOsContract.Auth.Egress` in
`eh_os_contract_auth` 0.6.0 to 0.16). On a server of one node the traffic is meant to leave from
the server's public address, which everything on the server shares ([Installing, Deploy an application](INSTALLING.md#6--deploy-an-application)).

<!-- BEGIN fields of ehos.yaml/v5: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v5` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.database.seed` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments that fill the schema with data to try the workload on, run after the migration, as the schema's owner, in an ephemeral environment only and never in production (D-98). It runs at every start of the workload, so it must be idempotent. `EHOS_SEED_PROFILE` names the profile of the template the environment was made from, when it names one. Without it, nothing is seeded. |
| `needs.people` | `read` | Optional | Present when the workload reads the company's people from EHOS, by itself, through EHOS's API (D-81): `read` is the only value. The reading waits until someone who manages people agrees, and the workload is given the key it identifies itself with, whether or not it signs people in. |
| `needs.secrets` | a list of entries, at most 32 | Optional | The secrets the workload is given, each as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD` (D-99). People set each value per environment, or as a template's default for its ephemeral environments; a deployment is refused while a secret it names has none there. Each name once. |
| `needs.secrets[].name` | a string | Required in each entry of `needs.secrets` | The secret's name: a lowercase word of at most 63 letters, digits and underscores, starting with a letter, and not one EHOS gives every workload or the runtime reads or sets in every container (`ehos_*`, `database_*`, `phx_*`, `otel_*`, `pg*`, `release_*`, `erl_*`, `elixir_*`, `ld_*`, `lc_*`, `kubernetes_*`, `secret_key_base`, `path`, `home`, `hostname`, `lang`, `shell`, `user`, `tmpdir`). |
| `needs.secrets[].version` | an integer from 1 to 2147483647 | Optional | The version the workload is given, kept through every rotation (FM-25). Without it, the newest, and a rotation gives the workload the new one. |
| `needs.egress` | a list of entries, at most 32 | Optional | The hosts outside the installation the workload reaches, each over TLS on its port, through a proxy of its own that admits only these names (D-135). Every other connection outside the installation is refused. The list is part of the application's authority: a deployment that adds, removes or changes a host needs `ehos.application.register`. It holds in every environment the application runs in. Each host and port once. |
| `needs.egress[].host` | a string of at most 253 characters | Required in each entry of `needs.egress` | The host's DNS name, in lowercase: labels of letters, digits and dashes, separated by dots, ending in a label of letters, as `registry.example.org`. Never an address, and never a pattern such as `*.example.org`: the proxy admits names, and checks this one in the TLS handshake as well as in the request. Never a name that cannot be outside the installation either: one under a name reserved for a network inside or for no network (`local`, `localhost`, `localdomain`, `internal`, `intranet`, `private`, `svc`, `arpa`, `invalid`, `test`, `example`, `onion`, `alt`, `home`, `corp`, `lan`), which EHOS refuses beside this schema, such as a cluster's `*.svc.cluster.local`. |
| `needs.egress[].port` | an integer from 1 to 65535 | Optional, `443` by default | The TCP port the host is reached on, over TLS. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v5 -->

Beside the schema, EHOS checks for v5 what it checks for v4, below, that no host is under one of
the names above, and that `needs.egress` names each host and port once, a port left out counting
as 443.

## The fields of `ehos.yaml/v4`

`ehos.yaml/v4` is v3 with two keys more. The first is `needs.database.seed`
([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)):
the command and its arguments that fill the workload's schema with data to try it on, as
`migrate` is the one that migrates it. EHOS runs it in an ephemeral environment only, never in
production, whatever the file says: after the migration, from the same image, as the schema's
owner, with `EHOS_SEED_PROFILE` naming the seed profile of the template the environment was made
from, when it names one. EHOS also gives it `EHOS_SEED_RUN` set to `true`. Every other container
of the workload gets `EHOS_SEED_RUN` set to `false`. It runs at every start of the workload, so it must be idempotent: rows it
adds are added once, however often it runs. A file without it, and every v1 to v3 file, seeds
nothing.

The second is `needs.secrets`
([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)):
the secrets the workload is given, by name, such as a mail server's password. The file names them
and never holds a value. People set each value per environment, or as a template's default for its
ephemeral environments, in the console, through `/api/v1` ([docs/secrets-api.md](secrets-api.md))
or with `ehosctl`. A deployment resolves each name to the environment's value, then its template's
default, and is refused, `secret_unresolved`, while one has neither. The workload is given each as
an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD`. A
secret without `version` is given its newest version, and a later setting of it rolls the
workload to the new one; with `version`, it is given that version through every setting (FM-25),
and the deployment is refused while that version is not kept. A file without `needs.secrets`, and
every v1 to v3 file, is given no secret.

The example above stays in v3 until `ehos_contract`'s generator writes an `ehos.manifest/v4` for a
v4 file.

<!-- BEGIN fields of ehos.yaml/v4: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v4` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.database.seed` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments that fill the schema with data to try the workload on, run after the migration, as the schema's owner, in an ephemeral environment only and never in production (D-98). It runs at every start of the workload, so it must be idempotent. `EHOS_SEED_PROFILE` names the profile of the template the environment was made from, when it names one. Without it, nothing is seeded. |
| `needs.people` | `read` | Optional | Present when the workload reads the company's people from EHOS, by itself, through EHOS's API (D-81): `read` is the only value. The reading waits until someone who manages people agrees, and the workload is given the key it identifies itself with, whether or not it signs people in. |
| `needs.secrets` | a list of entries, at most 32 | Optional | The secrets the workload is given, each as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD` (D-99). People set each value per environment, or as a template's default for its ephemeral environments; a deployment is refused while a secret it names has none there. Each name once. |
| `needs.secrets[].name` | a string | Required in each entry of `needs.secrets` | The secret's name: a lowercase word of at most 63 letters, digits and underscores, starting with a letter, and not one EHOS gives every workload or the runtime reads or sets in every container (`ehos_*`, `database_*`, `phx_*`, `otel_*`, `pg*`, `release_*`, `erl_*`, `elixir_*`, `ld_*`, `lc_*`, `kubernetes_*`, `secret_key_base`, `path`, `home`, `hostname`, `lang`, `shell`, `user`, `tmpdir`). |
| `needs.secrets[].version` | an integer from 1 to 2147483647 | Optional | The version the workload is given, kept through every rotation (FM-25). Without it, the newest, and a rotation gives the workload the new one. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v4 -->

Beside the schema, EHOS checks for v4 what it checks for v2, below, and that `needs.secrets` names
each secret once.

## The fields of `ehos.yaml/v3`

`ehos.yaml/v3` is v2 with one key more, `needs.people`
([D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
`people: read`, its only value, asks that the workload read the company's people through EHOS's
API ([docs/people-api.md](people-api.md)) as itself. Asking grants nothing: the workload reads
them only once someone who manages people agrees, in that environment, and only until they
withdraw it. It is given the key it identifies itself to EHOS with, `EHOS_CLIENT_ID` and
`EHOS_CLIENT_KEY_FILE`, whether or not it signs people in
([D-68](adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)).
A file without it, and every v1 and v2 file, reads nobody.

<!-- BEGIN fields of ehos.yaml/v3: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v3` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `needs.people` | `read` | Optional | Present when the workload reads the company's people from EHOS, by itself, through EHOS's API (D-81): `read` is the only value. The reading waits until someone who manages people agrees, and the workload is given the key it identifies itself with, whether or not it signs people in. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v3 -->

Beside the schema, EHOS checks for v3 what it checks for v2, below.

## The fields of `ehos.yaml/v2`

`ehos.yaml/v2` is v1 with one key more, `sign_in`
([D-69](adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)).
Its presence makes the workload a client of sign-in through EHOS
([D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)): it gets a client key
and is given `EHOS_CLIENT_ID`, `EHOS_CLIENT_KEY_FILE` and `EHOS_SIGN_IN_APPLICATIONS`
([D-68](adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)).
`sign_in: {}` asks for its own application only, and `sign_in.applications` names the others its
pages get credentials for, each once and never its own. Naming one asks, and grants nothing:
someone who may deploy it in that environment agrees on its tab there, before any credential for
it is issued, and may withdraw the agreement later
([D-70](adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)). `EHOS_SIGN_IN_APPLICATIONS` is a JSON object from each of those names
to the address its pages send as `resource`, such as `{"tax":"https://tax.production.<domain>"}`,
and `{}` for `sign_in: {}`: every name has an address, agreed or not. A file without `sign_in`,
and every `ehos.yaml/v1` file, signs nobody in and is given none of the three.

<!-- BEGIN fields of ehos.yaml/v2: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v2` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `sign_in` | a mapping | Optional | Present when the workload signs people in through EHOS (D-64, D-69): `{}` for its own application only, `applications` for the others its pages get credentials for. It needs an entry `web` that is public, where sign-in returns (D-68): EHOS checks this beside the schema. |
| `sign_in.applications` | a list of strings of at most 63 characters, at most 16 | Optional | The other applications its pages get credentials for, by name, each once and not its own. An application's side agrees before any credential for it is issued (D-64). |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v2 -->

Beside the schema, EHOS checks for v2 what it checks for v1, below, and that `sign_in` has an entry
of `serves` named `web` with `public: true`: sign-in returns to that entry's host
([D-68](adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)).
`sign_in.applications` may not name the application the file names, nor, in a manifest, the
manifest's own application.

## The fields of `ehos.yaml/v1`

A key is required, optional, or required only when what holds it is given. A default is applied when
EHOS reads the file, never written into it or into the manifest, so a default that changes in a
later version changes nothing a stored manifest says.

<!-- BEGIN fields of ehos.yaml/v1: generated by `mix ehos.gen.ehos_yaml_doc` -->

| Key | Holds | Status | What it is |
| --- | --- | --- | --- |
| `schema` | `ehos.yaml/v1` | Required | The version of this format the file is written in. A file without it is refused, never guessed at. |
| `application` | a string of at most 63 characters | Optional | Which of the project's contract domains this image is: lowercase letters, digits and dashes, starting with a letter and not ending with a dash, and not `ehos`. Only a project whose contracts declare more than one domain names it; otherwise the generator takes the name from the one domain. |
| `needs` | a mapping | Optional | What the workload needs from the environment it runs in. A workload may need nothing. |
| `needs.database` | a mapping | Optional | A PostgreSQL schema of its own, on the resource its environment binds it to (D-54). |
| `needs.database.engine` | `postgres` | Required when `needs.database` is given | The database engine. |
| `needs.database.version` | a string | Optional | The PostgreSQL major version: `16` for exactly 16, `>= 16` for 16 or later. Without it, any version the resource runs. |
| `needs.database.migrate` | a list of strings of at most 1024 characters, 1 to 32 | Optional | The command and its arguments, run before the workload starts, as the schema's owner. Without it, no migration runs. |
| `serves` | a list of entries, at most 16 | Optional | Each endpoint that listens, public or not. A workload may listen on nothing but its health port. Names and ports are unique, and no port is the health port: EHOS checks these beside the schema. |
| `serves[].name` | a string of at most 15 characters | Required in each entry of `serves` | The endpoint's name, which is also a Kubernetes port name: lowercase letters, digits and single dashes, starting with a letter, at most 15 characters. `web` gets the application's own host; any other public one gets `<application>-<name>` (D-55). |
| `serves[].port` | an integer from 1024 to 65535 | Required in each entry of `serves` | A TCP port the workload listens on, from 1024 to 65535. |
| `serves[].public` | `true` or `false` | Optional, `false` by default | Whether the endpoint asks to be reachable from outside the installation. A request: EHOS decides whether to expose it. |
| `health` | a mapping | Required | Where EHOS probes the workload. EHOS never starts a workload it cannot probe, and never exposes this port. |
| `health.port` | an integer from 1024 to 65535 | Required | The port EHOS probes on. It is never exposed, and no entry of `serves` may use it. |
| `health.ready` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx once the workload can serve. |
| `health.live` | a string of at most 256 characters | Required | The HTTP path, starting with a slash, that answers 2xx while the workload is not stuck. |

<!-- END fields of ehos.yaml/v1 -->

Beside the schema, EHOS checks what JSON Schema cannot say:

- the names in `serves` are unique, and so are the ports;
- `health.port` is not one of the ports in `serves`: the health port is never served.

And it refuses what YAML can say and JSON cannot, before the schema sees the file: an anchor or an
alias, a tag, a directive, a key given twice in one mapping, a key that is not a string, more than
one document, and a number such as `.inf`. Plain values are read by YAML 1.2's core schema, so `yes`
and `on` are strings, not `true`. A file is UTF-8, and at most 64 KiB. What only makes a parser
work is refused too: nesting deeper than 16 levels, more than 256 of `[` and `{` anywhere in the
file, a list of more than 256 entries, and a file its parser has not read within a second.

Everything is strict: a key the schema does not know is refused, at any level. An EHOS that does not
know a key refuses it rather than ignore what it was asked for.

## Checking a file

The console's **Check an ehos.yaml** page, open to anyone signed in, checks a file pasted or uploaded.
**Register an application** on **Applications** links to it.
It shows every reason a file is refused, with the path of the value and its line, or what EHOS reads
from it, defaults applied, and the keys that the manifest adds to the file. For an
`ehos.yaml/v8` or later it also shows the kind of the workload and the utility services it asks for,
and for an `ehos.yaml/v9` both parts of `needs.people`. Given a manifest instead, it shows the
application's name, its two digests and its roles, and for an `ehos.manifest/v2` what EHOS reads
from its `needs`, `serves`, `health` and `sign_in`. It records nothing.

The API does the same at `POST /api/v1/ehos-yaml/check`, with a credential for the audience `ehos`
from the console's **Credentials** page, and the file as the body:

```bash
curl --fail-with-body -H "Authorization: Bearer $EHOS_CREDENTIAL" \
  --data-binary @ehos.yaml https://ehos.example.com/api/v1/ehos-yaml/check
```

| Status | Body | When |
| --- | --- | --- |
| 200 | `valid: true`, `version`, `latest`, `document`: what EHOS reads, defaults applied, and `manifest_adds`: each key the manifest adds, with where its value comes from | The file is valid `ehos.yaml` |
| 200 | `valid: true`, `version`, `application`, `kind`, `digest`, `authority_digest`, `capabilities`, `roles`, and `runtime`: for a v2 or later, `ehos_yaml` and what EHOS reads from its `needs` (`people` from `ehos.yaml/v3`, a mapping from `ehos.yaml/v9`, `database.seed` and `secrets` from `ehos.yaml/v4`, `egress` from `ehos.yaml/v5`, `mail` from `ehos.yaml/v6`, `compute` from `ehos.yaml/v7`, `services` from `ehos.yaml/v8`), `serves`, `health`, `sign_in` from `ehos.yaml/v2` and `kind` from `ehos.yaml/v8`, defaults applied; `null` for a v1 | The document is a valid application manifest ([docs/manifest.md](manifest.md)) |
| 401 | `error` and `message` ([terminal-api.md](terminal-api.md#calling-it)) | No valid credential for EHOS's API |
| 413 | `error: "too_large"` and `message` | The body is larger than 1 MiB |
| 422 | `valid: false`, and `errors`, each with the `path` of the value it is about (`""` for the file as a whole), its `line` when known, and a `message`: the first 50, sorted by line with those that have none first, then one counting any more | The document is refused |
| 429 | `error: "too_many_calls"` and `message`, with `Retry-After` in seconds | The person sent more than 60 documents in a minute. The checks and the submissions through the API and the checks in the console count together |

A body is a manifest when it is a JSON object that names one, `"schema": "ehos.manifest/…"`;
anything else is read as `ehos.yaml`.

## Versions

The format will change, and it changes the way Kubernetes changes its API versions
([D-51](adr/0051-ehos-yaml-is-defined-by-ehos.md)):

- `schema` names the version a file is written in. A file without it is refused, never guessed at.
- A released version is frozen: its schema is never edited, a correction included. Any change, a
  new key too, is a new version.
- EHOS reads every version it accepts into one internal model, and reaches a newer version from an
  older one by a conversion that changes no meaning: the file stays the same, with `schema` naming
  the next version, since each version to v8 only adds a key and a file without it asks for nothing
  the key would add. v9 also writes one value in its new form:
  - v1 to v2: v1 has no `sign_in`, and signs nobody in;
  - v2 to v3: no `needs.people`, and reads nobody;
  - v3 to v4: no `needs.database.seed` or `needs.secrets`, and seeds nothing and is given no
    secret;
  - v4 to v5: no `needs.egress`, and reaches no host outside the installation;
  - v5 to v6: no `needs.mail`, and sends no mail;
  - v6 to v7: no `needs.compute`, and asks for the environment's defaults;
  - v7 to v8: no `kind` and no `needs.services`, so it is an application and calls no utility
    service;
  - v8 to v9: `people: read` becomes `list: company` with no `capabilities`, which asks for the
    same.

  The checking page and the API will give a file in an older version converted to the newest.
- EHOS accepts every version from the oldest one no decision record has retired.

EHOS accepts `ehos.yaml/v1` to `ehos.yaml/v9`, the newest. Each version of the manifest takes the
`ehos.yaml` versions up to one ([docs/manifest.md](manifest.md)):

| `ehos_yaml` | The first manifest that takes it |
| --- | --- |
| `ehos.yaml/v1`, `ehos.yaml/v2` | `ehos.manifest/v2` |
| `ehos.yaml/v3` | `ehos.manifest/v3` |
| `ehos.yaml/v4` | `ehos.manifest/v4`; `ehos.manifest/v5`, whose roles may say which roles they may grant, takes v1 to v4 too |
| `ehos.yaml/v5` | `ehos.manifest/v6` |
| `ehos.yaml/v6` | `ehos.manifest/v7` |
| `ehos.yaml/v7` | `ehos.manifest/v8` |
| `ehos.yaml/v8` | `ehos.manifest/v9`; `ehos.manifest/v10`, which may name events, takes v1 to v8 too |
| `ehos.yaml/v9` | `ehos.manifest/v11` |
