---
status: accepted
date: 2026-10-15
decision-makers: [Emil]
consulted: [lib/ehos/operator/workload.ex; lib/ehos/cluster/secret_store.ex; the two reviews of #503's part 2]
---

# D-104 · A compromised governance plane reaches a secret's value by deploying a workload that is given it, as it reaches a workload's database; no interface of EHOS returns a value

*Amended by [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-shows-what-it-did-d-55-d-90-d-99-and-d-104-are-corrected.md) (proposed, 17 October 2026):* a compromised governance plane needs no image of its own to reach values, OpenBao's audit and the versions are not the mitigations this record counts, and `ehosctl` has no secret command yet.

Amends [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md):
its driver 4, its first consequence, and its consequence about a compromised console.

## Context and problem statement

D-99 says the governance plane "cannot read" a secret's value (its driver 4, and its first
consequence), and that a compromised console "could overwrite or delete a value, never read one".
Once workloads are given their secrets (#503, part 2, PR #512), that holds for EHOS's interfaces
but not for the governance plane as a whole (#508):

- the governance plane writes the whole `EhosDeployment` spec: the application, the environment,
  the image, and each secret's path and version;
- the operator checks a path only against the application and environment the same spec names
  (`Ehos.Cluster.SecretStore.own_path?/4`), and everything it could compare them with is also
  written by the governance plane;
- so a governance plane under an attacker's control can deploy an image of its own as application
  B in environment E, and that pod is given B's values in E.

The same is already true of B's database: the pod is given B's `DATABASE_URL`
([D-56](0056-what-a-workload-is-given-at-start.md)). The two reviews of #503's part 2 found the
gap; nothing in the code promised more than this.

## Decision drivers

- A record says what the code keeps, so a reader weighing EHOS's threat model is not told the
  governance plane is contained where it is not.
- What D-99 does keep stays stated, and tested: no value in EHOS's database, objects, logs or
  audit record; no interface returns one; the governance plane's own role cannot read OpenBao.

## Considered options

1. **Say what holds**: correct D-99's driver 4 and its consequence; containing a compromised
   governance plane is left to a later record.
2. **Contain it now**: the operator gives secrets only to images signed with a key the governance
   plane does not hold, verified by the operator or an admission policy.

## Decision outcome

Chosen option: **"Say what holds"**, because the record is wrong today whatever is built next, and
containing the governance plane is a decision of its own, with a key, a CI step and a policy, that
an installation may not need. It is a follow-up (#513).

What D-99 guarantees is restated as:

- **No interface of EHOS returns a value**: the console and the API, an administrator included, and
  so `ehosctl`, which is built on the API ([FM-24](../TESTING.md#environments-and-promotion)).
  EHOS's database, objects, logs and audit record hold none (D-99's driver 1, unchanged). This
  holds of what EHOS keeps and returns: a workload that writes a value to its own logs puts it
  where whoever may read those logs reads it, as any line it writes.
- **The governance plane's own role cannot read OpenBao**: its policy writes and deletes only
  (unchanged).
- **A compromised governance plane is not contained for values.** It reaches them by deploying a
  workload that is given them, as it reaches a workload's database, and reads them back through
  that workload's logs, which it queries, or anything else the workload sends. It reaches more
  without deploying anything: it holds the keys that sign every credential
  ([D-33](0033-credential-format-and-keys.md)), so it can speak to any application as any person.

D-99's driver 4 reads, as amended: *"The part facing the world reads no value, and no interface
returns one; the part that reads opens no port."*

D-99's first consequence reads, as amended: *"Good, because no value is in EHOS's database, an
EHOS object or a log, and the governance plane, which faces the world, has no role that reads one
and no interface that returns one (drivers 1 and 4)."*

D-99's consequence about a compromised console reads, as amended: *"Bad, because a compromised
governance plane can overwrite or delete a value, and can deploy a workload that is given one: it
reaches values as it reaches a workload's database (D-104). Mitigated by OpenBao's audit, which
names each path the operator reads and which the governance plane cannot write, and by the
versions: an overwritten value is a new version, the previous one still there. EHOS's own record of
each deployment and setting is written by the governance plane, so it shows what a governance plane
that is not compromised did, and nothing about one that is."* The rest of that consequence stays.

### Consequences

- Good, because the records say what the code keeps.
- Bad, because nothing changes in what an attacker holding the governance plane can do; it is only
  said. Containing it waits for #513.
- Neutral: FM-24 is unchanged. It is about reading a value back through the console, the CLI or
  the API, which no interface does.

### Confirmation

- FM-24: no route or page returns a value, shown by `test/ehos/secrets_test.exs`,
  `test/ehos_web/controllers/secret_controller_test.exs` and
  `test/ehos_web/live/application_secrets_live_test.exs`; `ehosctl secret` is built on those routes
  ([EmpoweredHouse/ehos-tools#245](https://github.com/EmpoweredHouse/ehos-tools/issues/245)).
- The governance plane's role is refused reading OpenBao: `test/cluster/secret_store_test.exs`.
- The operator reads only the deployment's own application's values, in its environment or as a
  default of any template: `test/ehos/operator/deployment_controller_test.exs`, "are only the
  application's own values, in its environment or a template". That an ephemeral environment gets
  only its own template's defaults, and production none
  ([FM-23](../TESTING.md#environments-and-promotion)), the governance plane enforces, not the
  operator (#509).

## Pros and cons of the options

### Say what holds

- Good, because it costs nothing to run, and corrects a statement a reader would rely on.
- Bad, because a compromised governance plane still reaches every value.

### Contain it now

- Good, because a governance plane without the signing key could not get an image of its own
  given a value.
- Bad, because it needs a signing key kept outside the governance plane, a signing step in every
  application's CI, and a verifier in the cluster, none of which exists yet; it is a stage's work,
  and an installation run by one person may not want it.

## More information

Decided under #508, by the user, on 15 October 2026: this correction now, and signed images as a
possible later record. Found by the reviews recorded on #503.

Revisit when #513 is taken up, or when the governance plane's compromise is put in scope of a
requirement.
