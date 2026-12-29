# The application manifest, `ehos.manifest/v1` to `v11`

An application tells EHOS what it offers in an application manifest: its capabilities, which are
its declared commands, and the roles made of them ([D-32](adr/0032-application-manifest.md)).
People are given roles, never capabilities one by one ([D-31](adr/0031-roles-and-the-union-credential.md)).
From `ehos.manifest/v2` on, the same document is the application's `ehos.yaml` extended with what
it offers, so it also says what its workload needs, what it serves and where it is probed
([D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)). This page is the schema a
generator writes against, and what EHOS checks. The rules for the digest are in
[D-38](adr/0038-manifest-schema-and-digest.md) and D-52.

`ehos_contract` generates the manifest from an application's contracts and, for v2 and later,
from its `ehos.yaml`, in the application's CI (`mix ehos_contract.manifest`). A manifest written by
hand against this page is equally valid: EHOS validates the document, not who wrote it.

All eleven versions are accepted. A v1 registers an application as it always has; a v2 or later can
also be deployed, since a v1 says nothing about the workload. A v3 is a v2 that may carry an
`ehos.yaml/v3`, a v4 one that may carry an `ehos.yaml/v4`, a v5 a v4 whose roles may say which
other roles they may grant, a v6 a v5 that may carry an `ehos.yaml/v5`, a v7 a v6 that may carry
an `ehos.yaml/v6`, a v8 a v7 that may carry an `ehos.yaml/v7`, and a v9 a v8 that may carry an
`ehos.yaml/v8`, and so may be the manifest of a utility service, which offers no capability and
no role. A v10 is a v9 that may also name the events the application publishes to other
applications and the events of other applications it subscribes to. A v11 is a v10 that may
carry an `ehos.yaml/v9`.

## Submitting one

A manifest is uploaded in the console, at **Applications**, or sent to EHOS's API.
Either needs `ehos.application.register`: at the whole platform for an application EHOS does not
know yet, which the submission creates, and for the application when it exists. A document whose
digest the application already has creates nothing.

The console's upload also takes the `ehos.yaml` of a utility service, which says `kind: service`.
EHOS writes the manifest from the file as [`ehos.manifest/v9`](#ehosmanifestv9) says, and submits
it. The upload refuses the `ehos.yaml` of an application: its manifest comes from its contracts.

The first manifest of a name registers it as the kind of workload the manifest is: an application,
or a utility service. The kind does not change. EHOS refuses a manifest of the other kind under that
name, when it is submitted, deployed or registered with a build, with the reason
`kind: invoice-pdf is registered as a utility service, and the manifest is an application's. A
registered name never changes its kind`.

The API takes the document as the body of `POST /api/v1/applications/manifests`, with a credential for
the audience `ehos` from the console's **Credentials** page
([D-33](adr/0033-credential-format-and-keys.md)):

```bash
curl --fail-with-body -H "Authorization: Bearer $EHOS_CREDENTIAL" \
  -H "Content-Type: application/json" --data-binary @manifest.json \
  https://ehos.example.com/api/v1/applications/manifests
```

| Status | Body | When |
| --- | --- | --- |
| 201 | `application`, `version`, `digest`, `outcome: "created"` | A new version was recorded |
| 200 | The same, with `outcome: "known"` | The application already has a version with this digest |
| 401 | `error` and `message` ([terminal-api.md](terminal-api.md#calling-it)), and a `WWW-Authenticate` challenge | No credential, or one that is expired, signed by another key, or for another audience |
| 403 | `error: "forbidden"` and `message` | The caller does not hold `ehos.application.register` where it is needed, or holds it neither at the whole platform nor at an application, whatever the document is ([D-50](adr/0050-a-submission-is-refused-before-its-document-is-read.md)) |
| 413 | `error: "too_large"` and `message` | The body is larger than 1 MiB |
| 422 | `error: "invalid"` and `message`, and `reasons`, each naming a field and at most 256 Unicode code points long: the first 50 in sorted order, then, if there are more, a line counting them | The document is refused, or is of the other kind than the name is registered as |
| 429 | `error: "too_many_calls"` and `message`, with `Retry-After` in seconds | The person sent more than 60 documents in a minute. The checks and the submissions through the API and the checks in the console count together |

Every submission that reaches a decision is in the audit record, refused or not.

A version is kept forever, and is in force in no environment until a deployment of it puts it in
force there, in production a promotion's. Nobody puts a version in force by hand. A version that a
person put in force by hand before an upgrade stays in force until the next deployment there, and
the application page's Roles tab marks it. A review shows
what a version changes against the version in force: capabilities and roles added and removed,
and roles whose capabilities grew. A role that grew gives everyone bound to it more than they had.
A version whose authority digest, below, is the one in force changes no one's authority, such as
one that changes only a port or a health path. The API lists and reviews versions
([versions-api.md](versions-api.md)).

## Deploying with one

An `ehos.manifest/v2` or later goes with an image to an environment in one decision, a
deployment ([D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)). A production
environment is refused, `promotion_required`: production is reached only by promoting a candidate
deployed elsewhere ([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [promotions-api.md](promotions-api.md)). It needs
`ehos.application.deploy` in the environment, and `ehos.application.register` there as well when
the manifest's authority digest is not the one in force: a new image, a port or a health path
changes no one's authority. The deployment keeps the manifest as a version and puts it in force,
binds each need, gives the operator the objects it realises, and records the image's digest and
both of the manifest's; or it is refused, recorded, and nothing reaches the cluster.

In the console, **Deploy** takes the environment, the image and the manifest, pasted or uploaded,
and shows the preview first: the application, both digests, what the manifest's authority adds and
takes away against the version in force, each need's binding, and every reason the deployment
would be refused. Only a preview without refusals can be confirmed, and the deployment is refused
when another version came into force after it. An application's page has a tab for each
environment where the person holds `ehos.application.deploy` or `ehos.application.register`: the
deployment in force, with its state and address, and the deployments and refusals before it, with
why each failed or was refused.

The API takes the manifest as the body of `POST /api/v1/deployments`, read as it was sent, with the
environment's name and the image, pinned by digest, as parameters:

```bash
curl --fail-with-body -H "Authorization: Bearer $EHOS_CREDENTIAL" \
  -H "Content-Type: application/json" --data-binary @manifest.json \
  "https://ehos.example.com/api/v1/deployments?environment=production&image=ghcr.io/example/ledger@sha256:$DIGEST"
```

A person may say where the image came from with `commit`, 40 or 64 lowercase hexadecimal
characters, and `ref`, a ref name in printable ASCII of at most 255 bytes; EHOS checks their form,
never their truth, and shows them beside the digest as stated by that person. A pipeline's
deployment is named by the GitHub run its credential was exchanged for instead, and what it sends
here is not taken ([D-129](adr/0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md)). Nothing is decided on either: what is approved and
pinned is the digest.

| Status | Body | When |
| --- | --- | --- |
| 201 | `deployment`, `image`, `digest`, `authority_digest`, `state: "activating"`, `source`, `build` (null when made from files) | The deployment was decided, and its objects written |
| 401 | `error` and `message` ([terminal-api.md](terminal-api.md#calling-it)), and a `WWW-Authenticate` challenge | As for a submission |
| 403 | `forbidden` | The caller does not hold `ehos.application.deploy` there, or `ehos.application.register` too for a manifest that puts another authority in force, or for an assistant document that opens a capability that a deployment there hides, counted as `diff.capabilities_opened` counts them below |
| 404 | `not_found` | No environment has that name, or it was removed meanwhile |
| 409 | `unbound`, `database_kept`, `name_taken`, `name_too_long`, `host_too_long`, `object_taken`, `schema_taken`, `binding_moved`, `not_its_environment`, `conflict` | The environment cannot take it: a need it cannot bind, a database the application used there that the manifest drops, a name another application's there, an entry's name past 63 characters or an address past 253, the deployment's object or a schema another's, a binding that moved meanwhile, an ephemeral environment of another application (D-98), or the deployment could not be recorded |
| 413 | `too_large` | The body is larger than 1 MiB |
| 422 | `invalid`, with `reasons` for a manifest; `invalid_image`; `image_not_allowed` | A parameter is missing, a stated `commit` or `ref` is outside its form, or the manifest is refused, or is an `ehos.manifest/v1`; the image is not named by digest; the image is outside the prefixes the installation runs images from, or a pipeline's image on `ghcr.io` is outside the path of its own repository, which the message names |
| 409 | `superseded`, with the deployment, `state: "superseded"` | A later deployment of the application there was decided before this one's objects were written, so they are not |
| 429 | `too_many_calls`, with `Retry-After` | The caller's credential, or person, was already reading another deployment's, preview's or build registration's parts on the node, or four of its deployment identity's were |
| 502 | `cluster_refused`, with the deployment, `state: "failed"` and `failure` | The deployment was decided, and the cluster did not take its objects |

Every refusal is `{"error": "<code>", "message": "<sentence>"}`, the sentence the deploy page says
([refusals.md](refusals.md)), with the fields the table names beside it.

To send the files of the application with the manifest, send a body of `multipart/form-data` with
these parts, in this order:

| Part | What it holds | At most |
| --- | --- | --- |
| `manifest` | The manifest, as written | 1 MiB |
| `graph` | One graph document per part, none or more | 1 MiB each, 512 documents, 32 MiB in all |
| `assistant` | The assistant document of the application, if it has one ([bundle.md](bundle.md#ehosbundlev3-an-applications-assistant-document)) | 1 MiB |

EHOS reads the assistant document against the manifest. If EHOS refuses it, EHOS refuses the
deployment with 422 `invalid` and its `reasons`. If the body has no part `assistant`, the
application opens nothing to an AI assistant in that environment.

### Deploying a build

A build an application's CI registered ([builds-api.md](builds-api.md)) is deployed by naming it,
with no body: the build holds its image, its manifest, its graph documents and its assistant
document
([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).

```bash
curl --fail-with-body -X POST -H "Authorization: Bearer $EHOS_CREDENTIAL" \
  "https://ehos.example.com/api/v1/deployments?environment=try-42&application=ledger&build=latest&ref=refs/heads/main"
```

- `build` is a build's id, looked up within the application named and otherwise not found; a
  commit, 40 or 64 lowercase hexadecimal characters; or `latest`, with the `ref` it is the latest
  of.
- `ref` is a ref as GitHub's token names it, in full: `refs/heads/main`, `refs/pull/42/merge`.
- A commit and `latest` are resolved by EHOS among the builds whose commit or ref GitHub's token
  named, to the highest run and then attempt, so an old run run again does not pass a newer one. A
  build a person registered is deployed by its id alone, whatever ref they stated.
- `repository`, `owner/name` as on GitHub, in any case, is needed when the builds that match come
  from more than one repository, and narrows them to the repository that last registered a build
  under that name, so one deleted and made again under its old name is not taken for the new one.
- `image`, a stated `commit`, a `ref` without `latest`, and a body are refused beside `build`.

The deployment is decided exactly as one of the same files is, refused where that one would be,
and keeps its build: its answer's `build`, and the application's history's
([deployments-api.md](deployments-api.md)). It is named as its build is: `github_run`, the run
that registered the build, or `stated`, as the person who registered it stated it. A promotion
carries the build to production, and a build a deployment names is kept for good. A build being
removed meanwhile is waited for, a few seconds at most, and the deployment is then refused as not
found.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | The caller does not hold `ehos.application.deploy` for the application there, or, for a name no application has, at the whole platform |
| 404 | `build_not_found` | No build of the application has that id, or matches the commit or `latest`, the application is none (to someone who may deploy at the whole platform), or the build was removed meanwhile |
| 422 | `repository_required` | Builds of more than one repository match, and `repository` names none |
| 422 | `invalid` | `application` or `build` is missing, `build` or `repository` is outside its form, `latest` has no full `ref`, or something is sent beside the build that it names itself; not recorded, as a missing parameter is not |

Every other answer is the table's above.

What the deploy page shows before it is confirmed is `POST /api/v1/deployments/preview`, with the
same body and the environment's name alone as parameter (P-4, #373). It writes nothing, and answers
200 with the preview: `application`, `known` and `kind`, `environment`, `digest` and `authority_digest`,
`in_force` and `authority`, `diff` and `described` as a version's review gives them, `register`
(`needed`, `held`), `needs` (each with `need`, `engine`, `version`, and `bound` or `refused`),
`egress` (the hosts outside the installation the manifest names, each with `host` and `port`),
`sign_in`, `people`, `services` (the names of the utility services it asks to call), and
`refusals`, empty when the deployment would be taken. A caller who may not
deploy the application there is refused, 403 `forbidden`, and recorded as `deployment.preview`, as
the deploy page does. A name no environment has is 404 `not_found`, and a manifest EHOS refuses 422
`invalid` with `reasons`; neither is a decision, and neither is recorded. A caller who already
reads another deployment's, preview's or build registration's parts gets 429 `too_many_calls`,
as for a deployment.

The preview takes the body of the deployment. It reads the graph documents under their limits,
but does not check them. A body with more graph documents than a deployment may bring gets 413
`too_large`. It reads the `assistant` part as the deployment does.

- `diff.capabilities_opened` names each capability that the document opens to an assistant and
  that a deployment there hides. EHOS counts each deployment there that is pending, activating or
  active, because an earlier one is in force again if the newer ones fail. When there is none, the
  field names each capability that the document opens. It is given whenever the body has an
  `assistant` part: `[]` when the document opens none, or when EHOS refuses it, and then
  `refusals` says why. It is missing when the body has no `assistant` part;
- `register.needed` is `true` when it names one, because the deployment then needs
  `ehos.application.register`;
- a document that EHOS refuses gives its reasons in `refusals`.

The decision is recorded, allowed or refused, but for a body too large, a missing parameter or a
name no environment has. A deployment is `pending` once decided, and `activating` once the
cluster has its objects; the decision holds no lock while the cluster is asked. The version stays
in force when the cluster does not take them. Whether it became `active`,
or `failed` and why, the API reads as the application's page shows it
([deployments-api.md](deployments-api.md)).

While the governance plane has no ready pod, a connection to its address fails: it ends its own
TLS, and nothing else answers for it ([D-117](adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)). Nothing was
decided; try again once it returns.

## `ehos.manifest/v1`

A JSON object of at most 1 MiB. Every field below is the whole list: any other field, at any level,
is refused, and the refusal names it.

The document has at most 32 fields. The same bounds hold inside `engine`, `contracts`,
`capabilities`, `roles` and, in later versions, `offers`: a list has at most 1000 entries, a
capability's `principals` at most 32, and an object at most 32 fields. EHOS refuses a longer one by
its length, and gives no other reason with it. Where a version gives a smaller number, that number
holds.

| Field | Required | What it holds |
| --- | --- | --- |
| `schema` | yes | `"ehos.manifest/v1"` |
| `application` | yes | The application's name and namespace: a DNS label that starts with a letter, at most 63 characters. `ehos` is the platform's own and is refused |
| `capabilities` | yes | At least one capability, below |
| `roles` | yes | At least one role, below |
| `engine` | no | The generator that wrote the document: `name` and `version`, both strings |
| `contracts` | no | The contracts it was generated from: each with `name` (the contract's id, such as `appunite_equipment.computers`), `version` and `digest`, all strings, names unique. Informational: it is in the manifest digest, not in the authority digest ([D-76](adr/0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md)) |

A **capability**:

| Field | Required | What it holds |
| --- | --- | --- |
| `name` | yes | `<application>.<command>`: the namespace, a dot, and `command`, so at most 127 characters |
| `command` | yes | The declared command: lowercase letters, digits and underscores, starting with a letter, at most 63 characters |
| `label` | yes | What a person reads before binding a role that holds it: one line of at most 256 characters and 2048 bytes, with no control, format, separator or private-use character (a line break, a direction mark, a zero-width space). It has no character that Unicode marks as default ignorable, such as a variation selector, other than one U+FE0F right after a character that is not a space ([D-75](adr/0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md), [D-220](adr/0220-a-label-also-refuses-a-character-a-font-may-draw-as-nothing-but-the-emoji-selector.md)) |
| `process` | no | The business process of the capability's contract, left out when the contract has none. Informational: EHOS checks only that it is a string, grants, groups and filters nothing by it, and leaves it out of the authority digest ([D-76](adr/0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md)) |
| `principals` | yes | The kinds of principal that may issue it, at least one, each a lowercase identifier of at most 63 characters, none twice |

A **role**:

| Field | Required | What it holds |
| --- | --- | --- |
| `name` | yes | `<application>.<name>`. The part after the dot is lowercase letters, digits and underscores, starts with a letter, and is at most 63 characters on its own ([D-48](adr/0048-manifest-names-are-at-most-63-characters.md)) |
| `label` | yes | What a person reads when they bind it, bounded as a capability's label is |
| `capabilities` | yes | At least one name of a capability declared in the same document, none twice |

No two capabilities, roles or contracts share a name.

## `ehos.manifest/v2`

An `ehos.yaml` that `ehos_contract` has extended with what the application's contracts offer
([D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)). Every key of that
`ehos.yaml` but `schema` is at the same path with the same value, and the generator adds the rest.
A JSON object of at most 1 MiB, and, as in v1, any field not below, at any level, is refused by
name.

| Field | Required | What it holds |
| --- | --- | --- |
| `schema` | yes | `"ehos.manifest/v2"` |
| `ehos_yaml` | yes | The version of `ehos.yaml` the file was written in, `"ehos.yaml/v1"` or `"ehos.yaml/v2"`. `needs`, `serves`, `health` and `sign_in` are read as that version |
| `application` | yes | As in v1. The generator takes it from the contract's domain, or keeps the one `ehos.yaml` names |
| `offers` | yes | `capabilities` and `roles`, each as in v1 and checked as v1's are, and nothing else, except that a capability may be a query or a recording (below) |
| `engine` | no | As in v1 |
| `contracts` | no | As in v1 |
| `needs` | no | As in `ehos.yaml` of the version `ehos_yaml` names ([docs/ehos-yaml.md](ehos-yaml.md)) |
| `serves` | no | As in that `ehos.yaml` |
| `health` | yes | As in that `ehos.yaml`, which requires it |
| `sign_in` | no | From `ehos.yaml/v2`, as in that `ehos.yaml` ([D-69](adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)), and `sign_in.applications` may not name `application`. Not in the authority form: an application's side agrees to it on its own (D-64) |

**A capability in v2** has exactly one of `command`, `query` and `record`
([D-73](adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)): the declared command, the
declared query, or the declared event a person records without a decision. Each is a lowercase
identifier of at most 63 characters, and `name` repeats it under the application's namespace, as for
a command. A role may hold capabilities of all three kinds. The canonical form writes only the one a
capability has, so a manifest of commands has the digests it had before. For example, a query:
`{"name": "appunite-equipment.inventory_list", "query": "inventory_list", "label": "Lista komputerów",
"principals": ["human"]}`.

A reason `needs`, `serves`, `health` or `sign_in` is refused for is the one `ehos.yaml` gives, with
the path of the value, such as `serves[0].port: must be an integer from 1024 to 65535`.

**Which keys of `needs` are authority.** Every key a manifest accepts under `needs` is marked in
EHOS's definition of v2 (`Ehos.Applications.Manifest.V2`): it either asks the environment for
something to run with, or names a capability or a subscription, which puts it in the authority form
below. `ehos.yaml`'s own keys are of the first kind but `egress`, the first of the second kind
([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
A key the contract adds is marked before EHOS accepts it, as `subscribes`, the names of another
application's events it subscribes to, is under [D-41](adr/0041-integration-events-publish-consumes-and-inbox.md),
which also adds `offers.publishes` to the authority form. A test fails while a key of any `ehos.yaml` version is unmarked.

| Key of `needs` | Comes from | In the authority form |
| --- | --- | --- |
| `database` | `ehos.yaml` | no |
| `people` | `ehos.yaml/v3` ([D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)) | no: a people manager agrees to it on its own. A mapping from `ehos.yaml/v9` |
| `secrets` | `ehos.yaml/v4` ([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | no: people set each value per environment |
| `egress` | `ehos.yaml/v5` ([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)) | yes: a host is somewhere the application may send data |
| `mail` | `ehos.yaml/v6` ([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)) | no: someone who holds `ehos.mail.manage` agrees to it per environment |
| `compute` | `ehos.yaml/v7` ([D-143](adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)) | no: its environment's quota bounds it |

## `ehos.manifest/v3`

`ehos.manifest/v2` with one difference: `ehos_yaml` may also be `"ehos.yaml/v3"`, whose `needs`
may hold `people: read` ([D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
Every field, check and rule of v2 holds for v3 as written above, `schema` aside, which is
`"ehos.manifest/v3"`. An `ehos.manifest/v2` naming `ehos.yaml/v3` is refused: a manifest keeps the
meaning it had when EHOS accepted it, and v2 never read `needs.people`. The generator writes v3 for
a file in `ehos.yaml/v3` and v2 for an older one, and EHOS deploys either.

`needs.people` is in the manifest's digest, as every key it keeps, and not in its authority form:
asking to read the people is decided by someone who manages them, not by a release's approval, so a
release that adds it puts no other authority in force (D-76).

## `ehos.manifest/v4`

`ehos.manifest/v3` with one difference: `ehos_yaml` may also be `"ehos.yaml/v4"`, whose
`needs.database` may hold `seed`, the command that seeds the schema in an ephemeral environment
([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
and whose `needs` may hold `secrets`, the secrets the workload is given, by name
([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
Every field, check and rule of v3 holds for v4 as written above, `schema` aside, which is
`"ehos.manifest/v4"`. An `ehos.manifest/v2` or `v3` naming `ehos.yaml/v4` is refused, for the same
reason as above: neither ever read a seed or a secret.

`needs.database.seed` is in the manifest's digest and not in its authority form, as `migrate` is: it
is what the workload runs with, and a deployment carries it only in an ephemeral environment,
never in production, whatever the manifest says. `needs.secrets` is in the digest and not in the
authority form for the same reason: it names what the workload runs with, and grants nothing.

## `ehos.manifest/v5`

`ehos.manifest/v4` with one difference: a role may carry `may_grant`, the other roles of the same
application that a person who holds it may grant through the application
([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).
In an accounting office's application, `office.accountant` with `"may_grant": ["office.client"]`
lets an accountant bring a client's representative in with `office.client`, and with nothing else.

| Field of a role | Required | What it holds |
| --- | --- | --- |
| `may_grant` | no | Names of other roles declared in the same document, none twice. A role that names itself is refused, and so is a name the document does not declare as a role, which keeps out a platform role and another application's. Rules that lead back to a role, `a` naming `b` while `b` names `a`, directly or through others, are refused at each role on the cycle, since a holder would grant their own role through another; a role whose rule only leads into a cycle is not |

Every other field, check and rule of v4 holds for v5 as written above, `schema` aside, which is
`"ehos.manifest/v5"`, and so does `ehos_yaml`, which takes the versions v4 takes. A `may_grant` in
v1 to v4 is refused as a field that version does not have.

A grant rule is part of the authority form, so adding a role to one, or a new role that has one,
changes the authority digest: a deployment or a promotion that does it asks for
`ehos.application.register` as any change of authority does, and its review names it under the
rules that widen ([D-10](ADR.md#d-10)). A person holding the role grants under it through the
application ([grants-api.md](grants-api.md)).

## `ehos.manifest/v6`

`ehos.manifest/v5` with one difference: `ehos_yaml` may also be `"ehos.yaml/v5"`, whose `needs`
may hold `egress`, the hosts outside the installation the workload reaches, each with its port
([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md),
[docs/ehos-yaml.md](ehos-yaml.md)). Every field, check and rule of v5 holds for v6 as written
above, `schema` aside, which is `"ehos.manifest/v6"`. An `ehos.manifest/v2` to `v5` naming
`ehos.yaml/v5` is refused, for the same reason as above: none ever read a host.

`needs.egress` is the first key of `needs` that is part of the authority form: a host is somewhere
the application may send data, so adding, removing or changing one changes the authority digest,
and a deployment or a promotion that does it asks for `ehos.application.register` as any change of
authority does. The review names the hosts added and removed. In the manifest digest the hosts are
sorted by host and port, a set, and each is kept as written; in the authority form each is written
with its port, 443 when the document gives none, so the order of the hosts and a port of 443
written out change neither digest's authority.

## `ehos.manifest/v7`

`ehos.manifest/v6` with one difference: `ehos_yaml` may also be `"ehos.yaml/v6"`, whose `needs`
may hold `mail`, the mail the workload asks to send through EHOS, with its level and the domains
where it receives the answers
([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
[docs/ehos-yaml.md](ehos-yaml.md)). Every field, check and rule of v6 holds for v7 as written
above, `schema` aside, which is `"ehos.manifest/v7"`. An `ehos.manifest/v2` to `v6` naming
`ehos.yaml/v6` is refused, for the same reason as above: none ever read a request for mail.

`needs.mail` is not part of the authority form, as `needs.people` is not: the sending waits for
someone who holds `ehos.mail.manage` to agree, per environment, so asking widens nothing. In the
manifest digest the reply domains are sorted, a set, so their order makes no new version.

## `ehos.manifest/v8`

`ehos.manifest/v7` with one difference: `ehos_yaml` may also be `"ehos.yaml/v7"`, whose `needs`
may hold `compute`, the CPU and memory the workload's containers ask for
([D-143](adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md),
[docs/ehos-yaml.md](ehos-yaml.md)). Every field, check and rule of v7 holds for v8 as written
above, `schema` aside, which is `"ehos.manifest/v8"`. An `ehos.manifest/v2` to `v7` naming
`ehos.yaml/v7` is refused, for the same reason as above: none ever read a request for compute.

`needs.compute` is not part of the authority form: how much a workload asks for is held to its
environment's quota, which an administrator sets, and changing it takes only the right to deploy.
In the manifest digest each value is kept as written, so `1Gi` and `1024Mi` are two versions.

## `ehos.manifest/v9`

`ehos.manifest/v8` with two differences. `ehos_yaml` may also be `"ehos.yaml/v8"`, whose `kind`
says if the workload is an application or a utility service, and whose `needs` may hold
`services`, the utility services the application asks to call
([D-175](adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
[docs/ehos-yaml.md](ehos-yaml.md)). And a manifest whose `kind` is `service` is a utility
service's: it offers nothing. Every other field, check and rule of v8 holds for v9 as written
above, `schema` aside, which is `"ehos.manifest/v9"`. An `ehos.manifest/v2` to `v8` refuses `kind`
as a field it does not have, and refuses `ehos.yaml/v8`.

| Field | Required | What it holds |
| --- | --- | --- |
| `kind` | no | From `ehos.yaml/v8`, at the top level as every key of `ehos.yaml` is: `application`, or `service` for a utility service. A manifest without it is an application's |
| `offers` | for an application | As in v2. A utility service's manifest leaves it out. An `offers` with no capability and no role is the same version |
| `contracts` | no | As in v2. A utility service's manifest names none |

A manifest with no capability or no role is refused, as in every version, unless it says
`kind: service`. A utility service's manifest that offers a capability or a role, or names a
contract, is refused. `needs.services` may not name the manifest's own application, as
`sign_in.applications` may not.

A utility service's manifest is its `ehos.yaml` with two keys changed: `schema`, which is
`ehos.manifest/v9`, and `ehos_yaml`, which keeps the file's version. The console's upload writes
it from the file. `ehosctl` does not write it yet. For `invoice-pdf`, a converter that makes a PDF
from an invoice's XML:

```json
{
  "schema": "ehos.manifest/v9",
  "ehos_yaml": "ehos.yaml/v8",
  "kind": "service",
  "application": "invoice-pdf",
  "serves": [{"name": "http", "port": 8080}],
  "health": {"port": 8081, "ready": "/ready", "live": "/live"}
}
```

`kind` is in the manifest digest as it is written, and not in the authority form. An application's
v9 that writes `kind: application` and one that leaves it out are two versions with one authority.
`needs.services` is in the manifest digest, in the order the document gives, and not in the
authority form: an application calls a utility service only while a service agreement holds, which
a person gives per environment.

The authority form of a utility service's manifest holds `application`, with `capabilities` and
`roles` as empty lists, and `needs.egress` when it names a host. The authority form of
`invoice-pdf` above is `{"application":"invoice-pdf","capabilities":[],"roles":[]}`. No
application has an authority form with no capability, so no application and no utility service
share an authority digest.

## `ehos.manifest/v10`

`ehos.manifest/v9` with two keys more, which the application's contracts give and its `ehos.yaml`
does not: `offers.publishes`, the integration events the application publishes, and
`needs.subscribes`, the integration events of other applications it subscribes to
([D-41](adr/0041-integration-events-publish-consumes-and-inbox.md),
[D-206](adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)).
`ehos_yaml` takes the same versions as in v9. Every other field, check and rule of v9 holds for
v10 as written above, `schema` aside, which is `"ehos.manifest/v10"`. An `ehos.manifest/v1` to
`v9` refuses both keys as fields it does not have. A manifest that names neither can stay a v9.

| Field | Required | What it holds |
| --- | --- | --- |
| `offers.publishes` | no | The integration events the application publishes, each an object below. At most 100, no name twice |
| `needs.subscribes` | no | The integration events of other applications the application subscribes to, each an object below. At most 100, no name twice |

A publication:

| Field | Required | What it holds |
| --- | --- | --- |
| `name` | yes | The versioned name: the application's name, dotted segments of lowercase letters, digits and underscores, and `.v` with a version from 1, such as `clinic.visit_closed.v1`. At most 255 characters |
| `fields` | yes | The fields the event carries, each `{"name", "type"}`. At most 100, no name twice. It may be empty |
| `fields[].name` | yes | Lowercase letters, digits and underscores, starting with a letter. At most 63 characters |
| `fields[].type` | yes | The field's type as the contract declares it, such as `id` or `timestamp`. Printable ASCII characters with no space at either end, at most 255. EHOS compares and shows the type, and does not read it |
| `idempotent_on` | no | The fields that make two deliveries of the event one fact. Each is one of `fields`, once |

A subscription:

| Field | Required | What it holds |
| --- | --- | --- |
| `name` | yes | The versioned name of another application's publication, in the same form as a publication's name. A name of the manifest's own application is refused |
| `consumers` | yes | The application's engine consumers that take the event, each `<contract id>:inbox:<name>`, with a contract id under the application's name. 1 to 20, none twice |

EHOS refuses a published name that does not begin with the application's name and a dot, so the
application `my` cannot publish `my-shop.order_placed.v1`. A utility service's manifest that
publishes or subscribes to an event is refused: a utility service has no contract. An empty
`publishes` or `subscribes` is the version that leaves it out.

For `clinic`, which publishes a visit closed, and `billing`, which subscribes to it, the two keys
are:

```json
{"offers": {"publishes": [
  {"name": "clinic.visit_closed.v1",
   "fields": [{"name": "closed_at", "type": "timestamp"}, {"name": "visit_id", "type": "id"}],
   "idempotent_on": ["visit_id"]}]}}
```

```json
{"needs": {"subscribes": [
  {"name": "clinic.visit_closed.v1", "consumers": ["billing.invoicing:inbox:visit_closed"]}]}}
```

Both keys are authority. The authority form holds each publication whole, and each subscription by
its name alone. A version that adds or removes a publication, adds, removes or retypes a field of
one, changes its `idempotent_on`, or adds or removes a subscription has another authority digest.
A version that changes only the consumers of a subscription keeps it.

## `ehos.manifest/v11`

`ehos.manifest/v10` with one difference: `ehos_yaml` may also be `"ehos.yaml/v9"`, whose
`needs.people` is a mapping, with `list` and `capabilities`
([D-259](adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)).
Every other field, check and rule of v10 holds for v11 as written above, `schema` aside, which is
`"ehos.manifest/v11"`. An earlier manifest that names `ehos.yaml/v9` is refused. A manifest that
carries an older file can keep its version.

`needs.people` stays outside the authority form in its new form too. A version that asks for another
list, or for the check, has another manifest digest and the same authority digest. What EHOS
answers a workload that asks in this form is in the fields of its file
([`ehos.yaml/v9`](ehos-yaml.md#the-fields-of-ehosyamlv9)).

## The digests

EHOS computes both digests of a version itself and never takes one from the document.

The **manifest digest** covers the whole document
([D-38](adr/0038-manifest-schema-and-digest.md), made precise for v2 by D-52):

1. Validate the document.
2. Leave out an optional field that is missing, `null`, an empty list or an empty object, and
   a utility service's `offers` that holds neither a capability nor a role, but for
   `sign_in`, whose presence means the application signs people in: `sign_in: {}` is kept, and
   an empty `sign_in.applications` is left out of it.
3. Sort `capabilities`, `roles` and `contracts` by `name`, and sort the strings in each role's
   `capabilities` and `may_grant` and each capability's `principals`. In v2 the first two are under `offers`, and
   `serves` is sorted by `name` too, `sign_in.applications`, a set, is sorted, and so is
   `needs.egress`, by `host` and then `port`, 443 when it is left out, and in v7
   `needs.mail.reply_domains`, a set, by name. In v10, `offers.publishes` and `needs.subscribes`
   are sorted by `name`, a publication's `fields` by `name`, its `idempotent_on` and a
   subscription's `consumers` as strings. `migrate` is a
   command and its arguments, so its order is kept. Nothing else is sorted, and `ehos.yaml`'s keys
   are otherwise kept as written, with no default filled in.
4. Serialise the result with [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785). v2's only numbers
   are ports, integers from 1024 to 65535, which every implementation writes the same way; `4000.0`
   is written `4000`.
5. The digest is `sha256:` followed by the lowercase hex SHA-256 of those bytes.

The same document in another order or formatting is therefore one version, and any change to a
name, a label, a role's capabilities, a port or a path is a new one.

The **authority digest** covers what the document says about authority, and nothing else (D-52). It
is the digest, taken the same way, of the **authority form**: an object holding `application`,
`capabilities`, each without its `process`, and `roles`, each with its `may_grant` when it has
one, v2's taken out of `offers`, both empty lists for a utility service, and a `needs`
holding the keys of `needs` marked as authority, left out while there are none or they are empty,
each sorted as above: from v6, `egress`, each host as `{"host", "port"}` with its port written
out, and from v10 `subscribes`, the names alone. From v10 it also holds `publishes`, each
publication whole, left out when there is none. `schema`, `engine` and `contracts` are not in it (D-76). It is built the same way from v1 and
v2, so a v1 and a v2 that offer the same have the same authority digest, and a v2 that changes only
`serves`, `health`, `needs.database`, `contracts` or a capability's `process` keeps it.

Each version stores both. Its manifest digest is its identity, cited by deployments and the audit
record, and is never recomputed. Versions stored before v2 were given their authority digest by a
migration that changed no manifest digest, and every stored version was given it again under D-76's
form by another; a deployment keeps the authority digest it recorded.

## Examples

The v1 manifest of `office`, an accounting office's application, written by hand. Its
labels are the commands' own, in the language of the process owner. EHOS's tests read this block
and validate it.

```json
{
  "schema": "ehos.manifest/v1",
  "application": "office",
  "capabilities": [
    {
      "name": "office.open_month",
      "command": "open_month",
      "label": "Otwarcie miesiąca księgowego",
      "process": "accounting_month",
      "principals": ["human"]
    },
    {
      "name": "office.retrigger_verification",
      "command": "retrigger_verification",
      "label": "Ponowienie weryfikacji rejestrowej",
      "process": "accounting_month",
      "principals": ["human"]
    }
  ],
  "roles": [
    {
      "name": "office.accountant",
      "label": "Księgowa",
      "capabilities": ["office.open_month", "office.retrigger_verification"]
    }
  ]
}
```

Its digest is `sha256:a8ce33a9d0a6ff5cb6689822ab233a75de16b53c1f9ec0ec714b00481ffec7c1`.

The v2 manifest of `ledger`, the first client application, written by hand. Its offers are those of the v1 manifest, `test/support/fixtures/manifests/ledger.json`, and the rest is its `ehos.yaml`. EHOS's
tests read this block too, and it is `test/support/fixtures/manifests/ledger.v2.json`.

```json
{
  "schema": "ehos.manifest/v2",
  "ehos_yaml": "ehos.yaml/v1",
  "application": "ledger",
  "offers": {
    "capabilities": [
      {
        "name": "ledger.flag_entry",
        "command": "flag_entry",
        "label": "Flag an entry",
        "process": "entries",
        "principals": ["human"]
      },
      {
        "name": "ledger.record_entry",
        "command": "record_entry",
        "label": "Record an entry",
        "process": "entries",
        "principals": ["human"]
      }
    ],
    "roles": [
      {
        "name": "ledger.auditor",
        "label": "Auditor",
        "capabilities": ["ledger.flag_entry"]
      },
      {
        "name": "ledger.clerk",
        "label": "Clerk",
        "capabilities": ["ledger.record_entry"]
      }
    ]
  },
  "needs": {
    "database": {
      "engine": "postgres",
      "version": ">= 16",
      "migrate": ["/app/bin/migrate"]
    }
  },
  "serves": [{"name": "web", "port": 4000, "public": true}],
  "health": {"port": 4001, "ready": "/health/ready", "live": "/health/live"}
}
```

Its digest is `sha256:491afd0d1fdae7faa8e8c1bd8f88e58f12a3cb2fbf0c2bb9334d75d2d0cb9629`, and its
authority digest is `sha256:a9458b8cb83a4b2e2a89bba8027290639fa8a9965771b51829d32e57375054dc`, the
same as the v1 manifest that offers the same.
