---
status: accepted
date: 2026-10-17
decision-makers: [Emil]
consulted: [D-56, D-98, D-99, D-104, D-115, "#576", "EmpoweredHouse/ehos-tools#286", "phx.new 1.8's config/runtime.exs"]
---

# D-118 · A workload's migration and seed get no secret of its own, a stand-in for the session key and a /tmp apart

Amends [D-56](0056-what-a-workload-is-given-at-start.md) (who is given
`SECRET_KEY_BASE`, `PHX_SERVER` and the declared secrets) and [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
(what it says a compromised governance plane's migrations are given).

## Context and problem statement

D-56 gives every workload `SECRET_KEY_BASE`, and D-99's amendment to it gives a workload each secret
its `ehos.yaml` declares. The operator gave both to every container of the pod: the serving one, and
the `migrate` and `seed` init containers that run before it as the schema's owner
(`Ehos.Operator.Workload.env/3`). What a migration does needs the owner's database connection and
nothing of the application's secrets, though the configuration it boots may read some; a seed needs
that and its profile (D-98). A migration or seed script that
writes its environment out, or a dependency of it that does, put the session key and every secret in
the logs, which the governance plane and every log reader of the application in that environment
read ([#576](https://github.com/EmpoweredHouse/eh-os/issues/576)). D-115 records the same reach for a
compromised governance plane: it writes the commands the migrations run, from EHOS's own image, and
says they are "given every secret the deployment names".

The init containers cannot simply be given nothing. `bin/migrate` and the seed's `eval` load the
release's `config/runtime.exs`, and the one `phx.new` writes, which `ehosctl init` starts every
application from, raises in production when `SECRET_KEY_BASE` is missing. Every application made so
far would fail its migration at its next rollout, which the upgrade that brings this change starts
itself. ehos_app's own `runtime_sign_in.exs` reads it only when `EHOS_CLIENT_ID` is set, which the
init containers never get.

The init containers also shared the serving container's `/tmp`, an `emptyDir` mounted read-write in
both. What a migration left there, the serving container, which holds the secrets, found at its
start; and what the serving container left there, a crash dump among it (`ERL_CRASH_DUMP` is under
`/tmp`), a migration that ran again after the pod's sandbox restarted could read.

## Decision drivers

1. No secret of the application's reaches a container that does not serve it, beyond the owner's
   database connection a migration needs.
2. No application made so far stops migrating on the day EHOS is upgraded for want of the session
   key its configuration requires at boot.
3. What D-56 names stays a public interface between EHOS and every application: a change is one an
   application can see coming and adapt to.
4. Nothing a person could mistake for protection.

## Considered options

1. **A stand-in for `SECRET_KEY_BASE` in the init containers, no declared secret, and a `/tmp` of
   their own.**
2. **Nothing in their place**, and the template reading `SECRET_KEY_BASE` only where it serves
   ([EmpoweredHouse/ehos-tools#286](https://github.com/EmpoweredHouse/ehos-tools/issues/286)).
3. **The real key to the init containers, the declared secrets withheld.**
4. **Each declared secret to the migrations when `ehos.yaml` says they need it**, a new field.

## Decision outcome

Chosen option: **"A stand-in for `SECRET_KEY_BASE` in the init containers, no declared secret, and a
`/tmp` of their own"**, because it keeps every secret in the serving container while still meeting
the `SECRET_KEY_BASE` that `phx.new`'s configuration requires at boot, and leaves the template's
change to come at its own pace. An application whose configuration requires a declared secret at
boot does stop migrating (see Consequences).

- The `migrate` and `seed` containers are given what D-56 lists that is not secret (who the workload
  is, where EHOS is, its public address, how long a sign-in lasts, where to send its telemetry), the
  owner's database connection, its schema and the data resource's CA file, and the seed its profile.
- They are given `SECRET_KEY_BASE` as a fixed text that is no key, the same in every installation
  and longer than Phoenix's 64 bytes, read from no Secret. What a migration or seed signs or encrypts
  with it anyone can forge or read, and the serving container, which has the real key, cannot.
- They are given no declared secret, and no placeholder for one: a migration that needs a value
  would run with a wrong one, silently.
- They are not given `PHX_SERVER`, which only the serving container's endpoint reads.
- They write to a `/tmp` of their own, a second `emptyDir` sized as the first
  ([#586](https://github.com/EmpoweredHouse/eh-os/issues/586)).
- The serving container is given everything as before.

D-115's account of what a compromised governance plane reaches stays, corrected in one point: its
migrations are no longer given the secrets. It still needs no image of its own for an application's
data, and it still chooses the serving container's variables and their values, so nothing shows that
it needs one for the secrets either
([#644](https://github.com/EmpoweredHouse/eh-os/issues/644)).

### Consequences

- Good, because a migration or seed that logs its environment logs no secret of the application's
  but the owner's database connection, which it needs and had before, and nothing it leaves in
  `/tmp` reaches the container that holds them.
- Good, because an application made from the template, whose configuration requires
  `SECRET_KEY_BASE` at boot and no declared secret, keeps migrating.
- Bad, because an application whose configuration requires a declared secret at boot
  (`System.fetch_env!/1` at the top of `config/runtime.exs`) fails its migration: the rollout the
  upgrade starts, and every one after it, stalls after three minutes while the pods from before keep
  serving the version they run. Mitigated by the changelog, which says so and what to change, and by
  ehos-tools#286, which changes the template's guidance.
- Bad, because the stand-in is a public text: a seed that encrypts or signs with a key derived from
  `SECRET_KEY_BASE` writes data anyone can read and the serving container cannot. Mitigated by
  saying so where an application reads what it is given; a seed has no reason to seal anything.
- Bad, because a migration that did need a declared secret has no way to ask for one. Nothing asks
  for it yet; option 4 is the way if something does.
- Neutral: every workload with a migration or a seed rolls once, at the upgrade.

### Confirmation

- `test/ehos/operator/workload_test.exs`: the migration and the seed carry no `secretKeyRef` but
  their own database role's, the stand-in in place of `SECRET_KEY_BASE`, no `PHX_SERVER`, and a
  `/tmp` of their own; the serving container keeps the real key and every declared secret.
- `test/cluster/seed_test.exs` runs a migration and a seed with what this record gives them, and
  `test/cluster/scratch_test.exs` a migration that fills its own `/tmp`, `init-tmp`, and is evicted
  for it alone.

## Pros and cons of the options

### A stand-in, no declared secret, a /tmp apart

- Good, because no secret reaches a container that does not serve, but the owner's connection.
- Good, because no application stops migrating at the upgrade for want of the session key.
- Bad, because the stand-in looks like a key to whoever does not read what it is.

### Nothing in their place

- Good, because the cleanest: no text that looks like a key.
- Bad, because every application made from `phx.new` so far fails its migration at the upgrade,
  until each takes the template's change.

### The real key to the init containers

- Good, because no application can notice.
- Bad, because the session key is the most valuable secret a workload has, and it would still reach
  the logs of every migration that writes its environment.

### Each declared secret when `ehos.yaml` asks for it

- Good, because a migration that needs a secret could have it.
- Bad, because it is a new field in `ehos.yaml` and in eh-os-contract's manifest, for a need nobody
  has shown, and it does nothing about the session key.

## More information

Decided under [#576](https://github.com/EmpoweredHouse/eh-os/issues/576), whose comments hold the
discussion; Emil accepted it on 19 October 2026. The template's half is
[EmpoweredHouse/ehos-tools#286](https://github.com/EmpoweredHouse/ehos-tools/issues/286): once
applications read `SECRET_KEY_BASE` only where they serve, EHOS can stop giving the stand-in, which a
record superseding this one would say.
