# The deployments API

A deployment is decided at once, and becomes `active` only once the operator has realised it in the
cluster, or `failed` with why. In production it is decided only from an approved promotion
([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [promotions-api.md](promotions-api.md)).
This call reads what an application's page shows of an environment, the deployment in force and
those before it, through the same function, with the same check, so that a terminal can tell
whether a deployment became active. `ehosctl deploy` is to follow its deployment through it
([EmpoweredHouse/ehos-tools#150](https://github.com/EmpoweredHouse/ehos-tools/issues/150)). Deploying is `POST /api/v1/deployments` ([manifest.md](manifest.md#deploying-with-one)).
Added for Stage 6's step 2 ([#413](https://github.com/EmpoweredHouse/eh-os/issues/413)).

## Calling it

The call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)). At most
600 calls a minute reach it from one principal, counted with the environments' and the versions'.
A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md). An application and an environment are named by their names.

## Who may read it

It needs `ehos.application.deploy` or `ehos.application.register` for the application in that
environment, as the page's tab does. A caller who holds neither is refused, 403 `forbidden`, and
recorded as `deployment.read`; an allowed read is not recorded. The console never refuses it: the
application's page offers only the environments where the person may read it.

A name that is no environment's not removed is answered 404 `not_found` to someone who holds one
of the two for the whole application, and so could read it in any environment, as a version's
review tells it; a name that is no application's, to someone who holds one of them at the whole
platform. Anyone else is refused 403 as for names that exist, and the record keeps the names they
gave.

## The call

`GET /api/v1/applications/:name/environments/:environment/deployments[?limit=N]` answers 200:

```json
{"application": "ledger", "environment": "production",
 "in_force": {"kind": "deployment", "id": "…", "state": "active",
              "image": "ghcr.io/example/ledger@sha256:…", "manifest_digest": "sha256:…",
              "source": {"kind": "github_run", "repository": "example/ledger",
                         "ref": "refs/pull/42/merge", "commit": "…", "event": "pull_request",
                         "run_id": 18512345678, "run_attempt": 1},
              "build": "…", "failure": null, "promotion": "…", "next": null,
              "ei_export": {"state": "exported", "reasons": []},
              "domain_feed": {"outcome": "item", "item": "production/ledger/…", "reason": null},
              "by": "ada@example.com", "at": "2026-10-12T09:14:03.120000Z"},
 "addresses": ["https://ledger.production.ehos.example.com"],
 "services_hosts": [{"service": "invoice-pdf", "hosts": ["api.office.example.org:443"]}],
 "before": [
   {"kind": "deployment", "id": "…", "state": "superseded", "image": "…",
    "manifest_digest": "sha256:…", "failure": null, "promotion": "…",
    "ei_export": {"state": "none", "reasons": []},
    "next": {"id": "…", "state": "active", "at": "…", "changed": ["secrets"],
             "secrets": ["ledger-api-key"]},
    "by": "ada@example.com", "at": "…"},
   {"kind": "refused", "id": "…", "image": "…", "digest": "sha256:…", "by": "ada@example.com",
    "why": "ledger used a database in production, which stays bound", "at": "…"}]}
```

- `in_force` is the latest deployment the cluster has or is being given, or null when nothing of the
  application is deployed there; `addresses` are its public entries', empty when it serves nothing
  public.
- If an entry has a mapped domain, `addresses` gives the canonical address of the entry, then the
  mapped domain when its certificate is ready. When the mapping is switched and the canonical
  address of the entry does not serve, `addresses` gives the mapped domain alone. If the DNS of the domain no longer leads to the
  installation, `addresses` leaves the domain out.
- `services_hosts` lists each utility service that the deployment in force asks to call and whose
  version in force there names hosts outside the installation, with those hosts. What the
  application sends such a service can reach them.
- `before` holds the other deployments and the deployments refused, newest first, at most `limit`
  of each: a whole number from 1 to 50, and 50 when it is not given. A terminal that waits for one
  deployment asks for few. A refusal is listed once the decision knew the application, which is once the manifest named
  it.
- A deployment's `state` is `pending`, `activating`, `active`, `failed`, `superseded` or
  `withdrawn`, when its ephemeral environment was taken down ([D-100](adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)),
  and `failure`, null otherwise, says why one failed; `ehosctl deploy` waits for one of the last
  four.
- A deployment's `source` says where it came from, or is null
  ([D-129](adr/0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md)). Its `kind`, which only EHOS sets, says who vouches for it:
  `github_run`, the run whose exchange issued the pipeline's credential, with the repository, ref,
  commit, event, run and attempt GitHub's token named (for a pull request, its merge ref and
  test-merge commit); or `stated`, the `commit` and `ref` the person who deployed it gave, in their
  form, never checked, with `stated_by`, that person, kept when a promotion carries it to
  production. It says which run deployed the image, not what it was built from, and nothing
  is decided on it.
- A deployment's `build` is the build it was made from, or null for one made from files
  ([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md), [manifest.md](manifest.md#deploying-a-build));
  a promotion and a rotation keep it.
- A deployment's `ei_export` says if it lets out views to a
  [recipient](architecture/glossary.md) outside the installation, as `ei_export` of its build does
  ([builds-api.md](builds-api.md#reading-builds)). `state` is one of these:
  - `exported`: EHOS keeps its export document. Its views leave while it is in force in a
    production environment;
  - `paused`: EHOS refused its export document, and `reasons` says why. While it is in force in a
    production environment, no view and no business description leaves from there;
  - `none`: it brought no export document.
- A deployment's `domain_feed` says what the [domain feed](architecture/glossary.md) has of it, for a
  recipient outside the installation. It is null when the deployment was never active in a
  production environment, or stopped being current before EHOS had the domain feed. Else `outcome`
  is one of these:
  - `item`: EHOS wrote an item, and `item` is its name;
  - `no_change`: the deployment changed nothing in the business description;
  - `no_documents`: the deployment has no graph document of a domain;
  - `pending`: EHOS did not write it yet. If an attempt failed, `reason` says why;
  - `failed`: EHOS does not try again. `reason` says why: `timeout`, `memory`, `too_large` or
    `error`.
- A deployment's `promotion` is the promotion that brought it to production
  ([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)), or null; in production, `in_force` made by a rotation of its secrets
  names the promotion of its image and manifest. A deployment in `before` names in `next` the deployment
  decided next in the environment, or for a `superseded` one the deployment that took its place,
  the first after it that neither failed nor was withdrawn; null for the newest listed. It gives
  its `id`, `state` and `at`, and what it `changed` against this one, `image`, `manifest` and
  `secrets`, with the `secrets` whose version changed, named only to a caller who may list the
  environment's secrets and empty for anyone else, as setting a secret's value rolls them ([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)). An empty
  `changed` is the same image, manifest and secrets deployed again. `in_force`'s is null.
- A refusal's `id` is its row in the audit record, `digest` the manifest's, and `why` the sentence
  the page says.
- `by` is whoever decided the deployment or asked for it, as the page names them, or null when EHOS
  cannot name them; `at` is when, in ISO 8601 and UTC.

| Status | `error` | When |
| --- | --- | --- |
| 200 | | The application's deployments there |
| 401 | As for any call ([terminal-api.md](terminal-api.md#calling-it)) | No credential, or one EHOS does not accept |
| 403 | `forbidden` | The caller holds neither capability for the application there, or a name is none and they could not tell |
| 404 | `not_found` | No environment not removed has that name, for someone who could read the application in any; or no application, for someone who could read every one |
| 422 | `invalid` | `limit` is not a whole number from 1 to 50 |
| 429 | `too_many_calls` | More than 600 calls in a minute |
