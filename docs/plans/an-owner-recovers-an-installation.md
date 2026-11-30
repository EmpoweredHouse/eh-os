# An owner recovers an installation

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[An owner recovers an installation milestone](https://github.com/EmpoweredHouse/eh-os/milestone/31).
The plan runs beside the stages, as the user decided on 28 November 2026 under
[#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836#issuecomment-7237890042).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | [#1919](https://github.com/EmpoweredHouse/eh-os/issues/1919), [#1920](https://github.com/EmpoweredHouse/eh-os/pull/1920) |
| 1 · On GCP, the owner gets in with no administrator | ☑ | [#1925](https://github.com/EmpoweredHouse/eh-os/issues/1925), [ehos-tools#1217](https://github.com/EmpoweredHouse/ehos-tools/pull/1217), [#1928](https://github.com/EmpoweredHouse/eh-os/pull/1928) |
| 2 · On Oracle Cloud, a way in that keeps the server | ☑ | [#1960](https://github.com/EmpoweredHouse/eh-os/issues/1960), [ehos-tools#1241](https://github.com/EmpoweredHouse/ehos-tools/pull/1241), [#1963](https://github.com/EmpoweredHouse/eh-os/pull/1963) |
| 3 · The guide and `handover` follow the owner | ☑ | [#1966](https://github.com/EmpoweredHouse/eh-os/issues/1966), [ehos-tools#1251](https://github.com/EmpoweredHouse/ehos-tools/pull/1251), [#1968](https://github.com/EmpoweredHouse/eh-os/pull/1968) |
| 4 · A run on a real server | ☑ | [#1974](https://github.com/EmpoweredHouse/eh-os/issues/1974) |

**Current:** the plan is closed. Every step is done, and `ehosctl` 0.58.0 holds all of them, with
`ehosctl server adopt`. The retro ran on 30 November 2026 (below). **Next:** none. What is left is
under the Hardening milestone and in ehos-tools.

### Retro

The plan came before D-209, so it names no outcome, judge or expected result. Step 4 was its
judge: on a throwaway GCP server, a person with only the owner's cloud access and the recovery kit
got in and named an installation administrator, who reached EHOS
([#1974](https://github.com/EmpoweredHouse/eh-os/issues/1974)). The run showed what step 4
expected, on GCP alone and with an `ehosctl` built from `main`.

What the retro found, where it should have been caught, and where it went:

- Reviews found the recovery kit's gaps one at a time after the planned steps: a copy kept after
  `down`, an old copy, the machine account's token, and no way back from an old copy. They cost
  six follow-ups and a new command. The plan should have named what makes each kept item stale,
  replaces it and removes it. Lesson
  [ehos-tools#1309](https://github.com/EmpoweredHouse/ehos-tools/issues/1309).
- The way in on Oracle Cloud and `ehosctl server adopt` have not run on a real server. The judge
  covered GCP alone. Follow-up
  [#2005](https://github.com/EmpoweredHouse/eh-os/issues/2005), Hardening.
- The run's note on certificate requests of removed installation administrators had no issue.
  Filed as [ehos-tools#1310](https://github.com/EmpoweredHouse/ehos-tools/issues/1310).
- The first cycle of the run used an old Burrito payload of `ehosctl`. The tool should have caught
  it, and [ehos-tools#1280](https://github.com/EmpoweredHouse/ehos-tools/pull/1280) fixed it.
- Two sessions could not load `ehos-core:retro` in a worktree, because the repository's
  instructions did not work there. The rules are fixed in
  [#2007](https://github.com/EmpoweredHouse/eh-os/pull/2007), and
  [#2006](https://github.com/EmpoweredHouse/eh-os/issues/2006), Hardening, has
  `mix ehos.review plugins` check the plugin.
- `ehosctl server adopt` has two known limits:
  [ehos-tools#1283](https://github.com/EmpoweredHouse/ehos-tools/issues/1283) (Oracle Cloud's
  child compartments) and [ehos-tools#1284](https://github.com/EmpoweredHouse/ehos-tools/issues/1284)
  (GCP's other interfaces and firewall policies). They stay in ehos-tools, outside this plan.

No rule of eh-os was found that this work did not need.

## Context

A company that gets an installation must own it. If the person who administers it leaves, a new
person removes them, and they can no longer reach the server. If the company that built the
installation stops answering, the owner gives the installation to someone else without that
company.

The first case works on an installation that follows
[D-199](../adr/0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md):
`ehosctl server admin remove` takes away the person's SSH key. Without it they open no tunnel, and
no provider admits the Kubernetes API from the internet. Their own certificate ends within 12
hours.

The second case does not work yet. What makes a company the owner is the cloud account the server
runs in: whoever controls the account controls the machine. Today:

- the guide tells the installer to make the cloud account, and says nothing about who owns it;
- `ehosctl` changes the server only with the installation's folder (`~/.ehos/<name>/`, its
  OpenTofu state among it) and its passphrase, and nothing names who keeps them;
- with no administrator left, the owner has a way in only on GCP, through the instance's metadata.
  On Oracle Cloud a new key in the module makes the server again, and its disk with it;
- the guide's "Share an installation" still describes one shared SSH key, from before D-199.

The same review froze `ehosctl server rotate-client-ca` (step 3 of D-199's "Existing
installations"): with the API reached only through SSH, removing the shared SSH key already ends
what the shared certificate gives. Removing the command is a later amendment of D-199, outside this
plan.

## Scope

In:

- the owner's account and recovery kit, as a decision;
- getting in and adding an installation administrator with no administrator left, on GCP and on
  Oracle Cloud;
- the guide and `ehosctl server handover`, rewritten for an owner;
- one run of the whole path on a throwaway GCP installation.

Out, and why:

- AWS and OVHcloud: no installation runs there, and their modules have never run. Their way in
  waits for the first one.
- A state shared in the cloud, a KMS, OIDC to the cluster, an SSH certificate authority (levels 2
  and 3 of [#1840](https://github.com/EmpoweredHouse/eh-os/issues/1840),
  [#251](https://github.com/EmpoweredHouse/eh-os/issues/251)): each needs a record of its own, and
  the owner can recover without them.
- Backups of the databases ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)): a handover
  keeps the same server.
- Anything an administrator who left on bad terms made while they had root: `admin list` shows the
  bindings, and the full answer is a new server.

## Steps

### 0 · The decision

A record, written with `ehos-dev:write-adr`, that says:

- the company that owns the installation owns the cloud account and its billing. The builder is a
  user in that account, which the owner can remove;
- the owner keeps a recovery kit: access to the cloud account, a copy of the installation's
  folder, and its passphrase, in the owner's password manager;
- with no administrator left, the owner gets root through the provider, then runs
  `ehosctl server admin add` for a new person;
- what stays out, as "Scope" above says.

It ends when the user accepts the record.

### 1 · On GCP, the owner gets in with no administrator

With the recovery kit, the owner runs `ehosctl server up --provisioning-key` with a key of its own.
GCP's guest agent makes that key a login with `sudo`, and `up` admits the owner's address in place
of those recorded. The owner's key is then on no person's line, so `ehosctl` takes it for the key
that every administrator shared before D-199: every command warns, `tunnel` copies k3s's admin
file to the owner, and `admin add` refuses that key for a person. So the owner cannot name itself
with the key it got in with.

The step makes `up --provisioning-key FILE --administrator NAME` name `NAME` with that key, when
`FILE` is the key this workstation logs in with and replaces the provisioning key recorded before,
on a server that has installation administrators already. Then the owner is an installation
administrator, adds a new one, and removes those who left, with `admin add` and `admin remove`.
The guide gets the path on GCP, with the commands of the provider for what the kit does not
cover; without the folder and the passphrase, `ehosctl` cannot change the server, and the guide
says what the owner can still do.

Depends on D-208. It ends with:

- a test in ehos-tools of that `up` on a folder copied as the guide says, from another
  workstation, on a server whose installation administrators are other people;
- the path in `docs/INSTALLING.md`, which step 3 then joins to the owner's model. The run on a
  real server is step 4.

### 2 · On Oracle Cloud, a way in that keeps the server

Today a new key in the module plans the instance replaced: Oracle sets `ssh_authorized_keys` only
when it makes an instance. Bastion's managed SSH sessions need Oracle Linux on Ampere, and Run
Command is not on Ubuntu's images, so neither fits. The user chose, on [#1960](https://github.com/EmpoweredHouse/eh-os/issues/1960), a key in
the instance's `extended_metadata`, which Oracle changes in place, and a timer on the server that
adds a new key there to `ubuntu`'s `authorized_keys`:

- the module puts the provisioning key in `extended_metadata` too, and leaves
  `ssh_authorized_keys` alone after the server is made;
- cloud-init installs the timer on a new server. It adds a key only when the metadata's key
  changes, under `ehosctl`'s lock, on a line that says where it came from; the key of a person
  removed with `admin remove` does not come back;
- `ehosctl server up --provisioning-key FILE --administrator NAME` then names the owner as on
  GCP. On a server made before, which has no timer, `up` refuses the new key unless `--replace`
  makes the server again;
- the guide gets the path on Oracle Cloud.

Depends on step 1. It ends with a `tofu test` of the module, tests in ehos-tools of the refusal
and of the timer's line, and the path in `docs/INSTALLING.md`. A plan that replaces no instance
on an existing installation needs an Oracle account: it runs only when the user asks for it, in
step 4.

### 3 · The guide and `handover` follow the owner

Steps 1 and 2 wrote "Get in when no installation administrator is left", with the audit log, for
GCP and Oracle Cloud. What is left of D-208 in `docs/INSTALLING.md`:

- before step 1, who owns the account, what the recovery kit holds and where it is kept;
- "Share an installation" and "If an installation administrator leaves", rewritten for
  `admin add` and `admin remove`;
- the recovery section names the recovery kit.

`ehosctl server handover` prints the same: the owner and its recovery kit, apart from the
installation administrators' password manager. The voice and the glossary follow `ehos-dev:voice`.

It ends when the guide and `handover` say the same, and no section describes a shared SSH key as
the way to share.

### 4 · A run on a real server

On a throwaway GCP installation, the run removes every administrator. Then a person with only the
owner's cloud access and the recovery kit gets in and adds a new administrator. That administrator
opens the tunnel and reaches EHOS. Then delete everything the run made. The run's commands and what they printed go on
the step's issue.

It ends when the run passes, and the plan is done.
