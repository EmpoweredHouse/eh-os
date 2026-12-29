# A bundle, `ehos.bundle/v1` to `v4`

A deployment of an application takes an image and the files that describe it: the application
manifest ([manifest.md](manifest.md)) and the graph documents of its domain
([D-123](adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)).
A **bundle** is those files written together by one command from one checkout, with an index,
`bundle.json`, that names each by its path, its size and its SHA-256
([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
The image is not in it: a bundle is built beside an image, and named with it, by its digest, when
it is registered or deployed. A utility service's bundle may also hold one OpenAPI file, the
description of the service's API (`ehos.bundle/v2`, below). An application's bundle may also hold
its assistant document, which says what the application opens to an AI assistant
(`ehos.bundle/v3`, below). It may also hold its export document, which says what of its read
models leaves for EHOS's reader (`ehos.bundle/v4`, below).

## Writing one

`ehos_contract` writes a bundle in the application's CI:

```bash
mix ehos_contract.bundle --output-dir bundle
```

A project with no contracts has no manifest to send, and gets no bundle: the command refuses it
as `mix ehos_contract.manifest` does. Otherwise it writes the manifest as that command does,
every graph document as `mix ehos_contract.graph --output-dir` does, the assistant document as
`mix ehos_contract.assistant` does, and `bundle.json`, into a
directory that does not exist yet or is empty. It refuses one that holds anything, so a document of a contract removed
since an earlier run is never sent with the rest. It checks the index it writes against the schema
below and the rules beside it, and writes no bundle EHOS would refuse.

A utility service has no contract. In a utility service's repository that holds no `mix.exs`,
`ehosctl verify` writes its bundle: the manifest from its `ehos.yaml`, and no graph document. No
release of `ehosctl` does this yet. If the root of the
repository holds `openapi.json`, `openapi.yaml` or `openapi.yml`, the bundle holds that file too,
and is `ehos.bundle/v2`
([EmpoweredHouse/ehos-tools#917](https://github.com/EmpoweredHouse/ehos-tools/issues/917)).

```text
bundle/
  bundle.json
  ehos.manifest.json
  ehos.assistant.json
  graph/
    domain.Lending.Domain.json
    contract.lending.circulation.json
```

## Who reads one

- **EHOS**, when a pipeline or a person registers a build: the bundle is what a build holds
  ([builds-api.md](builds-api.md)). EHOS serves the schemas at `/schemas/ehos.bundle/v1.json`,
  `/schemas/ehos.bundle/v2.json`, `/schemas/ehos.bundle/v3.json` and
  `/schemas/ehos.bundle/v4.json`.
- **`ehosctl`**, which registers a build from a bundle and deploys one in place of `--manifest` and
  `--graph`.

Whoever reads a bundle checks each file against the size and digest its index gives before using
it, and reads no file the index does not name.

## `bundle.json`

Each version has a JSON Schema, `priv/schemas/ehos.bundle/v1.json` to `v4.json`, served at
`/schemas/ehos.bundle/<version>.json`. `ehos_contract` carries each version unchanged; from its
release 0.21, it writes `v3` for each application, and no release of it writes `v4` yet. A
released version is frozen: any change is a new version. EHOS reads all four versions.

| Field | Required | What it holds |
| --- | --- | --- |
| `schema` | yes | `ehos.bundle/v1`, `ehos.bundle/v2`, `ehos.bundle/v3` or `ehos.bundle/v4`. EHOS refuses an index without it, and does not guess the version |
| `manifest` | yes | The manifest, as a file: `path` is `ehos.manifest.json` |
| `graph` | yes | Each graph document, as a file, at most 512. `mix ehos_contract.bundle` writes at least the domain's; an index written otherwise may list none. `path` is in `graph/`: a letter or digit, then letters, digits, `.`, `_` or `-`, ending in `.json` |

A file is `{"path", "bytes", "sha256"}`:

| Field | What it holds |
| --- | --- |
| `path` | Relative to the directory that holds `bundle.json`, with `/` between its parts, at most 255 characters, `graph/` included: a domain module's name past about 240 characters makes a document the command refuses |
| `bytes` | Its size, from 1 to 1048576 bytes (1 MiB), as EHOS reads a manifest, a graph document, an assistant document, an export document and an OpenAPI file |
| `sha256` | The SHA-256 of its bytes, in lowercase hexadecimal |

Beside the schema, EHOS refuses an index whose graph documents hold more than 33554432 bytes
(32 MiB) in all, D-123's bound, and one that names a path twice, compared without regard to case,
as a file system that ignores case would unpack them.

```json
{
  "schema": "ehos.bundle/v1",
  "manifest": {
    "path": "ehos.manifest.json",
    "bytes": 4210,
    "sha256": "3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b8556"
  },
  "graph": [
    {
      "path": "graph/domain.Lending.Domain.json",
      "bytes": 18734,
      "sha256": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
    }
  ]
}
```

## `ehos.bundle/v2`: a utility service's OpenAPI file

A utility service has no contract, so EHOS computes no description of its API. Its bundle may
hold one OpenAPI file, which the developer of an application that calls the service reads, or
generates a client from. `v2` is `v1` with one more field:

| Field | Required | What it holds |
| --- | --- | --- |
| `openapi` | no | The OpenAPI file, as a file. `path` is `openapi.json`, `openapi.yaml` or `openapi.yml`, at the bundle's root |

- Only a utility service's bundle names `openapi`. EHOS refuses a build of an application whose
  bundle names one, because the description of an application comes from its contract.
- EHOS keeps the file with the build as it came. It checks the size and the SHA-256 that the index
  gives, and does not read the file. It does not check that the service answers as the file says.
- A person who may read the builds of the service downloads the file: in the console, on the
  **Builds** tab of the service, or through
  `GET /api/v1/applications/:name/builds/:id/openapi` ([builds-api.md](builds-api.md)). The
  console does not show the contents of the file.

```text
bundle/
  bundle.json
  ehos.manifest.json
  openapi.yaml
```

```json
{
  "schema": "ehos.bundle/v2",
  "manifest": {
    "path": "ehos.manifest.json",
    "bytes": 312,
    "sha256": "3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b8556"
  },
  "graph": [],
  "openapi": {
    "path": "openapi.yaml",
    "bytes": 20480,
    "sha256": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
  }
}
```

A bundle without an OpenAPI file may be `v1`, `v2` or `v3`.

## `ehos.bundle/v3`: an application's assistant document

An application can open some of its commands, queries and recorded events to an AI assistant that
a person uses. The application says which ones in its assistant document, `ehos.assistant/v1`,
which `mix ehos_contract.assistant` writes from its contracts. `v3` is `v2` with one more field:

| Field | Required | What it holds |
| --- | --- | --- |
| `assistant` | no | The assistant document, as a file. `path` is `ehos.assistant.json`, at the bundle's root |

- Only an application's bundle names `assistant`. EHOS refuses a build of a utility service whose
  bundle names one, because a utility service opens nothing to an assistant.
- EHOS reads the document before it keeps the build. The section
  [What EHOS refuses in an assistant document](#what-ehos-refuses-in-an-assistant-document) gives
  the rules.
- EHOS keeps the document with the build, and a deployment of the build keeps the same document.
  If a deployment has no assistant document, the application opens nothing to an assistant in
  that environment.
- If a deployment opens a capability to an assistant that a deployment there hides, the
  deployment needs `ehos.application.register` as well as `ehos.application.deploy`. A
  promotion that does so needs an approver who holds `ehos.application.register` too. EHOS counts
  each deployment there that is pending, activating or active. A capability that changes from
  listed to featured does not count.

```json
{
  "schema": "ehos.bundle/v3",
  "manifest": {
    "path": "ehos.manifest.json",
    "bytes": 4210,
    "sha256": "3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b8556"
  },
  "graph": [],
  "assistant": {
    "path": "ehos.assistant.json",
    "bytes": 2048,
    "sha256": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
  }
}
```

### What EHOS refuses in an assistant document

The schema of the document is `priv/schemas/ehos.assistant/v1.json`, a copy of the schema that
`ehos_contract` releases. EHOS refuses a document that the schema refuses. EHOS also refuses a
document that:

- is larger than 1 MiB, or nests, lists or holds more than a graph document can;
- opens a capability that the manifest does not offer, or offers as another kind;
- opens one capability two times;
- holds `$ref` or `$id` anywhere;
- features more than 5 capabilities;
- gives one capability guidance of more than 1,000 characters;
- has more than 1,000 capabilities;
- has more than 500 fields in the input and the output of one capability, each field counted at
  each depth;
- has the schema of a field more than 8 levels deep;
- has a label, the title of a field, or a value of an enum, of more than 256 characters or
  2,048 bytes, or with a control, format, separator or private-use character, such as a line
  break or a direction mark, or a character that Unicode marks as default ignorable, such as a
  variation selector. One selector U+FE0F right after a character that is not a space is accepted;
- has guidance or a description with a character that a person does not see: a control, format,
  line separator, paragraph separator or private-use character other than a line feed or a tab, a character that Unicode
  marks as default ignorable, such as a variation selector, or a code point that Unicode has not
  assigned. The model of an assistant reads such a character. One selector U+FE0F right after a
  character that is not a space is accepted, so that an emoji shows as an emoji.

Each reason starts with `assistant document:` and gives the place of the value in the document.

EHOS keeps a document that it accepted, and a rule above can change after that. Each time that EHOS
gives a kept document to an assistant, it reads the texts and labels of the document again with
the rules of today:

- If a description or guidance has a character that a person does not see, the assistant gets
  null in its place. The capability stays open.
- If EHOS refuses a label, the title of a field or a value of an enum, the assistant does not
  get the capability, process or contract that holds it. The credential that EHOS gives the
  assistant for the application does not hold a capability that EHOS leaves out.
- If EHOS leaves out a contract, the capabilities of that contract stay open.

To give the assistant all of the document again, deploy the application with a document that
EHOS accepts today.

EHOS accepts a document of up to 1 MiB, but the MCP server reads at most 256 KiB for one person.
These 256 KiB hold what each application in the environment opens to that person. If the
applications of a person open more than that together, the assistant of that person cannot use
the environment. Keep each assistant document well below 256 KiB.

## `ehos.bundle/v4`: an application's export document

An application can let some of its read models leave for EHOS's reader, the role that serves them
to a recipient outside the installation. A read model leaves only when its contract marks it. Then
`mix ehos_contract.ei_export` writes the marked read models, and how each field leaves, into the
export document of the application, `ehos.ei_export/v1`. While a read model leaves, the business
description of the application leaves too. An application that marks none has no export document,
and nothing of it leaves. Its bundle stays `v3`. `v4` is `v3` with one more field:

| Field | Required | What it holds |
| --- | --- | --- |
| `ei_export` | no | The export document, as a file. `path` is `ei_export.json`, at the bundle's root |

- Only an application's bundle names `ei_export`. EHOS refuses a build or a deployment of a
  utility service whose bundle names one, because a utility service has no read models to export.
- EHOS reads the document before it keeps the build. If EHOS refuses the document, it still keeps
  the build and deploys it. The build keeps the reasons, and the export of each deployment of the
  build is paused. While such a deployment is in force in a production environment, no view and no
  business description of the application leaves from there. Recipients see that the export is paused, but not the reasons. Each
  reason starts with `export document:` and gives the place of the value in the document. The
  reasons are in `ei_export` of the build and of the deployment
  ([deployments-api.md](deployments-api.md)). The page of the application's environment shows them
  while the deployment is current.
- EHOS refuses an export document of which no view leaves.
- EHOS keeps a document that it accepted with the build, and a deployment of the build keeps the
  same document. If a deployment has no export document, nothing of the application leaves from that
  environment.
- A client that sends a bundle to an EHOS that does not serve `/schemas/ehos.bundle/v4.json` sends
  it as `v3`, without the export document. No release of `ehosctl` sends the export document yet.

```json
{
  "schema": "ehos.bundle/v4",
  "manifest": {
    "path": "ehos.manifest.json",
    "bytes": 4210,
    "sha256": "3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b8556"
  },
  "graph": [],
  "assistant": {
    "path": "ehos.assistant.json",
    "bytes": 2048,
    "sha256": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
  },
  "ei_export": {
    "path": "ei_export.json",
    "bytes": 8192,
    "sha256": "2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae"
  }
}
```

## Background

- [D-260](adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md):
  what of an application's read models leaves for a recipient outside the installation, and why a
  refused export document pauses the export and does not refuse the deployment.
- [D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md):
  what an application opens to an AI assistant, and why a wider opening needs the right to register.
