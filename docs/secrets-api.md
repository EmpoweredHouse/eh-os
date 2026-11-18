# The secrets API

An application names the credentials it needs, such as a mail server's password or a payment
provider's key, and EHOS gives each workload the value set for its environment. EHOS keeps the
values in OpenBao, in the installation, and nobody reads one back, an administrator included
([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md),
[FM-24](TESTING.md#environments-and-promotion)). These calls set, list and delete them, through the
same functions as the application's page in the console, with the same capabilities and the same
audit record. `ehosctl secrets list | set | rotate | delete` calls them, from `ehosctl` 0.44.0
(`ehosctl secret` from 0.17.0, [EmpoweredHouse/ehos-tools#245](https://github.com/EmpoweredHouse/ehos-tools/issues/245)):
`set` and `rotate` read a value from a file or a pipe, never from an argument or a terminal. Set
by Stage 8's step 3 ([#503](https://github.com/EmpoweredHouse/eh-os/issues/503)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal. A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md) and the page's own sentence.

A secret is an application's, named by a lowercase word of at most 63 letters, digits and
underscores, starting with a letter. A name that, in upper case, is a variable EHOS gives every
workload, or one the runtime reads or sets in every container, is refused: `ehos_*`, `database_*`,
`phx_*`, `otel_*`, `secret_key_base`; `pg*` (libpq's); `release_*`, `erl_*`, `elixir_*` (the
release's and the BEAM's); `ld_*`, `lc_*`, `path`, `home`, `hostname`, `lang`, `shell`, `user`,
`tmpdir` (the C library's and the shell's); and `kubernetes_*`. It applies in one of two places:

- `/api/v1/applications/:name/environments/:environment/secrets`, in that environment;
- `/api/v1/applications/:name/templates/:template/secrets`, as the template's default for the
  application, which an ephemeral environment made from the template gets when it has no value of
  its own. Production has no template, so it only ever gets its own
  ([FM-23](TESTING.md#environments-and-promotion)).

## Who may do what

| Call | Needs |
| --- | --- |
| Setting and deleting a secret in an environment | `ehos.secret.manage` on the application in that environment, or on the application ([D-103](adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)) |
| Setting and deleting a template's default | `ehos.secret.manage` on the application |
| Listing | `ehos.secret.manage` or `ehos.application.deploy` there |

`ehos.administrator` and `ehos.application_administrator` hold `ehos.secret.manage`; the platform's
operator does not. Setting and deleting are recorded as `secret.set` and `secret.delete`, allowed or
refused, with the secret's name and version and never its value; a refused list is recorded as
`secret.read`. A name that names nothing is told only to someone who could manage or list what
would contain it; anyone else is answered 403.

## The calls

| Call | Answer |
| --- | --- |
| `GET …/secrets` | 200 `{"application", "secrets": [{"name", "version", "updated_at", "versions": [{"version", "set_by", "set_at"}]}]}`, newest change first, each with its ten newest versions, `Cache-Control: no-store`. `set_by` is a person's email or an agent's name. Never a value |
| `PUT …/secrets/:secret` with `{"value": "…"}` | 200 `{"secret": {"name", "version"}, "rotated": [deployment ids]}`: a new version, the first if there was none. A value is UTF-8 text of 1 to 65 536 bytes. OpenBao keeps a secret's last 1000 versions. `rotated` names the deployments the setting moved to the new version, below |
| `DELETE …/secrets/:secret` | 200 `{"secret": {"name", "version"}}`: the secret is gone, and its versions are deleted in OpenBao once the decision has committed; one OpenBao did not take is deleted on a later pass |

A value goes in the body alone. One in the address, which a proxy or a log may keep, is refused
`value_in_query`, and nothing is set. Each setting is a new version, and the earlier ones stay in
OpenBao, so a deployment pinned to one keeps it
([FM-25](TESTING.md#environments-and-promotion)).

## How a workload is given them

An application declares the secrets its workload needs, by name, in `ehos.yaml/v4`'s
`needs.secrets` ([ehos-yaml.md](ehos-yaml.md)), each with a `version` to pin, or without one for
the newest. A deployment resolves each name where it is deployed: the environment's value, then, in
an ephemeral environment, its template's default. It is refused, `secret_unresolved`, naming the
secrets, while one has neither, or its pinned version is no longer kept; its preview says so first.
It is also refused, `secrets_unavailable`, while OpenBao does not answer
([FM-29](TESTING.md#environments-and-promotion)). The deployment carries each secret's path and
version, never its value.

The operator reads those versions from OpenBao with a role of its own, writes them into one
immutable Secret in the environment's namespace, and gives the workload's serving container each
as an environment variable named after it in upper case: `smtp_password` becomes `SMTP_PASSWORD`.
Its migration and seed are given none, so a configuration they load at boot must not require one
(#576). A running workload keeps the Secret it started with while
OpenBao is down, and restarts with it. Once a rollout is done, the Secrets it no longer names go.

Setting a secret moves each deployment in force whose secrets now resolve otherwise: one given it
without a pin, or one given its template's default when the environment's own value is first set.
Each is a deployment of its own, with the same image and manifest and its secrets resolved again,
recorded as `deployment.rotate`, and its workload rolls; `rotated` names them. A setting moves
the deployments where it was made: the environment's, or those of the ephemeral environments made
from the template. A deployment that pinned a version keeps it. What a setting did not move,
because its process stopped first, the governance plane moves on its next pass, as its own
decision. A rotation that failed, such as one whose workload cannot start with the new value, is
not rolled out again until the secret is set again or the application is deployed.

## Refusals

| Status | Code | When |
| --- | --- | --- |
| 400 | `value_in_query` | A value in the address |
| 403 | `forbidden` | The caller lacks the capability above |
| 404 | `not_found` | No application, environment, template or secret by that name, or an ephemeral environment of another application, which holds nothing of this one (D-98, #654) |
| 409 | `in_use` | Deleting a secret a deployment that may be in force resolves to; `deployments` names them |
| 422 | `invalid` | A name or a value that breaks the rules above; `fields` names which |
| 503 | `secrets_unavailable` | Setting a value while OpenBao does not answer: nothing was set ([FM-29](TESTING.md#environments-and-promotion)). A deletion is not refused for it: its values are deleted in OpenBao once it answers |
