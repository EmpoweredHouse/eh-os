# The application manifest, `ehos.manifest/v1`

An application tells EHOS what it offers in an application manifest: its capabilities, which are
its declared commands, and the roles made of them ([D-32](adr/0032-application-manifest.md)).
People are given roles, never capabilities one by one ([D-31](adr/0031-roles-and-the-union-credential.md)).
This page is the schema a generator writes against, and what EHOS checks. The rules for the
digest are in [D-38](adr/0038-manifest-schema-and-digest.md).

`ehos-contract` is meant to generate the manifest from an application's contracts at build. Until
it does, a manifest written by hand against this page is equally valid: EHOS validates the
document, not who wrote it.

## Submitting one

In Stage 4 a manifest is uploaded in the console, at **Applications**, or sent to EHOS's API.
Either needs `ehos.application.register`: at the whole platform for an application EHOS does not
know yet, which the submission creates, and for the application when it exists. A document whose
digest the application already has creates nothing.

The API takes the document as the body of `POST /api/applications/manifests`, with a credential for
the audience `ehos` from the console's **Credentials** page
([D-33](adr/0033-credential-format-and-keys.md)):

```bash
curl --fail-with-body -H "Authorization: Bearer $EHOS_CREDENTIAL" \
  -H "Content-Type: application/json" --data-binary @manifest.json \
  https://ehos.example.com/api/applications/manifests
```

| Status | Body | When |
| --- | --- | --- |
| 201 | `application`, `version`, `digest`, `outcome: "created"` | A new version was recorded |
| 200 | The same, with `outcome: "known"` | The application already has a version with this digest |
| 401 | `errors.detail`, and a `WWW-Authenticate` challenge | No credential, or one that is expired, signed by another key, or for another audience |
| 403 | `errors.detail` | The caller does not hold `ehos.application.register` where it is needed, or holds it neither at the whole platform nor at an application, whatever the document is ([D-50](adr/0050-a-submission-is-refused-before-its-document-is-read.md)) |
| 413 | `errors.detail` | The body is larger than 1 MiB |
| 422 | `errors.detail`, and `errors.reasons`, each naming a field and at most 256 Unicode code points long: the first 50 in sorted order, then, if there are more, a line counting them | The document is refused |

Every submission that reaches a decision is in the audit record, refused or not.

A version is kept forever, and is in force in no environment until someone with
`ehos.application.register` in that environment activates it. The console shows first what the
activation changes: capabilities and roles added and removed, and roles whose capabilities grew.
A role that grew gives everyone bound to it more than they had.

## The document

A JSON object of at most 1 MiB. Every field below is the whole list: any other field, at any level,
is refused, and the refusal names it.

| Field | Required | What it holds |
| --- | --- | --- |
| `schema` | yes | `"ehos.manifest/v1"` |
| `application` | yes | The application's name and namespace: a DNS label that starts with a letter, at most 63 characters. `ehos` is the platform's own and is refused |
| `capabilities` | yes | At least one capability, below |
| `roles` | yes | At least one role, below |
| `engine` | no | The generator that wrote the document: `name` and `version`, both strings |
| `contracts` | no | The contracts it was generated from: each with `name`, `version` and `digest`, all strings, names unique |

A **capability**:

| Field | Required | What it holds |
| --- | --- | --- |
| `name` | yes | `<application>.<command>`: the namespace, a dot, and `command`, so at most 127 characters |
| `command` | yes | The declared command: lowercase letters, digits and underscores, starting with a letter, at most 63 characters |
| `label` | yes | What a person reads before binding a role that holds it |
| `process` | no | The process the command belongs to |
| `principals` | yes | The kinds of principal that may issue it, at least one, each a lowercase identifier of at most 63 characters, none twice |

A **role**:

| Field | Required | What it holds |
| --- | --- | --- |
| `name` | yes | `<application>.<name>`. The part after the dot is lowercase letters, digits and underscores, starts with a letter, and is at most 63 characters on its own ([D-48](adr/0048-manifest-names-are-at-most-63-characters.md)) |
| `label` | yes | What a person reads when they bind it |
| `capabilities` | yes | At least one name of a capability declared in the same document, none twice |

No two capabilities, roles or contracts share a name.

## The digest

EHOS computes a version's digest itself and never takes one from the document
([D-38](adr/0038-manifest-schema-and-digest.md)):

1. Validate the document.
2. Leave out an optional field that is missing, `null` or an empty list.
3. Sort `capabilities`, `roles` and `contracts` by `name`, and sort the strings in each role's
   `capabilities` and each capability's `principals`.
4. Serialise the result with [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785).
5. The digest is `sha256:` followed by the lowercase hex SHA-256 of those bytes.

The same authority in another order or formatting is therefore one version, and any change to a
name, a label or a role's capabilities is a new one.

## Example

The manifest of `taxvision`, the application in `ehos-contract`'s sandbox, written by hand. Its
labels are the commands' own, in the language of the process owner. EHOS's tests read this block
and validate it.

```json
{
  "schema": "ehos.manifest/v1",
  "application": "taxvision",
  "capabilities": [
    {
      "name": "taxvision.open_month",
      "command": "open_month",
      "label": "Otwarcie miesiąca księgowego",
      "process": "accounting_month",
      "principals": ["human"]
    },
    {
      "name": "taxvision.retrigger_verification",
      "command": "retrigger_verification",
      "label": "Ponowienie weryfikacji rejestrowej",
      "process": "accounting_month",
      "principals": ["human"]
    }
  ],
  "roles": [
    {
      "name": "taxvision.accountant",
      "label": "Księgowa",
      "capabilities": ["taxvision.open_month", "taxvision.retrigger_verification"]
    }
  ]
}
```

Its digest is `sha256:44724a0ab510fd27cfea9a20386ab729e9fb0c0733feb53bacdd93c66460af38`.
