---
status: accepted
date: 2026-11-24
decision-makers: [Emil]
consulted: [ehos-tools packages/ehos_platform/lib/ehos_platform/server.ex; deploy/tofu/*/main.tf; deploy/tofu/cloud-init/k3s.yaml.tftpl; docs.k3s.io/cli/certificate; kubernetes.io, "Certificates and Certificate Signing Requests"; k3s pkg/daemons/control/server.go]
---

# D-199 · Each installation administrator reaches the server with an SSH key of their own and the cluster with a certificate of their own that lasts hours, and k3s's admin file never leaves the server

*Amended on 25 November 2026
([#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836)):* how the first administrator is
named, how a workstation knows which administrator it is, and when `tunnel` still copies
`k3s.yaml`. It changes the sentences named below; the rest of the outcome stands.

- **The first administrator** (under "Cluster access: a certificate of one's own, for 12 hours")
  is named by `--administrator`, else by their user name on the workstation, which `ehosctl`
  reads from `USER`, else `LOGNAME`. The name is the user name in lowercase, every character
  other than `a` to `z`, a digit or a hyphen made a hyphen, several hyphens made one, from the
  first letter on, at most 31 characters, with no hyphen at the end; `shared`, or nothing left,
  is no name. `up` refuses to make a new server with no name it can use before it changes
  anything, and refuses once the apply is done when the apply made the server again, as after
  `down`.
- **Only the person whose `up` made the server is named by it.** `up` marks the server it made
  with the maker's own name, in `installation.json`, until someone is named. A copied folder
  carries that mark. On a server whose mark holds another user name, `up` names nobody by
  default and refuses `--administrator`; on one that has an administrator already, it names
  nobody by default. A caller that gives no user name writes the mark `true`, which any
  `--administrator` takes. A user name proves nothing, so the mark stops mistakes, not people:
  two people with one user name are one person to it
  ([ehos-tools#1120](https://github.com/EmpoweredHouse/ehos-tools/issues/1120)).
- **The default comes from `ehosctl`.** `EhosPlatform.Server.up/1` names by default only when its
  caller gives it a user name. eh-os's server check runs `ehosctl server up`, so once its pin is
  raised it names the runner's user, and its `tunnel` runs the CSR path on a real server.
- **`tunnel` sets the administrator** (under "An administrator is a name and an SSH key on the
  server") from the line in `authorized_keys` that holds the public key in the `.pub` file beside
  this workstation's SSH key, with or without `--administrator`. `--administrator` checks that
  the line it names holds that key, and chooses when two lines do. So a person need not run
  `tunnel --administrator <name>` after `admin add` or in "Existing installations": `tunnel`
  replaces what a copied folder records, and takes a person's new id when they were removed and
  added again. The login does not prove that the person holds the key in the `.pub` file, so
  the name stops mistakes, not people, as the CSR check does
  ([ehos-tools#1129](https://github.com/EmpoweredHouse/ehos-tools/issues/1129)). When the
  server cannot list its administrators, as while k3s restarts, `tunnel` reads no line: it keeps
  the certificate in the kubeconfig of the administrator that the workstation records, for the
  key whose line named them, by its fingerprint, while it has an hour left. It issues none, copies
  no `k3s.yaml`, and warns.
- **`tunnel` still copies `k3s.yaml` while the server keeps the shared key**: a line named
  `shared`, the provisioning key on a line that names nobody (cloud-init's or GCP's guest
  agent's) while no person's line holds it, or no person at all. Then a workstation whose key is
  on no person's line, and that gives no `--administrator`, gets the copy, with a warning, so
  that a person not added yet keeps working. Otherwise `tunnel` refuses such a key. A person who
  logs in can still read the file with `sudo`: the refusal is what `ehosctl` does, not a limit
  on the server. A copy is a `system:masters` certificate for up to a year; step 3 of "Existing
  installations" ends what it can do.
- **The window ends** when `up --administrator`, or `up` by default, names the maker with the
  provisioning key. If `admin add` names the first person instead, it names cloud-init's line
  `shared`, and the copy goes on until `admin remove shared`; on GCP, after
  `up --provisioning-key` moves the key in the metadata.
- **This narrows to a server that keeps no shared key**: "`ehosctl` never copies it off the
  server again" and "it is break-glass because nobody holds it on a workstation" (under "k3s's
  admin file stays on the server, for break-glass"); "no copy of k3s's admin file ever leaves
  it" (under "Existing installations"); and, under "Consequences", "`tunnel` stops reading
  `k3s.yaml`", "a kubeconfig copied off a workstation works for 12 hours at most" and "the
  inventory's `:own` for the kubeconfig ("Keep it to yourself") becomes true".

*Amended on 28 November 2026
([#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836#issuecomment-7246236871)), as the
user decided:* step 3 of "Existing installations" is withdrawn, and `ehosctl` no longer has
`server rotate-client-ca`.

- **Why.** The API server's port 6443 is open on no provider, and reached only through SSH to the
  server (`deploy/tofu/*/main.tf`). A copy of the shared `system:masters` certificate therefore
  reaches the API server from a workstation only for a person who still logs in over SSH, and
  that person has root on the server, which a rotation does not take away. Steps 1 and 2 end that:
  after `admin remove`, the person opens no new SSH session and no new tunnel. A session that is
  open lasts until it closes, as "Consequences" says of open sessions. The rotation was a process in
  root shell that undid itself on failure, and each fix to it opened new states that could fail.
- **What stays true of a copy.** It is valid for up to a year wherever the API server answers: on
  the server, and from the pods of EHOS's own components that may reach it. The pods of an
  environment are denied egress to it. A person who left can use it only from there, and only
  with a way in that they left behind, which "Consequences" already says a
  rotation does not end. When a person who left is not trusted, the answer is a new server, as
  [D-208](0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md)
  says, or a rotation of the client CA by hand with `k3s certificate rotate-ca`, after a snapshot
  of the disk.
- **What it changes.**
  - "Existing installations" ends with step 2.
  - Under "Consequences", the bullet on what step 3 stops goes. The mitigation that names "the
    rotation of #1115, which step 3 above is the first form of" now reads: a rotation of the
    cluster's keys by hand, or a server made again.
  - Under "Confirmation", the four bullets on the rotation go: the checks after it, the injected
    failures, the process killed and run again, and what `doctor` reports of it.
  - Under "More information", "the client CA's rotation is an `ehosctl` command" no longer holds,
    and "Step 3 keeps the request-header CA and the service-account key" names a step that is gone.
  - `ehosctl server admin list` and `ehosctl doctor` no longer report a rotation, and
    `admin remove` no longer names one as what ends a copy.
  - The sentences that say the shared certificate ends in step 3, as under "the first
    administrator" in the amendment above, now read: it ends for a person once their SSH key no
    longer reaches the server and their open sessions close.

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

Two facts frame every option below:

- **On a one-node k3s server, root on the host is all of the cluster.** It reads k3s's admin file,
  the CA keys under `/var/lib/rancher/k3s/server/tls`, the service-account signing key, and k3s's
  server token, which decrypts the CA keys from the datastore and joins a node to the cluster.
  Every installation administrator has root through SSH.
- **`cluster-admin` can make access that outlasts it**, through the API alone: a certificate for
  another name, valid up to a year; a ServiceAccount and its token; a binding of its own; a
  privileged pod that writes an SSH key on the host.

Access of each person's own therefore stops a person who leaves and left nothing behind, and a
kubeconfig copied off a workstation once its certificate has expired. It does not stop a person who,
while they had access, copied a key or made such access, nor the holder of a stolen certificate who
does so within its lifetime. A rotation of the cluster's keys (#1115) ends the certificates the
rotated CA signed and the old server token. What was made through the API, a ServiceAccount, a
binding, a workload, a key written on the host, ends only when someone finds and deletes it, or
when the server is made again; `admin list` below shows what it can of it.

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

- An **administrator** has a name, `[a-z][a-z0-9-]{0,30}`, an id of 8 random hexadecimal digits
  that `admin add` makes, and one public SSH key. Their Kubernetes user is
  `ehos-administrator:<name>:<id>`, so a person removed and added again under the same name is a new
  user, whom no certificate of the earlier one names. The server holds the list, in two places that
  `ehosctl` keeps together:
  - a line in `/home/ubuntu/.ssh/authorized_keys`, `<key> ehos-administrator:<name>:<id>`;
  - a ClusterRoleBinding `ehos-administrator-<name>-<id>`, labelled
    `ehos.empowered.house/installation-administrator: <name>`, binding that user to
    `cluster-admin`.
- There is no other list: no file shared between workstations, no state. Each workstation records
  its own administrator's name and id in `~/.ehos/<name>/installation.json`, beside `ssh_key`.
  `tunnel --administrator <name>` sets them from the line in `authorized_keys` that holds this
  workstation's public key, and replaces what a copied folder holds.
- `cluster-admin`, because every administrator has root, which is all of the cluster anyway. A
  narrower role for everyday use, with `sudo k3s kubectl` for the rest, would narrow what a stolen
  kubeconfig can do; it is left for later.

### Cluster access: a certificate of one's own, for 12 hours

- `ehosctl server tunnel` makes an Ed25519 key on the workstation and a CSR with the subject
  `CN=ehos-administrator:<name>:<id>` and **no organization**, so the certificate names no group;
  the API server adds only `system:authenticated`. It sends the CSR over SSH and creates a `CertificateSigningRequest` with
  `signerName: kubernetes.io/kube-apiserver-client`, `usages: [client auth]` and
  `expirationSeconds: 43200`.
- **`ehosctl` approves it on the server, as root**, through `sudo k3s kubectl`: it reads the CSR,
  adds the `Approved` condition, and writes it to the CSR's `approval` subresource with the
  `metadata.uid` and `resourceVersion` it read, so that the API server refuses a CSR replaced in
  between. Before, the workstation checks that the CSR is the one it made: its own public key, its
  own name and id, no group, the signer, the usage and the lifetime above; it checks its public key
  again in the certificate it is issued. The check stops mistakes, not people: every administrator has root and can approve any
  CSR. k3s's controller manager signs it with the client CA
  (`cluster-signing-kube-apiserver-client-cert-file`, k3s `pkg/daemons/control/server.go`). The
  CSR object stays until the controller manager removes it, an hour after its approval.
- The kubeconfig holds the person's own key and certificate. `tunnel` issues a new certificate when
  the one in the kubeconfig has less than 1 hour left, or none, or is refused.
- **Removing a person's ClusterRoleBinding ends what their own certificates can do at once**,
  whatever their expiry, since the certificates name no group that anything is bound to. It does not
  end access they made while they had `cluster-admin` (the context above), nor a stream already open,
  such as `kubectl exec` or `port-forward`. The 12 hours bound a kubeconfig copied off a workstation
  that is not used before it expires.
- **Hours, not days**, because issuing costs one SSH command that `tunnel` already runs. The
  Kubernetes minimum is 600 seconds, and k3s's controller manager caps a request at its signing
  duration, one year by default.
- **The first administrator** is the person who runs `ehosctl server up` on a new server, named by
  `--administrator`. Once cloud-init has finished, `up` makes their id and writes their line in
  `authorized_keys` and their ClusterRoleBinding, over the SSH that cloud-init's key opens. They
  need nobody to approve.

### k3s's admin file stays on the server, for break-glass

- `/etc/rancher/k3s/k3s.yaml` stays where k3s writes it, `0600` for root (cloud-init's
  `write-kubeconfig-mode`). `ehosctl` never copies it off the server again.
- It is used on the server alone: by `ehosctl` to approve a CSR and write a binding, and by an
  administrator who repairs the cluster through `sudo k3s kubectl` over SSH. Every administrator may
  use it, since every administrator has root; it is break-glass because nobody holds it on a
  workstation.
- When SSH fails for every administrator, the break-glass is the cloud account: on GCP, `up
  --provisioning-key` puts a key in the instance's metadata in place; on AWS, Oracle and OVHcloud
  there is none `ehosctl` drives, and the provider's serial console or rescue mode is the way in.
  That is why `ehosctl` recommends two administrators.

### SSH: one key per administrator, written over SSH

- `ehosctl` writes every line of `/home/ubuntu/.ssh/authorized_keys` except the lines GCP's guest
  agent marks as its own, which it keeps as they are, each with its marker. It takes a lock on the
  server with `flock`, reads the file again under it, keeps the previous file, and writes the new one
  with a temporary file and a rename. It refuses a file that does not hold the session's own key,
  logs in again with that key before it ends, and puts the previous file back when that login
  fails.
- `admin add` reads its public-key file as exactly one `ssh-ed25519` or `ecdsa-sha2-nistp256` key,
  with no options such as `from=` or `command=`, shows its fingerprint, and sends it over standard
  input, never in the remote command line.
- **The module's key becomes the provisioning key**: what cloud-init puts on a new server for its
  first login, nothing more. `up` keeps the `ssh_public_key` recorded in `server.tfvars.json`, and
  `--ssh-key` chooses only which private key this workstation logs in with. So a second
  administrator's `up` plans no change to the instance, on any provider. Only
  `up --provisioning-key <file>` changes the recorded key: in place on GCP, and on AWS, Oracle and
  OVHcloud by a server made again, which `up` refuses without `--replace`.
- Cloud-init writes the provisioning key once per instance and never again on reboot; on AWS,
  Oracle and OVHcloud it can then be removed from `authorized_keys`, and the metadata keeps a public
  key that logs nobody in. On GCP, the guest agent keeps writing the metadata's `ssh-keys` into
  `authorized_keys`, so the provisioning key on GCP is moved in place, with `up --provisioning-key`
  and another administrator's key, before its person is removed. `admin remove` refuses removing
  the person whose key GCP's metadata holds, and says that.
- Every administrator logs in as `ubuntu`. sshd logs the fingerprint of the key each session used,
  which names the person. Removing a key does not end an SSH session already open with it.
- New servers need no change to cloud-init or to any module.

### Adding and removing an administrator

`ehosctl server admin`, a platform-plane command
([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)),
run by an administrator over SSH:

| Command | What it changes |
| --- | --- |
| `admin add <name> --public-key <file>` | Makes the id, adds the line to `authorized_keys`, then the ClusterRoleBinding. The new administrator then runs `tunnel --administrator <name>` from their own workstation. |
| `admin remove <name>` | Removes every user `ehos-administrator:<name>:…`, of any id, from every ClusterRoleBinding and RoleBinding, labelled or not, deleting a binding only when no subject is left; then their line in `authorized_keys`. Either may be missing, as the binding of `shared` is. |
| `admin list` | Every line in `authorized_keys`, named or not; every subject bound to `cluster-admin`, or to a role that grants every verb on every resource, other than k3s's own; the CSRs the cluster still lists; and any person in one place but not the other. `ehosctl doctor` reports the same. |

- `admin add` and `admin remove` need SSH alone: no `tofu`, no cloud credential. They read the
  server's address from the state, as `tunnel` does, so they need the state passphrase.
- `admin remove` refuses removing the last administrator: an installation always has at least one. It
  removes the one before the last, and `up`, `tunnel`, `admin list` and `ehosctl doctor` then warn
  that one administrator remains.
- Removing a person from the server does not take away their other ways in. The guide's steps for
  a person who leaves cover them:
  - their access to the cloud account, which can put a key on the server (GCP's metadata, or AWS's
    EC2 Instance Connect, which Ubuntu's images ship) or make the server again;
  - their copy of the state and its passphrase (#1115);
  - `--ssh-from`, narrowed with `up` to the others' addresses, which changes the firewall in place;
  - what `admin list` shows that nobody else made.
- `handover` ([ehos-tools#1105](https://github.com/EmpoweredHouse/ehos-tools/issues/1105)) is
  `admin add` followed by `admin remove`, which the remaining administrator runs: `ehosctl` refuses a
  file without the session's own key.

### Existing installations

An existing installation has the shared key in `authorized_keys`, unnamed, and the shared
`system:masters` certificate on every workstation. It moves in this order, each step on the running
server, none through `tofu apply`:

1. **Each administrator gets access of their own.** One administrator runs `admin add` for every
   person, each with a new key of their own. Each person then runs `tunnel --administrator <name>`
   with it, which records their name and id in place of the copied folder's, issues their
   certificate and replaces the copied kubeconfig on their workstation. The shared key stays, named
   `ehos-administrator:shared`, so nobody is locked out on the way. `shared` is a reserved name,
   with no id and no binding, which `admin add` refuses. On GCP the guest agent's line for the
   shared key stays as the agent wrote it, and `ehosctl` adds its own named line beside it.
2. **The shared SSH key goes.** On GCP, `up --provisioning-key` with one administrator's own key
   first moves the metadata's key in place. Then `admin remove shared`. On AWS, Oracle and OVHcloud the
   shared public key stays in the instance's metadata or key pair, where it logs nobody in.
3. **The shared certificate ends.** It cannot be revoked, only made untrusted. `ehosctl` does this
   as one command, once `admin list` shows an administrator of their own and the shared key gone.
   It runs as one process on the server, started over SSH and kept running when the session drops,
   with `sudo k3s kubectl` where it needs the cluster, since each administrator's own certificate
   stops working at the restart after `rotate-ca`:
   - It checks that the disk has room for the copy below.
   - It records the replica counts of EHOS's governance plane and operator in an annotation on each
     Deployment, a whole number from 0 to 10, with the fingerprint of the client CA in force, and
     scales both to zero. It waits until no pod of either Deployment is left, so that no EHOS
     decision is written to the cluster until the step ends; a wait longer than 5 minutes is a
     failure, which undoes the step as below.
   - It stops k3s and copies `/var/lib/rancher/k3s/server` aside whole, in a folder only root reads
     that never leaves the server: the CAs in `tls`, the server token, the secrets-encryption key
     in `cred`, and the datastore in `db`, where `rotate-ca` and `token rotate` write the bootstrap
     data. It marks the copy complete once it is whole, and then starts k3s. Deleting the copy,
     in any path below, removes that mark first, so a copy partly deleted is never complete.
   - It replaces the client CA with a new CA, with a key of its own, through
     `k3s certificate rotate-ca` (`--path`, and `--force`, since the new CA is not cross-signed),
     and restarts k3s, which writes the new CA to disk and issues k3s's own client certificates
     from it.
   - Only then does it replace k3s's server token, which the bootstrap data, the CA keys among it,
     is encrypted with, with `k3s token rotate`, and restart k3s again. It records each of the two
     rotations in the annotations as it completes. The token comes second
     because `token rotate` saves the CA files on disk back into the datastore
     (`cluster.Save` in k3s's `pkg/server/handlers/token.go`, v1.37.1+k3s1): run before the first
     restart, it would write the old client CA over the new one.
   - It checks that the API server answers with k3s's new admin certificate and refuses the old
     one, and that the node is Ready. **Once these checks pass, the step is not undone**: it scales
     the governance plane and the operator back to the recorded counts, deletes the copy, and
     removes the annotations last. A failure in these three is retried, and `ehosctl doctor`
     reports it; the copy is never put back.
   - Before the checks pass, a failed command or check undoes the step. If the copy is not marked
     complete, it starts k3s if it is stopped, scales EHOS back, deletes what there is of the
     copy, and removes the annotations. If it is complete, it stops k3s, puts the whole copy back, starts k3s, and runs the
     checks with the old CA. When they pass, it scales EHOS back, deletes the copy, removes the
     annotations, and fails, saying that the shared certificate is trusted again and the step
     must run again. When they fail, it keeps the copy and says where it is and that the cluster
     did not come back. The copy loses what other controllers, such as CloudNativePG's or
     cert-manager's, wrote since it was taken, and what a person changed in the cluster meanwhile;
     it loses no EHOS decision, since EHOS wrote none. The user accepted that loss, which only a
     failed step causes, over a step that leaves a cluster nobody can reach. The guide says to
     change nothing in the cluster while the step runs.
   - Run again, the command starts k3s if it is stopped, and decides from the client CA on the
     disk against the fingerprint in the annotations. If it differs, it first rotates the token
     and restarts k3s, unless the annotations record that rotation done; then, if the checks
     pass, it finishes: scale back, delete the copy, remove the annotations. It never finishes
     before the token rotation is recorded. If it is still the recorded
     one, it undoes as above, putting the copy back only when it is complete. A copy without the
     annotations is deleted, never put back. Annotations without a copy only scale EHOS back and are then removed. A count outside
     0 to 10 is refused and reported. `ehosctl doctor` reports EHOS scaled to zero by the step, and
     a copy left on the disk.

   On the one node, the API server is down during each of the three restarts. EHOS's governance
   plane answers nothing until the step ends, so nobody signs in to the console or to an
   application meanwhile; a credential issued before keeps working until it expires. Every
   certificate the old CA signed stops working, the ones of each person included, and each
   administrator runs `tunnel` again.
   The step keeps the server CA, the request-header CA and the service-account key, so pods and
   their tokens are not affected. So it does not end what a copy of those keys gives: the
   request-header CA's key lets whoever reaches the API server act as `system:masters`, and the
   service-account key mints tokens. Nor does it end a ServiceAccount token, a binding or a workload
   that someone made; `admin list` shows the bindings.

A new server starts in the end state: its first administrator is named by `up`, and no copy of
k3s's admin file ever leaves it.

### Consequences

- Good, because removing a person is two changes on the server, which end what their own
  certificates can do at once and their SSH logins from then on, and leave every other
  administrator's untouched.
- Good, because no provider makes the server again to add or remove a person, and no module or
  cloud-init document changes, so no `tofu plan` replaces an instance.
- Good, because a kubeconfig copied off a workstation works for 12 hours at most, and its private
  key was made on that workstation and never sent.
- Good, because a name added again is a new user, so no earlier certificate comes back with it.
- Good, because the inventory's `:own` for the kubeconfig ("Keep it to yourself") becomes true.
- Good, because it works with EHOS down: it needs SSH, k3s and nothing else.
- Bad, because root on the host is still all of the cluster, and `cluster-admin` can make access
  that outlasts it: an administrator, or the holder of a stolen certificate within its 12 hours,
  can copy a CA key or the server token, mint a certificate for another name valid up to a year,
  or make a ServiceAccount, a binding or a pod that keeps access. Mitigation: `admin list` and
  `doctor` show the bindings, the keys and the CSRs, for someone to delete; the rotation of #1115,
  which step 3 above is the first form of, ends the certificates of a rotated CA and the old server
  token; what neither ends, a server made again does. The record says so rather than claiming
  more.
- Bad, because removing a person from the server leaves the cloud account's ways back in, their copy
  of the state, and their open sessions. Mitigation: the guide's steps for a person who leaves.
- Bad, because step 3 stops EHOS's governance plane and operator, so nobody signs in to the
  console or an application until it ends, and restarts k3s three times on a one-node server. If
  the server's process stops part way, EHOS, and k3s with every application if it was stopped,
  stays down until the command runs again; a copy of every key is left on the disk meanwhile.
  Mitigation: it runs once per installation, when its administrators choose; it runs on the
  server, not in the SSH session; a run again finishes or undoes it, and `doctor` reports it.
- Bad, because the provisioning key stays in the metadata on AWS, Oracle and OVHcloud. It is a
  public key and logs nobody in; a server made again with `up --replace` takes the key of the
  person who runs it.
- Bad, because `ehosctl` now writes a file on the host that cloud-init and GCP's guest agent also
  write. Mitigation: a lock among `ehosctl`'s own writes, the guest agent's lines kept, a login
  again before the command ends with the previous file put back on failure, and `admin list`
  showing a line nobody is named in and a person in one place but not the other.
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
- After `admin remove` and `admin add` of the same name, the earlier person's certificate is
  refused.
- `admin list` shows a binding to `cluster-admin` without the label, and a line in
  `authorized_keys` without a name.
- A write of `authorized_keys` after which the session's key cannot log in is undone.
- On each provider, `tofu plan` after `up` by a second administrator with another key shows no
  change to the instance.
- On each provider, a reboot does not put a removed provisioning key back in `authorized_keys`.
- After the client CA's rotation, the old `k3s.yaml` is refused, the old server token is refused,
  `tunnel` issues a new certificate, every pod that ran before, other than EHOS's, still runs, EHOS runs at its
  earlier replica counts, and no copy of `server` and no annotation is left.
- A failure injected after `rotate-ca`, and one after `token rotate`, leave k3s with the old CA
  and token, EHOS at its recorded counts, no copy and no annotation, and the command saying the
  shared certificate is trusted again.
- A process killed after the checks pass, one killed between the two rotations, and one killed
  before `rotate-ca`, each run again: the first finishes with the new CA, the second rotates the
  token and then finishes, the third undoes to the old CA.
- `doctor` reports EHOS scaled to zero by the step, and a copy left on the disk.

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
on 24 November 2026, who chose: an installation always has at least one administrator, and removing
the one before the last is allowed with a warning; the client CA's rotation is an `ehosctl` command;
the binding is to `cluster-admin`. The two reviews before its pull request then changed it: what
removal does not end, an id in each user, `up --provisioning-key`, the server token's rotation and
the rollback of step 3, and what `admin remove` and `admin list` cover. The user accepted it as
changed the same day. CodeRabbit's review of #1850 then found that `token rotate` before the first
restart would put the old client CA back; step 3 now rotates the token after it, with EHOS
stopped, and puts the copy back on any failure. The user accepted that step 3 on 24 November
2026, with its three restarts and EHOS stopped while it runs.

**What this does not solve**, each left where it is tracked:

- **The state passphrase and the state's copies** on each workstation
  ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
  [#251](https://github.com/EmpoweredHouse/eh-os/issues/251), #1115): `admin add|remove` still need
  them; a KMS key and a shared backend are level 2 of #1840.
- **OpenBao's key**, a static seal in a Secret on the server's disk
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)):
  auto-unseal through the cloud's KMS is level 3 of #1840.
- **The CA keys, the service-account key, k3s's server token and its secrets-encryption key on
  the host**, which root can copy: their rotation after a person leaves is #1115. Step 3 keeps the
  request-header CA and the service-account key.
- **The access `cluster-admin` can make** (the context above), which no rotation ends: `admin list`
  shows what it can, and a server made again ends the rest.
- **Access to the cloud account**, which is the provider's IAM: GCP's metadata, AWS's EC2 Instance
  Connect, the serial console, and a server made again. And `--ssh-from` as wide as a `/16`.
- **A narrower everyday role than `cluster-admin`, a signing duration shorter than a year in k3s's
  configuration, and no EC2 Instance Connect on a new server**: a follow-up of #1836.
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

**Tested on 24 November 2026**, on k3s v1.37.1+k3s1 in Docker, one server, SQLite, with
`--secrets-encryption` and the flags cloud-init gives (#1850 has the commands):

- k3s signs a CSR for an Ed25519 key, with the subject asked for, for 12 hours.
- An approval written to the `approval` subresource with another `uid` is refused (`Precondition
  failed: UID in precondition`); with the CSR's own, it is approved.
- In step 3's order (`rotate-ca` with only the client CA replaced by a new CA with a key of its own,
  `--force`; restart; `token rotate`; restart), after each restart: the CA on the disk is the new
  one; the old shared admin certificate and a person's certificate from the old CA are refused
  with `Unauthorized`; the new `k3s.yaml` that k3s issued from the new CA is accepted; a Secret
  made before is still readable; the node is Ready and the system pods run. Each restart took
  about 8 seconds until the API server answered.
- In the other order (`rotate-ca`, `token rotate`, one restart), the old client CA is back on the
  disk and the old shared admin certificate is accepted, with no error from either command.
- `token rotate` writes the new token to `server/token` on SQLite.
- Putting back a copy of the whole `server` folder, taken and restored with k3s stopped, after
  both rotations, starts k3s with the old client CA: the old shared certificate is accepted again,
  the node is Ready and the system pods run.
- On SQLite, k3s's supervisor refuses `/v1-k3s/server-bootstrap` ("embedded etcd is not
  enabled"), so the token does not hand out the CA keys over the API server's port; it decrypts
  them from the datastore, which root reads.

**Not confirmed, to check on a test server before the code depends on it:**

- That the pods keep running through a restart of k3s's service on a real server; in Docker a
  restart stops the container and its pods with it.
- That GCP's guest agent leaves keys it did not write in `authorized_keys`, marks its own with a
  comment line, writes back a key removed while it stays in the metadata, and does not lose a line
  `ehosctl` wrote while the two write the file at the same time.
- That CloudNativePG and cert-manager write their state again after the datastore is put back,
  while their volumes, which the copy does not hold, were not.
- That the old token is refused when an agent joins after `token rotate`.
- That a reboot on AWS, Oracle and OVHcloud does not write the provisioning key again (cloud-init's
  SSH module runs once per instance).

**Revisit** when an installation gets the cloud's identity for SSH or a KMS (level 2 of #1840), or
OIDC from EHOS (level 3); or when an installation has more than one node, where root on one host is
no longer all of the cluster.
