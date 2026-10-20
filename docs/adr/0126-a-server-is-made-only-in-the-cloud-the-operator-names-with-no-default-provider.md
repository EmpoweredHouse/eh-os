---
status: accepted
date: 2026-10-20
decision-makers: [Emil]
consulted: []
---

# D-126 · A server is made only in the cloud the operator names, with no default provider

Amends [D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md):
its "`up --provider aws` (Oracle by default, as today)".

## Context and problem statement

D-83 added AWS and GCP beside Oracle and kept Oracle as the provider of an `up` that names none,
since Oracle was then the only cloud EHOS had walked (Stage 10) and its Always Free tier costs
nothing. `ehosctl server up` inherited that: with no `--provider`, it makes a server in whatever
Oracle account `~/.oci/config` names.

A server is made in an account the operator pays for or whose free capacity is limited, and which
cloud a company runs its applications in is the company's choice, not a default of the tool.
An operator who has credentials for more than one cloud, or who followed the AWS or GCP line of
[INSTALLING.md](../INSTALLING.md) but left the option out, gets a server in Oracle without having
asked for one. Emil asked for the operator always to name the provider
([ehos-tools#343](https://github.com/EmpoweredHouse/ehos-tools/issues/343)).

## Decision drivers

1. **No cloud resource is made in an account the operator did not choose.**
2. **An installation stays where it was made** (D-83): later commands must not need, or be able to
   change, the provider.
3. **A refusal comes before anything runs**, and says what to give.

## Considered options

1. **No default: `up` for a server not made yet refuses without `--provider`**
2. Keep Oracle as the default (D-83 as it is)
3. Require `--provider` on every server command, made or not

## Decision outcome

Chosen option: **"No default"**, because it is the only one in which nothing is made in a cloud
the operator did not name, while an installation already made keeps reading its provider from
`installation.json` as D-83 records it.

- `ehosctl server up` (and `EhosPlatform.Server.up/1`) for an installation that has no recorded
  provider refuses before running anything, naming `--provider aws, gcp, oci`: `ehosctl` asks
  `EhosPlatform.Server.provider_named/1` before it looks for a release, and exits as a usage
  error.
- An installation made before D-83, with Oracle's variables and a state but no
  `installation.json`, is still read as Oracle's: it was made there.
- `down`, `tunnel`, `status` and `remote` on an installation with variables but no recorded
  provider (an older `up` that stopped before anything was made, or files edited by hand) say it is
  not made and suggest `up --provider …`, rather than assume a cloud.
- `mix ehos.server.check` requires `--provider` for a run, one of `oci`, `aws` and `gcp`, itself:
  the `ehosctl` it pins may predate this record. The Server check workflow already passes it.

### Consequences

- Good, because a server is never made in a cloud by omission.
- Good, because the command in INSTALLING.md now says which cloud it makes the server in.
- Bad, because the shortest path to a trial on Oracle's free tier gets one more option.
  Mitigation: INSTALLING.md and ehos-tools' golden path show `--provider oci`.
- Bad, because a script that ran `ehosctl server up` without `--provider` now fails. It fails
  before anything is made, and ehosctl's changelog marks the change **Breaking**.
- Neutral: the eh-os pin of ehosctl decides when the server check runs the new behaviour; the
  check requires `--provider` itself, so it does not wait for the pin.

### Confirmation

In ehos-tools, `EhosPlatform.ServerTest`: "refuses to make a server on no provider, naming each,
before running anything", which also holds `down`, `tunnel`, `status` and `remote` on variables
with no provider; "keeps an installation on Oracle without :provider once it is made", with the
D-83 tests that do the same on AWS and GCP. `Ehosctl.ServerTest`: "downloads no release for a
server not made yet when no --provider names its cloud". In eh-os,
`Mix.Tasks.Ehos.Server.CheckTest`, "says how to use it", holds the check to a named provider.

## Pros and cons of the options

### No default

- Good, because no account is used without being named.
- Good, because a made installation needs nothing more than before.
- Bad, because one more option on the first command.

### Keep Oracle as the default

- Good, because the free trial stays one word shorter.
- Bad, because a server can be made in an account the operator did not mean, which is what Emil
  asked to stop.

### Require `--provider` on every command

- Good, because every command line says the cloud.
- Bad, because it repeats what `installation.json` records and D-83 refuses to change, so the
  option could only ever be the recorded value or an error.

## More information

Decided under [ehos-tools#343](https://github.com/EmpoweredHouse/ehos-tools/issues/343), where
the code is. Revisit if EHOS ever offers one provider only, or a hosted one of its own.
