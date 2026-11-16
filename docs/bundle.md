# A bundle, `ehos.bundle/v1` and `v2`

A deployment of an application takes an image and the files that describe it: the application
manifest ([manifest.md](manifest.md)) and the graph documents of its domain
([D-123](adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)).
A **bundle** is those files written together by one command from one checkout, with an index,
`bundle.json`, that names each by its path, its size and its SHA-256
([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
The image is not in it: a bundle is built beside an image, and named with it, by its digest, when
it is registered or deployed. A utility service's bundle may also hold one OpenAPI file, the
description of the service's API (`ehos.bundle/v2`, below).

## Writing one

`eh-os-contract` writes a bundle in the application's CI:

```bash
mix eh_os_contract.bundle --output-dir bundle
```

A project with no contracts has no manifest to send, and gets no bundle: the command refuses it
as `mix eh_os_contract.manifest` does. Otherwise it writes the manifest as that command does,
every graph document as `mix eh_os_contract.graph --output-dir` does, and `bundle.json`, into a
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
  graph/
    domain.Lending.Domain.json
    contract.lending.circulation.json
```

## Who reads one

- **EHOS**, when a pipeline or a person registers a build: the bundle is what a build holds
  ([builds-api.md](builds-api.md)). EHOS serves the schemas at `/schemas/ehos.bundle/v1.json` and
  `/schemas/ehos.bundle/v2.json`.
- **`ehosctl`**, which registers a build from a bundle and deploys one in place of `--manifest` and
  `--graph`.

Whoever reads a bundle checks each file against the size and digest its index gives before using
it, and reads no file the index does not name.

## `bundle.json`

Each version has a JSON Schema, `priv/schemas/ehos.bundle/v1.json` and `v2.json`, served at
`/schemas/ehos.bundle/<version>.json`. `eh-os-contract` carries `v1` unchanged and writes `v1`. A
released version is frozen: any change is a new version. EHOS reads both versions.

| Field | Required | What it holds |
| --- | --- | --- |
| `schema` | yes | `ehos.bundle/v1` or `ehos.bundle/v2`. EHOS refuses an index without it, and does not guess the version |
| `manifest` | yes | The manifest, as a file: `path` is `ehos.manifest.json` |
| `graph` | yes | Each graph document, as a file, at most 512. `mix eh_os_contract.bundle` writes at least the domain's; an index written otherwise may list none. `path` is in `graph/`: a letter or digit, then letters, digits, `.`, `_` or `-`, ending in `.json` |

A file is `{"path", "bytes", "sha256"}`:

| Field | What it holds |
| --- | --- |
| `path` | Relative to the directory that holds `bundle.json`, with `/` between its parts, at most 255 characters, `graph/` included: a domain module's name past about 240 characters makes a document the command refuses |
| `bytes` | Its size, from 1 to 1048576 bytes (1 MiB), as EHOS reads a manifest, a graph document and an OpenAPI file |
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

A bundle without an OpenAPI file may be `v1` or `v2`.
