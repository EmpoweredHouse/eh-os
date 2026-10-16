# The deployment identity API

An application's CI deploys its candidates to its ephemeral environments with no stored secret.
Its administrator trusts a GitHub repository once. A job there then exchanges the token GitHub
Actions gives it for a ten-minute credential that reaches only that application's ephemeral
environments, on behalf of the person whose GitHub account started the run
([D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)).
These calls set, list and remove the trusts, through the same functions as the application's
console page, with the same capabilities and the same audit record. `ehosctl trust` is built on
them ([EmpoweredHouse/ehos-tools#247](https://github.com/EmpoweredHouse/ehos-tools/issues/247)).
Set by Stage 8's step 5 ([#530](https://github.com/EmpoweredHouse/eh-os/issues/530)); the
exchange itself comes in a later part of it.

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal. A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md) and the page's own sentence.

## A trust

A trust names:

- **the repository** by GitHub's two ids, `repository_owner_id` and `repository_id`, with
  `repository` (`owner/name`) kept for display. A rename, a transfer, or a repository deleted and
  made again under the same name does not keep the ids, so it is a stranger to the trust. EHOS
  makes no call to GitHub; `gh api repos/OWNER/NAME --jq '.owner.id, .id'` prints the ids;
- **`refs`**, one to twenty refs it accepts, each exact (`refs/heads/main`) or with `*` for one
  whole path segment (`refs/heads/release/*`, `refs/pull/*/merge`). The segment after `refs/` is
  always named (`heads`, `tags`, `pull`), so the warnings below see what a trust accepts;
- **`environments`**, at most twenty GitHub environments, each named once whatever its case, as
  GitHub compares them. When there are any, a token must also name one of them. GitHub makes an environment a workflow names if none exists, with no protection
  rules, so an environment only narrows the refs;
- **`ref_protected`**, `true` to accept only a ref GitHub reports protected;
- **`workflow`**, optionally the one workflow it accepts, as `.github/workflows/<file>.yml`. It
  narrows only on a protected ref: on another, anyone who can push can change the file.

A trust is never edited: a change is a removal and a new trust. It is never deleted either: a
removed trust keeps its row, which the audit record names, and its repository may be trusted again.
One trust in force per application and repository, and at most 50 in force per application.

An answer carries `warnings`:

- `pull_requests`, when it accepts `refs/pull/…`: the repository's "Send write tokens to workflows
  from fork pull requests" must stay off, since with it on a fork's pull request gets a token whose
  claims do not say it is a fork's;
- `tags`, when it accepts `refs/tags/…` without `ref_protected`: anyone who can write to the
  repository can push a tag no ruleset protects.

## Who may do what

| Call | Needs |
| --- | --- |
| Setting and removing a trust | `ehos.role_binding.manage` and `ehos.application.deploy`, both on the application |
| Listing | either of them on the application |

`ehos.administrator` and `ehos.application_administrator` hold both; the platform's operator holds
only the second. A trust grants no capability, since each exchange checks the person a run acts
for. It decides which code acts for everyone who pushes to the repository, which is why setting it
needs what binding a role needs. Setting and removing are recorded as `deployment_identity.trust`
and `deployment_identity.untrust`, allowed or refused, with what the trust accepts; a refused list
is recorded as `deployment_identity.read`. An application that does not exist is told only to
someone who holds either capability somewhere; anyone else is answered 403.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/deployment-trusts` | 200 `{"application", "trusts": [trust]}`, those in force, newest first; with `?removed=true`, then the 100 newest removed ones |
| `POST /api/v1/applications/:name/deployment-trusts` with `{"repository", "repository_owner_id", "repository_id", "refs", "environments", "ref_protected", "workflow"}` | 201 `{"trust": trust}`. 422 `invalid` with `fields` for a field that does not fit, `repository_id` among them when the repository is already trusted for the application. 409 `too_many_trusts` when the application already has 50 in force |
| `DELETE /api/v1/applications/:name/deployment-trusts/:id` | 200 `{"trust": trust}`, with `removed_at` and `removed_by_id` set. 404 `not_found` for a trust not in force |

A trust is `{"id", "repository", "repository_owner_id", "repository_id", "refs", "environments",
"ref_protected", "workflow", "warnings", "created_by_id", "created_at", "removed_by_id",
"removed_at"}`. Its `id` is its deployment identity's principal, which the audit record names when
it acts.
