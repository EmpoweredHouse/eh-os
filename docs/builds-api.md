# The builds API

An application's CI registers every build it publishes, so EHOS knows each version by the commit it
came from before anyone deploys it
([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
A build is the image, by its digest, with the bundle one command wrote beside it
([bundle.md](bundle.md)), and the commit, ref and run GitHub's token names. A person may register a
build too; what they state of it is shown as stated by them. `ehosctl builds register` and
`ehosctl builds list` call these routes
([EmpoweredHouse/ehos-tools#498](https://github.com/EmpoweredHouse/ehos-tools/issues/498)). Set by
step 3 of [builds as records](plans/builds-as-records.md)
([#1032](https://github.com/EmpoweredHouse/eh-os/issues/1032)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)). A
refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md) and the route's own sentence.

## Registering a build

`POST /api/v1/applications/:name/builds` takes:

- **a pipeline's credential** ([deployment-identity-api.md](deployment-identity-api.md)), from any
  ref its trust accepts. It is the one route a pipeline's credential reaches beyond making and
  deploying to its application's ephemeral environments (D-110). Registering deploys nothing, so a
  pull request's credential still deploys only to its own environment (D-121);
- **a person's credential**, holding `ehos.application.deploy` on the application.

At most 60 registrations a minute are taken on each node of the governance plane per application and
ref, the ref GitHub's token names, so a pull request's workflow spends its own ref's 60, not
`main`'s; a person's
are counted per application and person; and the application's together, at most 240.
Past them the answer is 429 `too_many_calls`, with `retry-after`, and the refusal is counted in EHOS's
logs rather than recorded.

The body is `multipart/form-data`, its parts in this order:

| Part | What it holds | At most |
| --- | --- | --- |
| `build` | JSON: `image`, pinned by digest (`<repository>@sha256:<64 hexadecimal digits>`), and `stated`, the fields below | 256 KiB |
| `bundle` | The bundle's `bundle.json`, as written | 256 KiB |
| `manifest` | `ehos.manifest.json`, as written | 1 MiB |
| `graph` | One graph document per part, in the order `bundle.json` lists them | 1 MiB each, 512 documents, 32 MiB in all |
| `assistant` | An application's assistant document, only when `bundle.json` names one ([bundle.md](bundle.md#ehosbundlev3-an-applications-assistant-document)) | 1 MiB |
| `ei_export` | An application's export document, only when `bundle.json` names one ([bundle.md](bundle.md#ehosbundlev4-an-applications-export-document)) | 1 MiB |
| `openapi` | A utility service's OpenAPI file, only when `bundle.json` names one ([bundle.md](bundle.md#ehosbundlev2-a-utility-services-openapi-file)) | 1 MiB |

EHOS checks each file against the size and SHA-256 `bundle.json` gives it, `bundle.json` against
its schema, the manifest as a deployment's is (an `ehos.manifest/v2` or later, of this application),
and the graph documents as a deployment's are (D-123). A build keeps the manifest's bytes and its
graph documents, once per application, so a deployment can be made from it later. It keeps a
utility service's OpenAPI file as it came, and refuses one in an application's build. It reads an
application's assistant document as a deployment's is, against the manifest, and keeps it with the
build; it refuses one in a utility service's build. It reads an application's export document as a
deployment's is, and keeps it with the build. If EHOS refuses the export document, it still keeps
the build, with the reasons. No view and no business description of the application leaves while a
deployment of that build is in force. It refuses an export document in a utility service's build.

### What GitHub's token names

A pipeline's build takes, from the exchange that issued its credential, and never from the request:
the repository by its id and name, `ref`, `commit`, `event`, `workflow` (`job_workflow_ref`), and
`run_id` with `run_attempt`. For a pull request, the commit is GitHub's test merge, as in D-129.

**One build per run attempt.** The same run attempt of the same repository registering again gets
the build it registered, 200, when the image's digest and `bundle.json`'s are the same, whoever
won a race to register it; otherwise 409 `already_registered`. The same bundle from two runs is two
builds.

### What a run or a person states

`stated` is optional, and so is each of its fields. EHOS checks a field's form, never its truth.

| Field | Form |
| --- | --- |
| `commit`, `ref` | A person's alone: a pipeline's are GitHub's token's, and one it states is refused. A commit is 40 or 64 lowercase hexadecimal characters; a ref follows git's rules for a ref name, in printable ASCII, at most 255 bytes |
| `title`, `author` | The commit's first line and its author's name: text kept normalised to NFC, 1 to 256 code points, with no control character and no bidirectional control (U+202A to U+202E, U+2066 to U+2069). Another script, and a joiner, are taken |
| `committed_at` | An RFC 3339 time in UTC (`2026-10-27T09:30:00Z`), no later than the registration |
| `pull_request` | `number`, a positive integer; `head`, a commit; `title`, text as above |
| `commits` | The commits before it, newest first, at most 100, each `{"commit", "title"}` |

A field outside its form, or a key not named here, refuses the build, with a reason for each.

### Answers

| Status | When |
| --- | --- |
| 201 | `{"build"}`, registered |
| 200 | `{"build"}`, the build this run attempt registered before, with the same bundle |
| 403 | `forbidden`: the caller may not deploy the application |
| 404 | `not_found`: no such application |
| 409 | `already_registered`: this run attempt registered another image or bundle |
| 413 | `too_large`: a part past its size |
| 422 | `invalid`: a part missing or out of its place, or a body that is not `multipart/form-data`, with the message alone; or, with `reasons` (at most 50, each cut to 256 characters, and then a line saying how many more there are), a file not the one `bundle.json` names, `bundle.json`, the manifest, a graph document, the assistant document, an export document in a utility service's build, or a stated field refused; `invalid_image`: the image is not pinned by digest; `image_not_allowed`: the image is outside the prefixes the installation runs images from, which the message names, or a pipeline's image on `ghcr.io` is outside the path of the repository the pipeline runs in, which the message names. A run attempt that registered the build before gets it again with 200 |
| 429 | `too_many_calls`: past 60 registrations in a minute of the application and the ref, or the person, or 240 of the application; or the caller's credential, or person, already reading another registration's or deployment's parts on the node, or four of its deployment identity's |

Every registration whose parts were read, kept or refused, is `build.register` in the audit record,
with the image and the run, and so is a refusal of who may register, at most 60 a minute of one
principal. A body refused for its form before its parts are read, a 413 or a 422 with no
`reasons`, is not recorded, as a deployment's is not.

## Reading builds

`GET /api/v1/applications/:name/builds` lists an application's builds, newest first, to a person who
holds `ehos.application.deploy`, `ehos.application.register` or `ehos.release.approve` anywhere in
it, as its promotions are read. A pipeline's credential reads none. `ref` keeps the builds GitHub's token named that ref for;
`limit`, from 1 to 200, at most so many (50 unless given). A refusal is recorded as `build.read`.

A build is:

```json
{
  "id": "…",
  "image": "ghcr.io/acme/office-client@sha256:…",
  "image_digest": "sha256:…",
  "manifest_digest": "sha256:…",
  "bundle_digest": "…",
  "openapi": null,
  "ei_export": {"state": "exported", "reasons": []},
  "ref": "refs/heads/main",
  "source": {
    "kind": "github_run",
    "repository_id": 123456,
    "repository": "acme/office-client",
    "ref": "refs/heads/main",
    "commit": "…",
    "event": "push",
    "workflow": "acme/office-client/.github/workflows/ci.yml@refs/heads/main",
    "run_id": 51001,
    "run_attempt": 1
  },
  "stated": {"title": "Lend a book for longer", "author": "Ada Lovelace"},
  "registered_at": "2026-10-27T09:31:02.123456Z",
  "registered_by": "ada@example.com"
}
```

`openapi` is the name of the OpenAPI file that a utility service's build holds, or null.
`ei_export` is what a deployment of the build lets out to EHOS's reader. `state` is `exported` when
the build keeps an export document, `paused` when EHOS refused the one it brought, and `none` when
it brought none. With `paused` and `none`, no view and no business description leaves. `reasons`
gives the reasons of a refusal, else `[]`. `ref` and `source` are GitHub's token's alone, and null
for a person's build: a ref they stated is under `stated`, and `?ref=` never finds it.
`registered_by` is the person a pipeline acts for, or who registered it, and null for an agent.

## Downloading a utility service's OpenAPI file

`GET /api/v1/applications/:name/builds/:id/openapi` gives the OpenAPI file of a utility service's
build, as the bundle held it, to a person who may read the service's builds. The answer is
`application/octet-stream`, with `content-disposition: attachment` and the file name
`<name>-<path>`, so a browser saves it and does not show it. `ehosctl builds openapi`, in no release
yet, downloads it ([ehosctl.md](ehosctl.md)).

| Status | When |
| --- | --- |
| 200 | The file, as it came |
| 403 | `forbidden`: the caller may not read the service's builds |
| 404 | `not_found`: no such application, no such build of it, or a build that holds no OpenAPI file |

The console's **Builds** tab links the same file at `/applications/:name/builds/:id/openapi`.

## How long a build is kept

A build a deployment names is kept for good, as that deployment is, and is deployed by its id, a
commit or `latest` of a ref ([manifest.md](manifest.md#deploying-a-build)). A build no deployment
names is removed 30 days after it was registered, or as the 51st unused build
of its ref in its repository, the oldest of that ref first, so pushes to one ref, a pull request's,
never remove another ref's; a person's builds, which no token named a ref of, are counted as
theirs. Its graph documents, its assistant document and its export document go with it unless a
deployment or another build keeps them. The
governance plane removes them itself, every ten minutes on each node, a hundred at a time for
about a minute, the nodes sharing the work, each removal recorded as `build.expire`. A build is
never changed, so what was stated of it, a commit's author among it, is kept as long as the build
is.
