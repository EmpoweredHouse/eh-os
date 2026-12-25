---
status: accepted
date: 2026-10-17
decision-makers: [Emil]
consulted: [the architecture track's reviews on #558, #568, #573 and #581; deploy/charts/ehos/templates/_openbao_config.tpl; deploy/charts/ehos/templates/telemetry-store.yaml; lib/ehos/operator/workload.ex; deploy/tofu/cloud-init/k3s.yaml.tftpl; deploy/k3d/ehos.yaml]
---

# D-115 · A compromised governance plane reaches every application, and nothing EHOS keeps can be relied on to show what it did; D-55, D-90, D-99 and D-104 are corrected to say so

*Amended by [D-118](0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md) (accepted, 19 October
2026):* a deployment's migrations are no longer given the secrets it names; the rest of what this
record says a compromised governance plane reaches stands, since it still chooses what the serving
container is given.

*Amended by [D-264](0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md) (accepted, 25 December 2026):* an installation keeps the cluster's audit log,
an older server once its administrator turns it on, which shows the writes a compromised governance plane makes past EHOS's own record.

Amends [D-55](0055-operator-realises-environments-and-deployments.md),
[D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md),
[D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
and [D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md).
Decides nothing new about what EHOS does: it corrects what four accepted records say a compromised
governance plane can do, and what would show it.

## Context and problem statement

The architecture documentation track checked every claim of its pages against the code, and each of
its steps found the governance plane reaching further than the records said
([the governance plane's trust boundary](../architecture/cross-cutting/governance-plane-trust.md)).
The pages now say what holds. Four accepted records still say more:

- **D-55** says writes a compromised governance plane makes to EHOS's objects bypass EHOS's record
  and "only the cluster's audit log would show them", and that "what they can cause is still bounded
  by the operator's confinement". No installation keeps the cluster's audit log
  ([#561](https://github.com/EmpoweredHouse/eh-os/issues/561)). The operator's confinement bounds
  which images run, with what privileges and, once a new pod's rules are in place, where on the
  network. It does not bound which
  application or environment a workload is deployed as, production included, since the operator
  checks no promotion; nor which commands its migrations run, nor how many workloads it makes.
- **D-90** says, in its first driver and a consequence, that a compromised console "can at worst
  write a wrong desired state, which is recorded". What it writes reaches every application's
  secrets and data through the operator (D-104), its writes to the cluster are recorded nowhere
  (#561), and it can add rows to EHOS's own record under any person's name
  ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)).
- **D-99 as amended by D-104, and D-104** count two mitigations that do not hold as written:
  - **OpenBao's audit**, "which the governance plane cannot write". Its lines go to the log store,
    which takes writes from anyone holding its one password, and the governance plane holds it. So
    it can add lines there, and, by writing enough, push the oldest out, since the store drops its
    oldest days when its disk fills ([#560](https://github.com/EmpoweredHouse/eh-os/issues/560)).
  - **The versions**: "an overwritten value is a new version, the previous one still there". That
    holds until a secret passes a thousand versions, which drops the oldest, or until it is deleted: the
    governance plane's OpenBao policy may delete a secret's metadata, which removes every version
    (`_openbao_config.tpl`).
- **D-104** says a compromised governance plane reaches values "by deploying a workload that is given
  them". It needs no image of its own to do so:
  - the images an environment allows always include EHOS's own;
  - the commands a deployment's migrations run are fields of the object it writes;
  - those migrations run as the schema's owner, given every secret the deployment names from that
    application's own paths
    ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513),
    [#576](https://github.com/EmpoweredHouse/eh-os/issues/576)).

  Its Confirmation says "`ehosctl secret` is built on those routes"; `ehosctl` has no secret command
  yet ([EmpoweredHouse/ehos-tools#245](https://github.com/EmpoweredHouse/ehos-tools/issues/245)).

A reader weighing whether to trust EHOS reads the records for what it promises. Where a record
promises a trace or a bound that does not exist, the reader is misled about exactly the case these
records are about.

## Decision drivers

1. **A record says what the code keeps**, as D-104 did for D-99, so a reader is not told the
   governance plane is contained, or leaves a trace, where it is not and does not.
2. **What still holds stays stated**, with what shows it: no interface returns a value; through the
   cluster's API and OpenBao, the governance plane reads no secret but those given to its own pods,
   starts no pod itself and changes no admission policy; the operator cannot read the key that signs
   credentials.
3. **One place to read the correction**, linked from each record it changes.

## Considered options

1. **One record amending the four**, each of them pointing to it under its title.
2. **A dated note in each record**, under its "More information".
3. **A new record superseding each of the four**, restating each decision with its claims corrected.

## Decision outcome

Chosen option: **"One record amending the four"**, because the four make the same mistake about the
same component, and one record puts what they got wrong in one place. The whole reach, with what
still holds it back, is on
[the governance plane's trust boundary](../architecture/cross-cutting/governance-plane-trust.md);
this record corrects the records. The decisions
the four took still stand, which rules out superseding them (option 3). Dated notes would put four
partial corrections in four places (option 2).

The four records read, as amended:

- **D-55**, its consequence about a compromised governance plane: *"Bad, because a compromised
  governance plane can still write any EHOS object directly to the API, and such writes bypass
  EHOS's own audit record. No installation keeps the cluster's audit log that would show them
  (#561). The operator's confinement holds which images run, with what privileges and, once a new
  pod's network rules are in place (G-23), what it reaches; it does not hold which application or
  environment a workload is deployed as, production
  included, which commands its migrations run, or how many workloads it makes, so a compromised
  governance plane reaches every application's secrets and data (D-104, D-115)."*
- **D-90**, its first driver: *"The part facing the world still cannot change the cluster directly.
  Its only writes through the Kubernetes API stay EHOS objects in `ehos-system`. What those objects
  make reaches every application (D-104), and nothing a compromised governance plane cannot bypass
  records a write to them (D-115)."* Its
  consequence about the promise holds that, through the Kubernetes API, the governance plane cannot
  create, change or delete anything outside EHOS objects; "a compromised console can at worst write
  a recorded desired state" is withdrawn.
- **D-99, as amended by D-104**, its consequence about a compromised console: *"Bad, because a
  compromised governance plane can overwrite a value, delete one with every earlier version, and
  deploy a workload that is given one: it reaches values as it reaches a workload's database
  (D-104). OpenBao's audit names each path read or written, but its lines reach the log store,
  where the governance plane can add lines that cannot be told from OpenBao's and push the oldest
  out (#560), so it cannot be relied on to show what a compromised one did. EHOS's own record of each
  deployment and setting is written by the governance plane, so it shows nothing about one that
  is."* The rest of that
  consequence stays.
- **D-104**, its third point: *"A compromised governance plane is not contained for values. It
  reaches them by deploying a workload that is given them, as it reaches a workload's database, and
  needs no image of its own: EHOS's own image is always allowed, and the migrations' commands are
  the object's (#513, #576). It reads them back through that workload's logs, which it queries, or
  anything else the workload sends. It reaches more without deploying anything: it holds the keys
  that sign every credential (D-33), so it can speak to any application as any person."* Its
  Confirmation's FM-24 line reads *"no route or page returns
  a value, shown by …; `ehosctl` has no secret command yet (EmpoweredHouse/ehos-tools#245)"*.

What would contain it is described, as an idea, in
[containing a compromised governance plane](../architecture/cross-cutting/governance-plane-containment.md).

### Consequences

- Good, because the records say what the code keeps, and a reader of any of the four is sent here.
- Good, because what still holds is restated with what shows it, so the correction does not read as
  "nothing holds".
- Bad, because nothing changes in what an attacker holding the governance plane can do; it is only
  said. Containing it waits for #513, #560, #561, #569, #571,
  [#582](https://github.com/EmpoweredHouse/eh-os/issues/582) and
  [#586](https://github.com/EmpoweredHouse/eh-os/issues/586), none of them decided.
- Bad, because the four records now need reading with this one. Mitigated by a line under each
  title, and by the records index's status.
- Neutral: no code changes, and no test changes.

### Confirmation

Each corrected sentence is held by the code it describes. A change that makes one false again shows
in these places:

- **The deleted versions:** the governance plane's policy in `deploy/charts/ehos/templates/_openbao_config.tpl`,
  `delete` on `ehos/metadata/*` and `max_versions = 1000`; `test/ehos/secrets_test.exs` removes
  every version of a deleted secret.
- **The log store's one password:** `deploy/charts/ehos/templates/telemetry-store.yaml`, mounted by
  the collector and by the governance plane's server (#560).
- **No cluster audit log:** the server's k3s configuration, `deploy/tofu/cloud-init/k3s.yaml.tftpl`,
  and the local cluster's, `deploy/k3d/ehos.yaml`, set no audit policy (#561).
- **The migrations' commands:** they come from the object (`Ehos.Operator.Workload`), and the
  allowed images must match EHOS's own (`ehos.allowedImagesPattern` in the chart).
- **What still holds** keeps its tests:
  - FM-24 (`test/ehos/secrets_test.exs`, `test/ehos_web/controllers/secret_controller_test.exs`,
    `test/ehos_web/live/application_secrets_live_test.exs`);
  - `test/cluster/governance_access_test.exs`;
  - `test/cluster/secret_store_test.exs`;
  - `test/cluster/operator_access_test.exs`, which refuses the operator a role binding in EHOS's own
    namespace, the one that would give it the Secrets there, the signing keys among them.

When one of #513, #560, #561, #569, #571, #582 or #586 is fixed, the record that fixes it amends this one.

## Pros and cons of the options

### One record amending the four

- Good, because one correction, read whole, about one component.
- Bad, because a reader of D-55 or D-90 follows a link to learn what holds.

### A dated note in each record

- Good, because each correction sits where its sentence is.
- Bad, because four partial notes, none of which shows the whole reach, and a note is easier to miss
  than a record the index lists.

### A new record superseding each of the four

- Good, because each superseding record would read correctly on its own.
- Bad, because the decisions themselves stand: the operator's realisation (D-55), the listing for
  capacity (D-90), OpenBao (D-99) and what no interface returns (D-104). Superseding them would
  restate four decisions to change a few sentences.

## More information

Decided under [#590](https://github.com/EmpoweredHouse/eh-os/issues/590): on 17 October 2026 the
user chose one record over dated notes, and accepted this record the same day, on #590. The findings were collected on
[#543](https://github.com/EmpoweredHouse/eh-os/issues/543), from the reviews of the architecture
track's steps 5 to 8.

Revisit when any of #513, #560, #561, #569, #571, #582 or #586 is decided, or when a compromised
governance plane is put in scope of a requirement.
