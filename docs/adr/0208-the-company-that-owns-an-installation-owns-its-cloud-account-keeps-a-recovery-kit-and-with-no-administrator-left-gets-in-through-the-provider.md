---
status: accepted
date: 2026-11-28
decision-makers: [Emil]
consulted: [docs/INSTALLING.md, "Share an installation"; deploy/tofu/gcp/main.tf; deploy/tofu/oci/main.tf; ehos-tools packages/ehos_platform/lib/ehos_platform/server.ex and secret.ex; ehos-tools packages/ehosctl/lib/ehosctl/server_handover.ex; ehos-tools packages/ehosctl/docs/commands/server-admin.md]
---

# D-208 · The company that owns an installation owns its cloud account, keeps a recovery kit, and with no administrator left gets in through the provider

## Context and problem statement

A company that gets an installation must own it in two cases:

- **A person leaves.** The installation administrator who leaves is removed by another one, and can
  no longer reach the server.
  [D-199](0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md)
  covers it: `ehosctl server admin remove` takes their SSH key away, the API server's port 6443 is
  reached only through SSH on every provider (`deploy/tofu/*/main.tf`), and their own certificate
  ends within 12 hours. Their role in the cloud account must go too, since it lets them put a key
  on the server again (below).
- **The builder is gone.** The company that built the installation stops answering, and no
  installation administrator is left, or none the owner can reach. The owner must still give the
  installation to someone else, alone.

The second case has no answer today
([#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836#issuecomment-7237890042)):

- [INSTALLING.md](../INSTALLING.md) tells the person who installs to make the cloud account, and
  says nothing about whose it is.
- `ehosctl` changes or removes the server only with the installation's folder (`~/.ehos/<name>/`)
  and its passphrase: the OpenTofu state is a local file, encrypted with that passphrase
  ([#251](https://github.com/EmpoweredHouse/eh-os/issues/251)). The guide has the installation
  administrators share them in a password manager, and nothing names the company as their keeper.
- With no administrator, getting in is up to the provider. D-199 names the cloud account as the
  break-glass: on GCP, `ehosctl server up --provisioning-key` writes a key to the instance's
  metadata in place, and GCP's guest agent makes it a login with `sudo`; on AWS, Oracle Cloud and
  OVHcloud, a new key in the module replaces the instance and its disk, and the serial console or
  rescue mode is the only way, with no procedure.
- `ehosctl server handover` prints a handover that assumes a giver who still has access.

On the one node, root on the host is all of the installation (D-199, "Two facts frame every
option"), and whoever controls the cloud account controls the host: they can add a key, stop the
machine, or copy its disk. Ownership of an installation is therefore ownership of that account.

## Decision drivers

1. **The owner recovers alone.** No step needs the builder, an installation administrator, or a
   service the builder runs.
2. **One root of ownership**, which the owner already understands and their provider already
   protects: no second master credential to keep, rotate and lose.
3. **Recovery keeps the server**: its disk, its address, its data.
4. **No new service or dependency**, and nothing that waits for a later level of
   [#1840](https://github.com/EmpoweredHouse/eh-os/issues/1840).
5. **What exists is reused**: `admin add`, `up --provisioning-key`, `handover`.

## Considered options

1. **The company owns the cloud account, and keeps a recovery kit.**
2. **A master credential for the owner inside the installation**: a break-glass certificate or SSH
   key that the builder gives the owner at the handover.
3. **An escrow**: the builder, or a third party, keeps the state and the passphrase for the owner.
4. **The state in the owner's cloud** (a bucket, encrypted with the provider's KMS), so that the
   account alone recovers the installation.

## Decision outcome

Chosen option: **"The company owns the cloud account, and keeps a recovery kit"**, because the
account already controls the host, and the kit adds only what `ehosctl` needs to change the server.

### The account

- The company that owns the installation makes the cloud account or project, and pays for it. At
  least two of its own people hold the provider's owner role, each with a second factor, so that
  losing one person or one password does not lose the installation.
- Only the owner's people hold a role that changes who may do what in the account (on GCP, Owner
  or `roles/resourcemanager.projectIamAdmin`). The builder never does: with it, the builder could
  lock the owner out.
- The builder and each installation administrator are users in that account, each with the role
  `ehosctl server` needs (on GCP `roles/compute.admin`, as the guide says), which the owner can
  remove. That role can put a key on the server and copy its disk, so it is root of the
  installation: the owner gives it, and takes it away when a person leaves.
- The guide says so before step 1 of an installation, and `handover` says so for an installation
  made in the builder's account: moving it to an account of the owner's is a new server.

### The recovery kit

The owner keeps, in a password manager of its own, apart from the installation administrators':

- the state passphrase;
- a copy of the installation's folder, made again after each `up` that changed the server;
- a backup of OpenBao's key, as the guide's "Backing up and restoring OpenBao" says;
- the sign-in of the machine account that the cluster pulls EHOS's images with, and its current
  token, as the guide's "A token for the cluster" says. The token lasts 90 days, and a new one
  needs that account.

The kit holds no SSH key and no kubeconfig: the owner makes a key when it needs one, and
`ehosctl server tunnel` issues a certificate to an installation administrator.

Leaked with a copy of the disk or an OpenBao snapshot, the kit reads every secret. Without a role
in the cloud account, the passphrase and the folder change nothing. So the owner keeps the kit
apart from the snapshots and from the installation administrators' password manager.

### With no administrator left

1. The owner signs in to the provider with its own account.
2. The owner removes every role of the builder and of each person who left, and every key of a
   service account it does not know. On GCP, it reads the Admin Activity audit log for changes to
   the instance's metadata and for snapshots of the disk since they left.
3. The owner puts a public SSH key of its own on the server, through the provider, without making
   the server again. The key replaces the provisioning key, so the departed person's key leaves
   the server too:
   - on GCP, with the kit, `ehosctl server up --provisioning-key <key>.pub`; without it, the
     instance's metadata, with the value of `ssh-keys` replaced, not added to
     (`gcloud compute instances add-metadata`);
   - on Oracle Cloud, the way that
     [the plan's step 2](../plans/an-owner-recovers-an-installation.md#2--on-oracle-cloud-a-way-in-that-keeps-the-server)
     chooses, which keeps the instance and its disk.
4. If `--ssh-from` does not admit the owner's address, the owner adds it as one address (`/32`),
   with `up` or in the provider's firewall, and removes the addresses of those who left.
5. Logged in, the owner runs `ehosctl server admin add` for the new installation administrator, who
   runs `tunnel`, and `admin remove` for each person who left.

The owner's key stays the provisioning key, a login with `sudo` that `admin remove` does not take
away: it is the owner's way in next time. Without the folder, the next `up` from a copy found later
puts the recorded key back, so the owner runs `up --provisioning-key` with its own key first.

AWS and OVHcloud get their way in with their first installation: no installation runs there, and
their modules have never run.

### What a departure on bad terms still needs

An installation administrator had root. They may have left access behind: a key under another
user, a binding, a workload. `admin list` shows the bindings and the lines of `authorized_keys`.
The full answer is a new server, from the kit; until backups of the databases exist
([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)), that loses what the databases hold.
A new server does not end what they read: `ehosctl` cannot change the state passphrase or OpenBao's
key yet ([#1115](https://github.com/EmpoweredHouse/eh-os/issues/1115)), and each secret that people
supplied must be replaced where it comes from.

### Consequences

- Good, because the owner needs nobody to recover: the account, the kit and `ehosctl`.
- Good, because it adds no credential: the provider protects the account with its sign-in, a
  second factor that the owner turns on, and an audit log.
- Good, because the pieces exist: `admin add`, `up --provisioning-key`, `handover`. The work is the
  path on Oracle Cloud, the guide, and a run.
- Bad, because the kit's copy of the folder goes stale after each `up`, and an `up` from a stale
  copy can make a second server or remove resources (INSTALLING.md, "One installation
  administrator owns the state"). Mitigation: the owner needs the folder only to change the
  server; to get in, the provider's way works without it, and `handover` and `up` say when to copy
  it again. A state in the owner's cloud (#251) ends this.
- Bad, because whoever holds the provider's role reads every secret, by copying the one disk. That
  is already true (INSTALLING.md, "The cloud role reads every secret"); the decision names the owner
  as the one who gives that role.
- Bad, because an installation made in the builder's account moves to the owner's only as a new
  server. Mitigation: the guide says to start in the owner's account.
- Bad, because a new server, and each upgrade, needs read access to EHOS's private releases and
  packages, which the owner must hold through an account of its own.
- Neutral: the owner's people must be able to use the provider's console or CLI once, in an
  emergency. The guide gives the commands.

### Confirmation

- The plan's step 4: on a throwaway GCP installation, every administrator removed, then a person
  with only the owner's account and the kit gets in, adds a new administrator, who opens the tunnel
  and reaches EHOS. Its commands and output go on its issue.
- On Oracle Cloud, the plan's step 2 shows a `tofu plan` that replaces no instance while the owner
  adds a key.
- The plan's step 1 adds a test in ehos-tools of `up --provisioning-key` on an installation whose
  folder came from the kit.
- No test in [TESTING.md](../TESTING.md) covers it yet; a run on a real server is the check, since
  the cloud account is outside what CI reaches.

## Pros and cons of the options

### The company owns the cloud account, and keeps a recovery kit

- Good, because the account is already the root: it controls the host whatever else exists.
- Good, because it works on every provider the same way, with the provider's own way in.
- Bad, because the kit must be kept current, as "Consequences" says.

### A master credential for the owner inside the installation

- Good, because the owner needs no cloud skills to use it.
- Bad, because the account outranks it: whoever controls the account can replace it, so it is not
  the root.
- Bad, because it is one more credential to give, keep and rotate, and it is hard to revoke:
  Kubernetes has no revocation list for a certificate, and an SSH key must be found and removed.
- Bad, because it reaches the cluster only through SSH, which the owner needs anyway.

### An escrow

- Good, because the owner keeps nothing.
- Bad, because it depends on someone else, which is the failure it must survive when the escrow is
  the builder, and a contract and a cost when it is a third party.

### The state in the owner's cloud

- Good, because the account alone recovers everything, and no copy goes stale.
- Bad, because OpenTofu has no KMS key provider for Oracle Cloud (#1840), and the state then needs
  a backend in each provider and a migration of each installation (#251).
- Neutral: it is a later level of #1840, which this decision does not block. With it, the kit
  shrinks to the account.

## More information

Decided under [#1919](https://github.com/EmpoweredHouse/eh-os/issues/1919), step 0 of
[an-owner-recovers-an-installation.md](../plans/an-owner-recovers-an-installation.md), after the
review of [#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836) that froze
`ehosctl server rotate-client-ca`.

Revisit when the state moves to the owner's cloud (#251, #1840), or when an installation runs on
AWS or OVHcloud.
