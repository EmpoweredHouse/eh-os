---
status: accepted
date: 2026-11-24
decision-makers: [Emil]
consulted: [ehos-tools packages/ehos_platform/lib/ehos_platform/server.ex; deploy/tofu/*/main.tf; deploy/tofu/cloud-init/k3s.yaml.tftpl; docs.k3s.io/cli/certificate; kubernetes.io, "Certificates and Certificate Signing Requests"; k3s pkg/daemons/control/server.go]
---

# D-199 · Each installation administrator reaches the server with an SSH key of their own and the cluster with a certificate of their own that lasts hours, and k3s's admin file never leaves the server

Extends [D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
and [D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md):
what `ehosctl server tunnel` writes, and who is on the server's SSH.

## Context and problem statement

An installation administrator reaches an installation through two credentials, and today every
administrator holds the same copy of each
([#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836)):

- **The kubeconfig.** `ehosctl server tunnel` reads `sudo cat /etc/rancher/k3s/k3s.yaml` over SSH
  (ehos-tools `EhosPlatform.Server`, `read_remote_kubeconfig/2`) and writes it to the workstation.
  That file holds k3s's admin client certificate, in the group `system:masters`, which the API
  server lets do anything before RBAC is asked. k3s signs it for 365 days and renews it, with the
  same key, whenever k3s starts within 120 days of its expiry
  ([k3s, `certificate`](https://docs.k3s.io/cli/certificate)). Kubernetes has no revocation list, so
  the certificate a person copied works until it expires, and k3s's renewals give each new copy
  another year.
- **The SSH key.** One key logs in as `ubuntu`, who has `sudo`. It is the module's
  `ssh_public_key` variable: in the instance's metadata on GCP (`ssh-keys`) and Oracle
  (`ssh_authorized_keys`), and a key pair on AWS (`aws_key_pair`) and OVHcloud
  (`openstack_compute_keypair_v2`). On GCP, `up --ssh-key` changes it in place. On AWS, Oracle and
  OVHcloud, a new key plans the server replaced, which `up` refuses without `--replace` and which
  takes the server's disk with it
  ([INSTALLING.md, "Share an installation"](../INSTALLING.md#share-an-installation-with-another-installation-administrator)).
  SSH is admitted from `--ssh-from` blocks as wide as a `/16`.

So nothing ends one person's access without ending everyone's, and on three providers ending
everyone's SSH access means making the server again. [#1115](https://github.com/EmpoweredHouse/eh-os/issues/1115)
asks for a rotation after a person leaves; this record makes access per person, so that removing a
person is a change on the server and a rotation is rarely needed. It is level 1 of the idea
[#1840](https://github.com/EmpoweredHouse/eh-os/issues/1840), whose later levels (the cloud's
identity, a KMS for the state and for OpenBao's seal, OIDC from EHOS, a break-glass credential split
m-of-n) each need a record of their own.

One fact frames every option below. On a one-node k3s server, root on the host is all of the
cluster: it reads k3s's admin file, the client CA's key under `/var/lib/rancher/k3s/server/tls`, and
the service-account signing key. Every installation administrator has root through SSH. Per-person
cluster access therefore stops a person who leaves, a lost laptop and a copied kubeconfig; it does
not stop a person who, while they had root, copied a CA key. Only a rotation of that CA does
(#1115).

## Decision drivers

1. **Taking one person's access away changes nothing for the others**, and never makes the server
   again, on every provider.
2. **No `tofu plan` replaces an instance**, and existing installations get a path before new ones
   depend on the change. The modules' rendered user data is under `lifecycle { ignore_changes }`,
   so cloud-init reaches no existing server.
3. **An installation always has an administrator**, and two or more are recommended, so that it
   depends on no one person.
4. **A credential a person copied expires on its own**, soon.
5. **Access still works when EHOS is down**: the credentials that repair EHOS cannot depend on it.
6. **No new service or dependency** (AGENTS.md); standard Kubernetes and OpenSSH mechanisms.
7. **A secret is made where it is used**: a private key never travels.

## Considered options

For the cluster:

1. **A client certificate per administrator, signed through the Kubernetes CSR API**, with a
   lifetime of hours and a ClusterRoleBinding of their own.
2. **A ServiceAccount per administrator**, with a token from the TokenRequest API.
3. **OIDC from EHOS's own sign-in** to the API server.
4. **Keep k3s's admin file, and rotate on departure** with `k3s certificate rotate` or `rotate-ca`.

For SSH:

1. **One key per administrator in `authorized_keys`, written by `ehosctl` over SSH.**
2. **The administrators' keys in the modules**, in the instance's metadata or key pair.
3. **An SSH certificate authority**: sshd trusts a CA, which signs short-lived certificates.
4. **A Unix user per administrator.**

## Decision outcome

Chosen options: **"A client certificate per administrator, signed through the CSR API"** for
the cluster and **"One key per administrator in `authorized_keys`, written by `ehosctl` over
SSH"** for SSH, because they make a person's access their own with nothing but the cluster and
OpenSSH, need no `tofu apply`, and keep working when EHOS does not. OIDC and an SSH CA are the
later levels of #1840.

### An administrator is a name and an SSH key on the server

- An **administrator** has a name, `[a-z][a-z0-9-]{0,30}`, and one public SSH key. The server holds
  the list, in two places that `ehosctl` keeps together:
  - a line in `/home/ubuntu/.ssh/authorized_keys`, `<key> ehos-administrator:<name>`;
  - a ClusterRoleBinding `ehos-administrator-<name>`, labelled
    `ehos.empowered.house/installation-administrator: <name>`, binding the user
    `ehos-administrator:<name>` to `cluster-admin`.
- There is no other list: no file shared between workstations, no state. Each workstation records
  its own administrator's name in `~/.ehos/<name>/installation.json`, beside `ssh_key`.
- `cluster-admin`, not something narrower, because root on the host is all of the cluster anyway; a
  narrower role would claim a protection that does not hold.

### Cluster access: a certificate of one's own, for 12 hours

- `ehosctl server tunnel` makes an Ed25519 key on the workstation and a CSR with the subject
  `CN=ehos-administrator:<name>` and **no organization**, so the certificate carries no group but
  `system:authenticated`. It sends the CSR over SSH and creates a `CertificateSigningRequest` with
  `signerName: kubernetes.io/kube-apiserver-client`, `usages: [client auth]` and
  `expirationSeconds: 43200`.
- **The approver is `ehosctl`, on the server, as root**, through `sudo k3s kubectl certificate
  approve`, after it checks that the CSR names exactly the administrator whose key the session logs
  in with, and no group. k3s's controller manager signs it with the client CA
  (`cluster-signing-kube-apiserver-client-cert-file`, k3s `pkg/daemons/control/server.go`).
  `ehosctl` deletes the CSR object once it has read the certificate.
- The kubeconfig holds the person's own key and certificate. `tunnel` issues a new certificate when
  the one in the kubeconfig has less than 1 hour left, or none, or is refused.
- **Removing a person's ClusterRoleBinding ends their cluster access at once**, whatever their
  certificate's expiry, since the certificate names no group that anything is bound to. The
  12 hours bound only a kubeconfig copied off a workstation.
- **Hours, not days**, because issuing costs one SSH command that `tunnel` already runs. The
  Kubernetes minimum is 600 seconds, and k3s's controller manager caps a request at its signing
  duration, one year by default.
- **The first administrator** is the person who runs `ehosctl server up` on a new server, named by
  `--administrator`. Once cloud-init has finished, `up` writes their line in `authorized_keys` and
  their ClusterRoleBinding, over the SSH that cloud-init's key opens. They need nobody to approve.

### k3s's admin file stays on the server, for break-glass

- `/etc/rancher/k3s/k3s.yaml` stays where k3s writes it, `0600` for root (cloud-init's
  `write-kubeconfig-mode`). `ehosctl` never copies it off the server again.
- It is used on the server alone: by `ehosctl` to approve a CSR and write a binding, and by an
  administrator who repairs the cluster through `sudo k3s kubectl` over SSH. Every administrator may
  use it, since every administrator has root; it is break-glass because nobody holds it on a
  workstation.
- When SSH fails for every administrator, the break-glass is the cloud account: on GCP, `up
  --ssh-key` puts a key in the instance's metadata in place; on AWS, Oracle and OVHcloud there is
  none `ehosctl` drives, and the provider's serial console or rescue mode is the way in. That is why
  `ehosctl` recommends two administrators.

### SSH: one key per administrator, written over SSH

- `ehosctl` owns `/home/ubuntu/.ssh/authorized_keys` whole. It writes the file with a temporary file
  and a rename, refuses to write one that does not hold the key the session logs in with, and keeps
  the file and the ClusterRoleBindings naming the same people.
- **The module's key becomes the provisioning key**: what cloud-init puts on a new server for its
  first login, nothing more. `up` keeps the `ssh_public_key` recorded in `server.tfvars.json`, and
  `--ssh-key` chooses only which private key this workstation logs in with. So a second
  administrator's `up` plans no change to the instance, on any provider.
- Cloud-init writes the provisioning key once per instance and never again on reboot; on AWS,
  Oracle and OVHcloud it can then be removed from `authorized_keys`, and the metadata keeps a public
  key that logs nobody in. On GCP, the guest agent keeps writing the metadata's `ssh-keys` into
  `authorized_keys`, so the provisioning key on GCP is moved in place, with `up --ssh-key` and
  another administrator's key, before its person is removed. `admin remove` refuses removing the
  person whose key GCP's metadata holds, and says that.
- Every administrator logs in as `ubuntu`. sshd logs the fingerprint of the key each session used,
  which names the person.
- New servers need no change to cloud-init or to any module.

### Adding and removing an administrator

`ehosctl server admin`, a platform-plane command
([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)),
run by an administrator over SSH:

| Command | What it changes |
| --- | --- |
| `admin add <name> --public-key <file>` | Adds the line to `authorized_keys`, then the ClusterRoleBinding. The new administrator then runs `tunnel` from their own workstation. |
| `admin remove <name>` | Deletes the ClusterRoleBinding first, so cluster access ends at once, then the line in `authorized_keys`, so SSH access ends. |
| `admin list` | The administrators, from both places, and any person in one but not the other. |

- `admin add` and `admin remove` need SSH alone: no `tofu`, no cloud credential. They read the
  server's address from the state, as `tunnel` does, so they need the state passphrase.
- `admin remove` refuses removing the last administrator: an installation always has one. It
  removes the one before the last, and `up`, `tunnel`, `admin list` and `ehosctl doctor` then warn
  that one administrator remains.
- Removing a person does not narrow `--ssh-from`: the guide's steps for a person who leaves say to
  run `up --ssh-from` with the others' addresses, which changes the firewall in place.
- `handover` ([ehos-tools#1105](https://github.com/EmpoweredHouse/ehos-tools/issues/1105)) is
  `admin add` followed by `admin remove`.

### Existing installations

An existing installation has the shared key in `authorized_keys`, unnamed, and the shared
`system:masters` certificate on every workstation. It moves in this order, each step on the running
server, none through `tofu apply`:

1. **Each administrator gets access of their own.** One administrator runs `admin add` for every
   person, each with a new key of their own. Each person then runs `tunnel` with it, which issues
   their certificate and replaces the copied kubeconfig on their workstation. The shared key stays,
   named `ehos-administrator:shared`, so nobody is locked out on the way.
2. **The shared SSH key goes.** On GCP, `up --ssh-key` with one administrator's own key first
   moves the metadata's key in place. Then `admin remove shared`. On AWS, Oracle and OVHcloud the
   shared public key stays in the instance's metadata or key pair, where it logs nobody in.
3. **The shared certificate ends.** It cannot be revoked, only made untrusted: the client CA is
   replaced with `k3s certificate rotate-ca` (`--path`, `--force`, since the new CA is not
   cross-signed) and k3s restarted. `ehosctl` runs it, as one command, once `admin list` shows at
   least one administrator of their own and the shared key gone. On the one node, the API server is down while k3s
   restarts; every certificate the old CA signed stops working, the per-person ones included, and
   each administrator runs `tunnel` again. The step keeps the server CA, the request-header CA and
   the service-account key, so pods and their tokens are not affected.

A new server starts in the end state: its first administrator is named by `up`, and no copy of
k3s's admin file ever leaves it.

### Consequences

- Good, because removing a person is two changes on the server, which end their cluster access at
  once and their SSH access at the next login, and leave every other administrator's untouched.
- Good, because no provider makes the server again to add or remove a person, and no module or
  cloud-init document changes, so no `tofu plan` replaces an instance.
- Good, because a kubeconfig copied off a workstation works for 12 hours at most, and its private
  key was made on that workstation and never sent.
- Good, because the inventory's `:own` for the kubeconfig ("Keep it to yourself") becomes true.
- Good, because it works with EHOS down: it needs SSH, k3s and nothing else.
- Bad, because root on the host is still all of the cluster: an administrator who copied the client
  CA's key or the service-account key while they had root can still mint access. Mitigation: the
  rotation of #1115, which step 3 above is the first form of; the record says so rather than
  claiming more.
- Bad, because step 3 stops the API server on a one-node server for a k3s restart. Mitigation: it
  runs once per installation, when its administrators choose.
- Bad, because the provisioning key stays in the metadata on AWS, Oracle and OVHcloud. It is a
  public key and logs nobody in; a server made again with `up --replace` takes the key of the
  person who runs it.
- Bad, because `ehosctl` now owns a file on the host that cloud-init and GCP's guest agent also
  write. Mitigation: it refuses a file without the session's own key, and `admin list` shows a
  person in one place but not the other.
- Bad, because nothing records who added or removed an administrator beyond the server's own logs:
  k3s has no audit log on these servers
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)),
  and these commands are outside EHOS's API.
- Neutral: `ehosctl` and `EhosPlatform.Server` change in ehos-tools; `tunnel` stops reading
  `k3s.yaml`, and the guide's "Share an installation" becomes `admin add`.

### Confirmation

Nothing tests this yet. To write, in ehos-tools and in the server check
(`mix ehos.server.check`):

- After `up` and `tunnel`, the workstation's kubeconfig holds a certificate whose subject is the
  administrator and whose organization is empty, valid for 12 hours, and nothing equal to the
  server's `k3s.yaml`.
- After `admin remove`, that person's kubeconfig is refused with 403 and their SSH key with
  `Permission denied (publickey)`, and another administrator's both still work.
- On each provider, `tofu plan` after `up` by a second administrator with another key shows no
  change to the instance.
- On each provider, a reboot does not put a removed provisioning key back in `authorized_keys`.
- After the client CA's rotation, the old `k3s.yaml` is refused, `tunnel` issues a new
  certificate, and every pod that ran before still runs.

## Pros and cons of the options

### A client certificate per administrator, through the CSR API

- Good, because it is Kubernetes' documented way for a person to get a client certificate, and k3s
  signs `kube-apiserver-client` requests with the CA the API server already trusts.
- Good, because the private key is made on the workstation and never travels.
- Good, because `expirationSeconds` bounds a copy, and the ClusterRoleBinding ends it earlier.
- Bad, because a certificate cannot be revoked: a binding to its user, or to a group it names, is
  what ends it. Hence no group in it.

### A ServiceAccount per administrator

- Good, because deleting the ServiceAccount ends every token it had at once.
- Bad, because the token is minted on the server and sent to the workstation, a bearer secret in
  transit.
- Bad, because people and workloads then share one kind of identity, in a namespace.

### OIDC from EHOS's own sign-in

- Good, because an administrator's cluster access would follow their EHOS identity and
  `ehos.administrator`, with no credential of the cluster's own.
- Bad, because EHOS down means no new access to repair EHOS, which fails driver 5 unless a
  break-glass credential exists beside it; that is level 3 of #1840.
- Bad, because the API server's OIDC flags are k3s configuration, which existing servers have only
  through a change by hand.

### Keep k3s's admin file, and rotate on departure

- Good, because nothing changes until a person leaves.
- Bad, because `k3s certificate rotate` makes new leaf certificates from the same CA, so a copied
  admin certificate stays valid; only `rotate-ca` ends it, and it ends everyone's and restarts k3s.
- Bad, because `k3s certificate` has no command that issues a certificate for a person (`check`,
  `rotate`, `rotate-ca`), so every administrator keeps the same `system:masters` identity.

### One key per administrator in `authorized_keys`, over SSH

- Good, because it is the same on every provider and changes no OpenTofu resource.
- Good, because it works with what every administrator already has: SSH.
- Bad, because `ehosctl` shares the file with cloud-init and GCP's guest agent.

### The administrators' keys in the modules

- Good, because the state would describe who has access.
- Bad, because a changed key replaces the instance on AWS, Oracle and OVHcloud (driver 1), and every
  change needs `tofu`, the state and the cloud's credentials.

### An SSH certificate authority

- Good, because certificates expire in hours and the server holds one trusted key, not a list.
- Bad, because someone must hold the CA's private key: a shared secret again, which moves the
  problem rather than ending it, unless the cloud's KMS or identity holds it (level 2 of #1840).
- Bad, because it changes sshd's configuration on every existing server.

### A Unix user per administrator

- Good, because each session runs as its own user.
- Bad, because each user has `sudo` anyway, and it adds users, groups and sudoers to manage on the
  host for a log that the key's fingerprint already gives.

## More information

Decided under [#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836). Accepted by the user
on 24 November 2026, who chose: an installation always has one administrator, and removing the
one before the last is allowed with a warning; the client CA's rotation is an `ehosctl` command;
the binding is to `cluster-admin`.

**What this does not solve**, each left where it is tracked:

- **The state passphrase and the state's copies** on each workstation
  ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
  [#251](https://github.com/EmpoweredHouse/eh-os/issues/251), #1115): `admin add|remove` still need
  them; a KMS key and a shared backend are level 2 of #1840.
- **OpenBao's key**, a static seal in a Secret on the server's disk
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)):
  auto-unseal through the cloud's KMS is level 3 of #1840.
- **The CA keys and the service-account key on the host**, which root can copy: their rotation
  after a person leaves is #1115.
- **Access to the cloud account**, which is the provider's IAM, and `--ssh-from` as wide as a `/16`.
- **SSH without an open port 22** (IAP, Session Manager, Bastion): level 2 of #1840.

**Facts checked on 24 November 2026:**

- k3s, [`certificate`](https://docs.k3s.io/cli/certificate): client and server certificates for
  365 days, renewed with the same keys at start within 120 days of expiry (90 before the May 2025
  releases); CAs for 10 years, never renewed; `rotate` makes new leaf certificates and keys, with
  k3s stopped; `rotate-ca` loads new CAs from `--path`, needs `--force` when they are not
  cross-signed, takes effect when k3s restarts, and a new root needs pods restarted; revoking a
  certificate needs a new CA, since Kubernetes has no revocation list; subcommands `check`,
  `rotate`, `rotate-ca`.
- k3s `pkg/daemons/control/server.go`: the controller manager signs `kube-apiserver-client` with
  the client signing CA and key, and sets no `cluster-signing-duration`, so the default of one year
  holds.
- Kubernetes,
  [Certificate Signing Requests](https://kubernetes.io/docs/reference/access-authn-authz/certificate-signing-requests/):
  `kube-apiserver-client` is never auto-approved and restricts no subject; the
  `CertificateSubjectRestriction` admission plugin, on by default, refuses `system:masters`;
  `expirationSeconds` (since 1.22) is at least 600 and capped by the signing duration; approving
  needs `update` on `certificatesigningrequests/approval` and `approve` on the signer.

**Not confirmed, to check on a test server before the code depends on it:**

- That `rotate-ca` with only the client CA replaced, the other CAs and the service-account key
  copied unchanged, leaves running pods and their tokens working, and makes k3s issue its own
  client certificates (admin, controller manager, scheduler, kubelet) from the new CA at start.
- How long the API server is down while k3s restarts on one node, and that the pods keep running
  through it.
- That GCP's guest agent leaves keys it did not write in `authorized_keys`, and writes back a key
  removed while it stays in the metadata.
- That a reboot on AWS, Oracle and OVHcloud does not write the provisioning key again (cloud-init's
  SSH module runs once per instance).

**Revisit** when an installation gets the cloud's identity for SSH or a KMS (level 2 of #1840), or
OIDC from EHOS (level 3); or when an installation has more than one node, where root on one host is
no longer all of the cluster.
