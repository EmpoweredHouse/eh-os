# Installing EHOS on a server

How to take an empty cloud account to EHOS serving an application on one server, and how to look
after it. It is the path Stage 10 walked on 8 October 2026
([evidence](evidence/stage-10.md)), about 23 minutes from nothing, 8 of them the machine's, now
with `ehosctl` ([D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
Every command runs on your workstation, with the `ehosctl` binary and no checkout of eh-os; nothing
is installed on the server by hand. EHOS is installed by version, from a release.

The server is in Oracle Cloud's Always Free tier, which Stage 10 walked, on AWS or GCP
([D-83](adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)),
or in OVHcloud's Public Cloud ([D-127](adr/0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md)).
Everything from "Install EHOS" on is the same on any provider
([D-79](adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).

> **AWS and OVHcloud have not made a server yet.** On GCP, `ehosctl` made a server and installed
> EHOS, an application answered there, and `ehosctl server down` removed the server
> ([the runs](https://github.com/EmpoweredHouse/eh-os/issues/273#issuecomment-7147035053)). The AWS
> and OVHcloud modules are validated, but no account has run them. The runs that are left are #273.
> Until they pass, expect to find something only a real cloud shows, and keep an eye on the
> provider's console for resources left behind. `--provider ovh` needs `ehosctl` 0.19.0 or later.

**A server is made with `ehosctl` 0.19.0 or later.** It installs EHOS's own Traefik, and a server
made from EHOS 0.15.0's modules on runs no k3s Traefik
([D-117](adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)).
A server made before runs k3s's, which `ehosctl` 0.19.0 refuses until it can switch it
([#823](https://github.com/EmpoweredHouse/eh-os/issues/823)).

**Not for a client's data yet.** An installation made this way answers at a trial address, keeps
its databases only on the server's disk, and sends no mail until it is given an SMTP server (step 3);
see [What it does not do yet](#what-it-does-not-do-yet).

## If you are an AI agent

A person asked you to install EHOS with this guide. In this section, "you" are the agent.
These rules win over the rest of this guide and over each page that it links.

- **Read before you run anything.** This guide is long, and one read can cut it. Download it to a
  temporary file, and read it in parts, from the start to the end of step 7.
- **Follow steps 0 to 5.** Do steps 6 and 7 only if the person already has an application built for
  EHOS. Skip each optional section unless the person chooses it. The recovery kit is not optional
  ([The recovery kit](#the-recovery-kit)).
- **Ask first** which cloud, region and address to use. Settle the address before you make the
  server: a domain of the company changes that command
  ([Install with public certificates](#install-with-public-certificates)).
- **Say what it costs each month.** If this guide says "about", say that it is an estimate. Say what this guide warns
  about that cloud and about the data. Make the server only after a clear yes.
- **Ask before you change or delete** anything on the computer or in the cloud account, and before
  you send anything off the computer.
- **Keep secrets out of the chat.** Never ask for, print or read a password, a token or a key, also
  not in a configuration file. If a command needs or prints a secret or a sign-in link, give the
  command to the person, who runs it in their own terminal. `ehosctl server up` and
  `ehosctl server tunnel` need the state passphrase: give them in the form that
  [What you need](#what-you-need) shows. Ask what they printed, without the secrets.
- **Do not guess a command.** Read `ehosctl <command> --help`. If a command fails, read what it
  prints under `What to do:`. After two failed attempts, stop and show the error.

## What you need

| What | Why | How |
| --- | --- | --- |
| `ehosctl` 0.77.0 or later | Every step is an `ehosctl` command | `mise use -g github:EmpoweredHouse/ehos-tools` ([its README](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehosctl#installing)) |
| mise, and the tools `ehosctl` runs | OpenTofu, Helm and kubectl, at the versions EHOS is tested with | [mise](https://mise.jdx.dev/installing-mise.html); `ehosctl doctor` says which tool is missing and the `mise install` that adds it |
| A GitHub token | EHOS's releases are public, but GitHub limits the requests without a token from one address, so `ehosctl doctor` recommends a token | `GITHUB_TOKEN`: a fine-grained token with read-only access to public repositories |
| **On Oracle:** an account | The server | The company that owns the installation signs up at cloud.oracle.com ([Who owns the installation](#who-owns-the-installation)); an Always Free account is enough for a trial, a Pay As You Go one is not reclaimed when idle (#252) |
| **On Oracle:** an API key | `ehosctl server` acts as you | In Oracle's console: your profile, *API keys*, *Add API key*; paste the configuration it shows into `~/.oci/config` and leave the key file where it says |
| **On AWS:** an account and a profile | The server, about 60 USD a month while it runs | A profile in `~/.aws`, SSO included (`aws configure sso`); its name is given as `--aws-profile` or `AWS_PROFILE` |
| **On GCP:** a project and your sign-in | The server, about 70–75 USD a month while it runs in `europe-west3`: the machine, its static address and its disk | A project with billing and the Compute Engine API on ([below](#a-project-on-gcp)); `gcloud auth application-default login`; its id is given as `--gcp-project` |
| **On OVHcloud:** a Public Cloud project and an OpenStack user | The server, about 26 EUR a month while it runs, and a few for its router and address | In the Control Panel: *Public Cloud*, the project, *Users & Roles*, a user with the *Compute Operator*, *Network Operator* and *Network Security Operator* roles, *Download OpenStack's clouds.yaml file*; save its entry in `~/.config/openstack/clouds.yaml` (or an absolute `OS_CLIENT_CONFIG_FILE`) with the password added, named `ovh` or given as `--os-cloud` |
| An SSH key | Logging in to the server and the tunnel to its Kubernetes API | `ssh-keygen -t ed25519 -f ~/.ssh/ehos_oci` |
| A state passphrase | Encrypts what OpenTofu records about the server; without it the installation cannot be changed or removed with these commands | At least 16 characters, kept with your passwords, given as `EHOS_STATE_PASSPHRASE` |
| A GitHub token with `read:packages`, only if an application has a private image | The packages of EHOS are public. The image of an application is usually a private package on `ghcr.io`, and the cluster pulls it with this token | A classic token, `read:packages` only, 90 days, from a machine account that sees only the packages the installation pulls ([below](#a-token-for-the-cluster)), given as `GHCR_TOKEN` |

On macOS the secrets can live in the keychain and reach a command without being typed or shown:

```bash
# asks for the passphrase, then for the token of the cluster, if you need one
security add-generic-password -s ehos-state-trial -a "$USER" -w
security add-generic-password -s ehos-ghcr-token -a "$USER" -w
```

and later `EHOS_STATE_PASSPHRASE="$(security find-generic-password -s ehos-state-trial -w)"` and
`GHCR_TOKEN="$(security find-generic-password -s ehos-ghcr-token -w)"`.

Elsewhere, a command can ask for the secret. The guide of `ehosctl server` has
[the command for the passphrase](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server.md#give-the-state-passphrase).
[Install EHOS](#3--install-ehos) has the command for the token.

### Who owns the installation

The company that uses the installation owns it. Whoever controls the cloud account controls the
server, so the company owns the cloud account too. Set up the account this way before you make the
server:

1. The company makes the cloud account or the project, and pays for it. At least two people of the
   company have the owner role of the provider, each with two-factor authentication (2FA). Then the company does
   not lose the installation if it loses one person or one password.
2. Only people of the company have a role that changes the roles in the account. The company that
   builds the installation never gets such a role: with it, the builder can lock the owner out.
   Such a role is any role that may change who holds a role, or act as someone who may. These
   are examples, not a complete list:
   - On GCP: a role that may set the IAM policy of the project, or of a folder or the organization
     above it (`setIamPolicy`). Owner, `roles/resourcemanager.projectIamAdmin`,
     `roles/resourcemanager.folderIamAdmin` and `roles/iam.securityAdmin` are such roles.
     `roles/iam.roleAdmin` can add that permission to a custom role.
   - On GCP: a role that may act as a service account with such a role, or make a key for it.
     `roles/iam.serviceAccountTokenCreator` and `roles/iam.serviceAccountKeyAdmin` are such roles.
   - On Oracle Cloud: membership of the group `Administrators`. An administrator role of the
     identity domain, such as User Administrator, also changes the members of a group.
   - On Oracle Cloud: a group whose policy may use or manage users, groups, policies or dynamic
     groups, or manage all resources, in the tenancy.
3. The company gives each installation administrator, the builder included, a sign-in of their
   own, with the role that `ehosctl server` needs. On GCP, this is `roles/compute.admin` on the
   project. The company removes the sign-in when the person leaves.

**A role that may change the instance or read its disk is root.** With such a role, a person can
put a key or a script on the server, or read every secret from a copy of the disk. Give such roles
to installation administrators only. These are examples, not a complete list:

- On GCP: a role that may change the metadata of the instance (`compute.instances.setMetadata`),
  such as `roles/compute.admin`, `roles/compute.instanceAdmin.v1` or Editor.
- On GCP: a role that may change the metadata of the project
  (`compute.projects.setCommonInstanceMetadata`). A startup script there runs as root on the
  server.
- On GCP: a role that may read the disk by any path: a snapshot, an image, a machine image, a
  clone, or the disk attached to another instance.
- On Oracle Cloud: a policy that may update the instance (`use instances`), connect to its
  console, or run commands on it.
- On Oracle Cloud: a policy that may read the boot volume by any path: a backup, a clone, a
  custom image, or the volume attached to another instance.
- On Oracle Cloud: a policy that gives a dynamic group one of these rights. Whoever controls an
  instance in that group has the right too.

If the server runs in an account of the builder, the builder controls it. To move the installation
to an account of the company, make a new server there. A new server does not keep the databases of
the old one yet (#249).

#### The recovery kit

With the recovery kit, the company can change the server when no installation administrator is left.
It can also open its backups after the server is lost. The company keeps it in a
password manager of its own, apart from the password manager that the installation administrators
share:

- the file that `ehosctl server recovery-kit` writes, with the passphrase of the file beside it;
- if the cluster pulls private images, the sign-in of the machine account and its current token
  ([A token for the cluster](#a-token-for-the-cluster)). The token expires after 90 days, and only
  the machine account can make the next one.

The file is encrypted with its passphrase. It holds:

- a copy of `~/.ehos/<installation>/`, with the state of the server, but not its recovery kits;
- the state passphrase;
- the key of OpenBao ([Backing up and restoring OpenBao](#backing-up-and-restoring-openbao));
- the 2FA key
  ([Back up the 2FA key](#back-up-the-2fa-key)).

The file does not hold the sign-in and the token of the machine account. It does not hold a snapshot
of OpenBao or a copy of a database either.

The command needs `ehosctl` 0.79.0 or later, and EHOS 0.48.0 or later on the server. For an earlier
EHOS, first do
[Back up the key of OpenBao before EHOS 0.48.0](#back-up-the-key-of-openbao-before-ehos-0480).

The installation administrator who owns the state writes the file, after the first `ehosctl install`:

1. Set the state passphrase in `EHOS_STATE_PASSPHRASE`, as for `ehosctl server up`. The command
   writes the file in `~/.ehos/<installation>/recovery-kits/`, a folder that only you can open.
   An `ehosctl` before 0.79.0 writes it in the current directory, which can be a Git repository:
   update `ehosctl` first. A commit can publish the file, and the history keeps it. Open the
   tunnel, and write the file:

   ```bash
   ehosctl server tunnel --installation <installation>
   ehosctl server recovery-kit --installation <installation>
   ```

   age asks for the passphrase of the file. If you give none, age makes one and prints it. The
   command writes `ehos-<installation>-recovery-kit-<date>.age`. It prints the path of the file and
   which keys the file holds. It writes no unencrypted key to the disk. For a second file on one
   day, give another path with `--output`, outside a Git repository.
2. Give the file to the company. Tell the company the passphrase over another channel.
3. The company opens the file once, to test the passphrase: `age -d <file> > /dev/null`.
4. Remove the file from your computer. The state passphrase in the file opens the copies of
   the database that `ehosctl server backup` keeps on your computer.

Write a new file:

- after each `ehosctl server up`, `ehosctl server allow` and `ehosctl server admin remove`, which can
  change the state of the server. Each of them says so when it succeeds;
- after the key of OpenBao or the 2FA key changes.

Keep the old file and its passphrase as long as older snapshots of OpenBao or older copies of the
database. The old file can hold the only copy of a key or of a state passphrase that they
need. Keep a copy of a key that a person made by hand as long, for the same reason.

`ehosctl server status`, `ehosctl install` and `ehosctl upgrade` warn when the cluster uses other
keys than the last file holds. They also warn when the cluster has no record of a file. `status`
gives the date of the last file.

> **No warning does not mean that the recovery kit is current.** `ehosctl` compares only the keys. It
> does not see that the state of the server changed after the last file.

If the keys differ and nobody changed a key on purpose, do not restart OpenBao or EHOS. The recovery
kit can hold the only copy of the right key.
[Writing the recovery kit of an installation](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-recovery-kit.md#what-do-i-do-when-the-keys-differ)
says what to do then.

The recovery kit holds no SSH key and no kubeconfig. The company makes an SSH key when it needs
one. `ehosctl server tunnel` gives each installation administrator a certificate of their own.
After the company gets in with a key of its own, it keeps that key apart from the recovery kit:
the key logs in to the server with `sudo`.

**A copy of the disk reads every secret.** The recovery kit with a snapshot of OpenBao reads every
secret too. Keep the recovery kit apart from the snapshots of OpenBao and from
[the copies of EHOS's database](#copy-the-database-of-ehos). Without a role in the cloud
account or a key on the server, the recovery kit changes nothing on the server.

[Get in when no installation administrator is left](#get-in-when-no-installation-administrator-is-left)
says how the company uses the recovery kit.

### A token for the cluster

The cluster needs a token only for private packages. The packages of EHOS are public. The image of
an application is usually private.

If you set `GHCR_TOKEN`, `ehosctl install` and `upgrade` put it into the cluster. The cluster then
pulls each image with it. If you do not set it, they keep the token that the cluster holds, or
install without one. An `ehosctl` before 0.76.0 always needs `GHCR_TOKEN`. Anyone who may read Secrets in an environment
can read the token. A classic token with `read:packages` reads every package that its account sees,
not only those of EHOS.

Use a token of a machine account, not the token of a person:

1. Make a GitHub account for the installation, such as `ehos-trial-pull`.
2. Give it read access to each package that the installation pulls, and to nothing else. These
   are the private images of the applications. GitHub's
   [access control for packages](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility)
   says how.
3. Sign in as the machine account and make a classic token with `read:packages` only, for 90 days.
4. Keep the token in the password manager that the installation administrators share. Give it
   as `GHCR_TOKEN` to `install` and `upgrade`.
5. Keep the sign-in of the machine account and its current token in the recovery kit of the
   company ([The recovery kit](#the-recovery-kit)).

The token then reads only those packages. It stays valid when a person leaves. When it expires,
the company makes a new one with the sign-in, or lets an installation administrator use the
sign-in for it. An installation administrator then runs `ehosctl install` with the new token
([Looking after it](#looking-after-it)).

#### Remove a token that the cluster does not need

Make sure first that no application of the installation has a private image. Without the token, the
cluster cannot pull a private image again, and a pod that moves or restarts can then stop.

1. Open the tunnel with `ehosctl server tunnel`.
2. Delete the token from the cluster:

   ```bash
   kubectl -n ehos-system delete secret ehos-pull-credential --ignore-not-found
   kubectl -n ehos-data delete secret ehos-pull-credential --ignore-not-found
   ```

3. Run `ehosctl install --version <the version that runs>` without `GHCR_TOKEN`. EHOS then deletes
   the copy of the token in each environment.
4. Revoke the token on GitHub. Remove it from the shared password manager and from the recovery kit.

### A project on GCP

Give the installation a project of its own, so that its costs and its resources are easy to find.
The company that owns the installation makes the project
([Who owns the installation](#who-owns-the-installation)). Make the project, attach billing and turn
on Compute Engine:

```bash
gcloud projects create <project> --organization=<organization id>  # leave out --organization without one
gcloud billing projects link <project> --billing-account=<billing account id>
gcloud services enable compute.googleapis.com orgpolicy.googleapis.com --project=<project>
```

`gcloud organizations list` and `gcloud billing accounts list` give the two ids. Then check two
policies of the organisation:

```bash
gcloud org-policies describe compute.requireOsLogin --project=<project> --effective
gcloud org-policies describe compute.vmExternalIpAccess --project=<project> --effective
```

The first must say `enforce: false`, or answer `NOT_FOUND` when no policy sets it. If it says
`enforce: true`, `up` waits for SSH that never
admits its key. The second must say `allowAll: true`, or name the instance `ehos-<installation>`
under `allowedValues`. If it says `denyAll: true` or names other instances only, the server cannot
have the public address that `up` gives it. If either is wrong, ask an administrator of the
policies of the organisation for an exception for the project. Otherwise, use a project outside
the policy. An organisation can enforce the managed constraints `compute.managed.requireOsLogin`
and `compute.managed.vmExternalIpAccess` in their place: check them the same way. A rule of any of
these policies can have a condition, such as a tag. Then read the rule whose condition matches the
project and the instance `ehos-<installation>`. `up` gives the server no Resource Manager tags,
only a network tag and a label, which such conditions do not read.

## 0 · Check your machine

```bash
ehosctl doctor
```

It names each tool `ehosctl` runs, at the version it pins, and the cloud credentials it sees,
never printing them; it exits 0 when every tool is there and one provider's credentials are.

## 1 · Make the server

```bash
# Oracle
ehosctl server up --provider oci
# AWS, eu-central-1
ehosctl server up --provider aws --aws-profile <profile>
# GCP, europe-west3
ehosctl server up --provider gcp --gcp-project <project>
# OVHcloud, GRA11
ehosctl server up --provider ovh --os-cloud <entry>
```

About four minutes. The server is described by the OpenTofu modules of an EHOS release, checked by
their SHA-256: the newest, or the one `--version` names, kept for the installation from then on. It makes a network of the installation's own, one server and k3s on its first
boot, and admits SSH only from your public addresses, each one that three services saw when asked
twice each:

| Provider | Server | Where to compare the host key it prints |
| --- | --- | --- |
| Oracle | `VM.Standard.A1.Flex`, 2 OCPUs, 12 GB, ARM, with a reserved address | the instance's console history in Oracle's console |
| AWS | EC2 `t4g.large`, 2 vCPUs, 8 GB, ARM, with an Elastic IP | the instance's system log (*Actions*, *Monitor and troubleshoot*) |
| GCP | `e2-standard-2`, 2 vCPUs, 8 GB, x86, with a static address | the instance's serial port output: `gcloud compute instances get-serial-port-output ehos-<installation> --project <project> --zone <zone> \| grep -A4 'BEGIN SSH HOST KEY FINGERPRINTS'` (the first zone of the region, `europe-west3-a`, unless `--region` or `--availability-domain` chose another; `gcloud compute instances list --project <project>` shows it) |
| OVHcloud | `d2-8`, 4 vCores, 8 GB, x86, behind a floating IP and a router of its own | the instance's console log (`openstack console log show ehos-<installation>`) |

`--provider` has no default for a server not made yet: from ehosctl 0.19.0 on, `up` refuses to
make one without it (ehos-tools#343). A server already made keeps its provider, and later
commands need no `--provider`. `--region` chooses another region on AWS, GCP and OVHcloud
(`GRA11` unless given, or `SBG5`, `WAW1` and the others the project offers); on Oracle it is the
profile's. `up` records
where it made the server, the provider, the account and the region, and refuses another on every
later command: another would make a second server and leave the first running unseen. On AWS the
account is pinned by its ID, and on OVHcloud the project by its, checked before every command,
whatever a profile or a `clouds.yaml` entry names later. Choose another `--installation` for
a server elsewhere.

- **"Out of host capacity"** (Oracle), **`InsufficientInstanceCapacity`** (AWS),
  **`ZONE_RESOURCE_POOL_EXHAUSTED`** (GCP) or **"No valid host was found"** (OVHcloud). No machine
  of that shape is free in that zone right now. Run it again later, or with
  `--availability-domain 1` or `2` (not on OVHcloud, whose regions have one zone: another
  `--region` or `--instance-type` there); `up` keeps the one that worked.
- **GCP: `up` waits for SSH that never comes.** An organisation policy that requires OS Login
  (`constraints/compute.requireOsLogin`) overrides the instance's own setting, and the key `up`
  put in its metadata is ignored. Use a project outside that policy; [A project on
  GCP](#a-project-on-gcp) checks it before `up`.
- **SSH times out.** Your public address changed, or your network has two connections to the
  internet and sent SSH from one the services did not see; `up` names the addresses it admitted
  (ehosctl 0.10.0 on, ehos-tools#157). A later `up` keeps the admitted addresses and does not add
  your new one. Run `ehosctl server allow --installation <name>` (ehosctl 0.68.0 or later): it
  gives your entry the public addresses of this computer, and changes nothing else on the server.
  `allow` takes your user name on this computer as the name of the entry. If your entry has
  another name, give it as `--name`: `allow --list` shows the names. If `allow` added a new entry,
  remove your old entry with `allow --remove <name>`, or with its block if it has no name. If your
  network has more addresses, run `curl -4 https://checkip.amazonaws.com` a few times and
  `curl -4 https://ifconfig.me`. Then give each address that you saw as `--address <address>` on
  one `allow`. An address alone is that address, `/32`; a block is `/16` or narrower.
- **`status: error` after the first boot.** cloud-init failed, usually a download; the reason is in
  `/var/log/cloud-init-output.log` on the server. `ehosctl server down` and `up` make it again.

An installation is one company's EHOS: for a client of its own, name it after them, as
`--installation <name>` on `up` and every later command, or once as `EHOSCTL_INSTALLATION`. An
installation's files are in `~/.ehos/<name>`, `~/.ehos/trial` unless named: `--installation`
chooses another installation, as do
`EHOSCTL_INSTALLATION` and the current one (`ehosctl installations use`). Run one `ehosctl server`
command at a time (ehos-tools#155). A server made with `mix ehos.server` before Stage 13 is read
from its files as it is. `ehosctl server status` reports the provider's view and the node's CPUs,
memory and load, also with EHOS stopped.

**The server's size** ([D-84](adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md))
is given to `up` in the provider's terms: `--ocpus` and `--memory-gb` on Oracle (2 and
12 unless given, 1 to 64 GB per OCPU), `--instance-type` on AWS (an arm64 type, `t4g.large` unless
given), on GCP (an E2, N1, N2, N2D, T2D, C2, C2D, C3 or C3D machine type, `e2-standard-2`
unless given) and on OVHcloud (an x86 flavor, `d2-8` unless given; `b3-8` for a general-purpose
one of the same memory). OVHcloud's classic flavors grow only: OpenStack refuses one with a
smaller disk before it stops the server. `up` keeps a size it was given until it is given another, as it keeps the
availability domain. Another size on a server that exists is changed in place: the server restarts, so its applications are down for a few
minutes, and its disk and address stay. A size that would replace the server instead is refused
without `--replace`. A resize the provider refuses after stopping the server, such as a type the
zone does not offer, can leave it stopped: start it in the provider's console, or run `up` again
with the size it had.

**The smallest server** has 2 CPUs and 4952 MiB of memory
([D-241](adr/0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md)).
The memory is what the server reports, which is less than the size the provider sells: a server
sold as 5 GB is too small. Every size that `up` takes by default is above this minimum. The number
comes from a measurement of EHOS with one small application, in production and in one ephemeral
environment, with 30% added. At this size, little memory is left for more pods. Add memory in these
cases:

- For each ephemeral environment that you keep above one, add 220 MiB.
- If your application requests more than 240 MiB in an environment, add the difference for each
  environment.
- For each application above one, add the memory that it requests in each environment.

A server made with the modules of EHOS 0.47.0 or later reserves 1 GiB of its memory for k3s
and the system. The minimum includes the reserve. The scheduler does not give this memory to pods.
The reserve does not limit k3s, which can use more. If your server runs without
the reserve and the eviction threshold below, see
[Reserve memory for k3s on a server that runs](#reserve-memory-for-k3s-on-a-server-that-runs).

**If memory runs low, k3s evicts pods.** This applies to a server made with the modules of this EHOS
release or later, and to one with the settings
[added by hand](#reserve-memory-for-k3s-on-a-server-that-runs). k3s evicts in two cases: less than 100 MiB is available on the
server, or all pods together use more than the server gives to pods (`ALLOCATABLE`).

- k3s first evicts a pod that uses more memory than it requests. The pod has 1 second to stop,
  so its open connections break. `kubectl describe pod` shows its reason as `Evicted`.
- For at least 5 minutes after that, the server starts a new pod only if the pod requests memory or CPU.
  EHOS's own pods do, and an application takes the default of its environment. `kubectl describe nodes`
  shows `MemoryPressure` as `True` for that time.
- While `MemoryPressure` is `True`, k3s cannot make or remove a volume, because its own pod for that has
  no request. Wait until it is `False` before you install or upgrade EHOS.
- An application that fills the memory again after it starts is evicted again. This repeats until you
  correct the application, or set the memory that it needs as `needs.compute.memory` in its `ehos.yaml`.
  k3s keeps at most about 200 pods that have ended, and removes the evicted ones first.
- If the use of memory grows fast, the kernel can stop a process in a pod before k3s acts.

**A second installation in the same account** takes another `--installation`: its server, network, key
pair and files are its own, and its tunnel takes the first port from 16443 that no other
installation's open tunnel holds. Oracle's Always Free tier covers 2 OCPUs and 12 GB across the
whole tenancy, which is one installation, since each needs 2 CPUs: EHOS's own pods request about
one CPU, so on a server with 1 OCPU an application's grants Job and rollouts can wait for good, and
`ehosctl install` warns of it (#892,
[D-138](adr/0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md)).
A second installation is billed beyond the free tier on a Pay As You Go account. Two
installations in one account have not been run yet (#253).

## 2 · Open the tunnel

```bash
EHOS_STATE_PASSPHRASE="$(security find-generic-password -s ehos-state-trial -w)" ehosctl server tunnel
```

The tunnel reads where the server is from the installation's state, so it needs the state
passphrase, as `up` does. The server's Kubernetes API is never open to the internet. The tunnel brings it to
`127.0.0.1:16443` (or, while another installation's tunnel holds that, the next port; `--port`
chooses one) and writes `~/.ehos/trial/kubeconfig` with the context `ehos-trial`. It closes
when the server restarts, your address changes or the workstation sleeps: run it again. Check it
with `KUBECONFIG=~/.ehos/trial/kubeconfig kubectl --context ehos-trial get nodes`.

- If `up` was given `--ssh-key`, give the same key to every later `ehosctl server` command but
  `invite` and `recovery-kit`, and to `install` or `upgrade` with `--switch-traefik`. Without it,
  each tries `~/.ssh/ehos_oci`: SSH answers `Permission denied (publickey)`. A later `up` without it
  asks for that key on the server: on GCP it puts that key in place of yours, and elsewhere it plans
  to make the server again, which `up` refuses without `--replace` (ehos-tools#656).
- If no `kubectl` is on your path, use the one `ehosctl` runs: `mise x kubectl@<version> --
  kubectl …`, with the version `ehosctl doctor` names. The same applies to every `kubectl` line in
  this guide.

## 3 · Install EHOS

> **EHOS 0.29.0 and later need `ehosctl` 0.41.0 or later.** Check with `ehosctl --version` before
> you install or upgrade. From 0.29.0, the keeper of the databases runs in the namespace
> `ehos-data` and downloads the image of EHOS with the pull credential there. An older `ehosctl`
> does not put the pull credential in that namespace, or Helm refuses the namespace. The
> installation then stops while Helm waits for the keeper.

```bash
# the newest release
ehosctl install
# another
ehosctl install --version 0.50.0
```

If an application has a private image, give the token of the cluster in the same command
([A token for the cluster](#a-token-for-the-cluster)). You can also give it later, with another
`ehosctl install`:

```bash
GHCR_TOKEN="$(security find-generic-password -s ehos-ghcr-token -w)" ehosctl install
```

If the token is not in the keychain, use this command. If you gave options to `ehosctl install`, such
as `--version`, add them here too. Paste the command. If `GitHub token:` does not show, press Enter.
When it shows, paste the token, then press Enter. The terminal does not show the token, and the
shell does not keep it in its history:

```bash
(unset v; set +ax; printf 'GitHub token: ' && IFS= read -rs v && echo && [ -n "$v" ] && GHCR_TOKEN="$v" ehosctl install)
```

If the token is empty, `ehosctl install` does not start: run the command again.

The install takes about three minutes. It reads the release's `release.json`, which names its image and its chart,
each by digest, so no digest is copied by hand. It installs CloudNativePG, cert-manager and
trust-manager, the installation's own certificate authority, and EHOS from that release. The console
then answers at `https://ehos.<a-b-c-d>.sslip.io`, your server's address with dashes.

- Give `~/.ehos/trial/ca.crt` to everyone who signs in from a terminal, with its fingerprint
  (`openssl x509 -noout -fingerprint -sha256 -in ~/.ehos/trial/ca.crt`) sent over another channel,
  so they can check they have the right one.
- Write the recovery kit of the company ([The recovery kit](#the-recovery-kit)). Until then, the
  keys of the installation are on the server alone.
- Its certificate comes from the installation's CA, in `~/.ehos/trial/ca.crt`: trust it in one
  browser that keeps certificates of its own, such as Firefox, rather than in the whole system,
  since whoever holds the CA's key could pass for any name under the installation's host to
  whatever trusts it; or click through
  the browser's warning, on a network you trust. `ehosctl login` opens the default browser and
  prints the address it opened, for the browser that trusts the CA when that is another one. A
  made-again server has a new CA.
- What runs is recorded in the cluster. `install` of the version that runs installs it again,
  which changes nothing; another version is `upgrade`'s ([Looking after it](#looking-after-it)).
- The installation is kept in `ehosctl`'s configuration with the console's address and its CA, so
  `ehosctl login --installation trial` signs you in with nothing more.
- `--host` gives the console another name, if you have a DNS record for the server; its
  certificate still comes from the installation's CA, unless you install with public certificates
  ([below](#install-with-public-certificates)).
- `--sign-in-absolute` and `--sign-in-idle` (`ehosctl` 0.14 and later) set how long a person's
  sign-in to an application lasts, in hours or days: from the moment they signed in at EHOS,
  however active, and unused
  ([D-113](adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md)).
  Without them, 12 hours and 1 hour. An installation whose applications are opened from a phone a
  few times a month takes longer ones, such as `--sign-in-absolute 30d --sign-in-idle 14d`.
  - Disabling a person, or removing their last role in an application, still ends their sign-in to
    it at its next renewal, within ten minutes.
  - The absolute limit counts from the sign-in at EHOS. A session of the console ends 14 days
    after its sign-in, or at the absolute limit when that is longer, and its open pages close then.
    Until then, a console left signed in on a shared computer signs whoever uses it in to every
    application, without the password.
  - Raise them only once every application runs `eh_os_contract_auth` 0.4.0 or later, or any
    `ehos_contract_auth`. Both ask EHOS for no sign-in older than their own limit. An earlier
    version, past twelve hours, sends the person between itself and EHOS without end.
  - `upgrade` keeps the values it finds unless given others. A change restarts every application;
    a lower idle limit reaches a refresh token at its next renewal.
  - They are the chart's `governance.signIn.absolute` and `idle`.
- `--smtp-host` and `--mail-from` (`ehosctl` 0.16 and later) give EHOS the SMTP server it sends
  mail through and the address it sends from
  ([D-36](adr/0036-mail-over-verified-smtp.md)), so the console's invitations, and the sign-in links
  people ask for on its login page, arrive by email. Without them it sends none, and says so.
  - `--smtp-port` is 587 for STARTTLS unless given, 465 for TLS from the first byte; TLS is always
    on, and the server's certificate and name are verified.
  - `--smtp-username` is the user it authenticates as. Its password is read from `SMTP_PASSWORD`
    alone, never an option, and kept in the Secret `ehos-smtp` in `ehos-system`. A new one
    restarts the governance plane, which reads it when it starts. A later run without it keeps
    that one, but only for the host and user it was given for.
  - Any transactional provider that offers SMTP will do (Postmark, Mailgun, Amazon SES, Oracle's
    Email Delivery, a Google Workspace relay). The sender's domain needs the SPF and DKIM records the
    provider gives, or the mail is taken for spam. Oracle blocks port 25 out of its servers; 587 and
    465 are open.
  - `upgrade` keeps the server it finds unless given other values; `--no-mail` stops sending.
    Settings made by hand with Helm are not kept or dropped without a word: `--smtp-host` and
    `--mail-from` replace them.
  - They are the chart's `governance.mail.from` and `governance.mail.smtp`.
  - **Applications' mail** (EHOS 0.20.0 and later,
    [D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md))
    leaves through the same server and from the same `--mail-from`, under the application's name,
    with the headers `X-EHOS-Application` and `X-EHOS-Environment` in the message. Nothing is sent
    until someone who holds `ehos.mail.manage` at the platform agrees, per application and
    environment, on the Installation page or with `ehosctl mail agree` (`ehosctl` 0.27 and later,
    [the agreements API](agreements-api.md#mail-d-140)). Where a relay admits only the company's own
    recipients, it refuses what an application agreed `external` writes to anyone else; a Google
    Workspace relay that admits the server by its address sends to both. An application agreed
    `external` can send what it holds to anyone under the company's address
    ([what that does not protect against](architecture/authority/application-mail.md#what-it-does-not-protect-against)).
  - **A relay that admits the server by its address** admits whatever leaves from it, an
    application's own connection included: an application that names the relay's host under
    `needs.egress` sends through it as anyone in the company's domain, around its mail agreement
    (#984). Where applications other than the company's own run, give EHOS a relay user and
    password, have the relay require it rather than admit the server by its address, and never
    approve a deployment whose `needs.egress` names the relay's host
    ([D-141](adr/0141-ehos-asks-an-installation-to-authenticate-to-its-mail-relay-and-a-deployment-s-review-says-when-a-host-it-reaches-is-that-relay-rather-than-refusing-it.md)).
  - EHOS reaches the server directly, on its port, which its network rule opens to every public
    address, since a relay such as Google's publishes none of its own; the chart's
    `governance.egress.smtp.cidrs` narrows it to the server's addresses where they are known, and
    must name them for a server on a private address, which is not reached otherwise. Over HTTPS,
    EHOS reaches only named hosts outside the cluster, through a proxy of its own: GitHub's token
    host, by default the hosts of the known AI assistants and the license server
    ([D-125](adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)),
    and `github.com` and `api.github.com` when the installation has a GitHub App (below).
- `--github-app` registers a GitHub App for the installation, so that each developer links their
  own GitHub account by signing in with GitHub
  ([D-222](adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)).
  A run of GitHub Actions deploys for a person only through a linked account
  ([Deploy an application](#6--deploy-an-application)). It needs EHOS 0.41.0 or later.
  - `ehosctl` opens GitHub in the browser, and you confirm the app there. GitHub makes the app
    under your account, or under the organization that `--github-app-owner` names.
  - With `--github-app-owner` (`ehosctl` 0.72.0 and later), EHOS 0.42.0 and later allow the images
    under `ghcr.io/<organization>/` in every environment, with no `--allowed-image-prefix` for them
    ([D-237](adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)).
    An app under your own account adds no prefix. Later upgrades keep the organization.
  - Run `install` and `upgrade` with `ehosctl` 0.72.0 or later. An earlier `ehosctl` drops the
    organization, and does not keep its prefix. If no other allowed image prefix holds the image of
    a pod that replaces a running one, EHOS then refuses that pod.
  - A new app of another owner can replace the app, or you can move to an EHOS before 0.42.0. Then
    `ehosctl` adds the old owner's prefix to the allowed image prefixes, so running applications
    keep their images. `ehosctl` prints the command that removes the prefix. Until you remove it,
    every image under that prefix can run in every environment, also after someone else takes the
    name on GitHub.
  - If the organization changes its name on GitHub, register a new app under the new name with
    `ehosctl upgrade --github-app --github-app-owner <new name>`. EHOS does not see the rename, and
    `ehosctl` cannot remove the owner's prefix alone. The new app moves the old prefix, and `ehosctl`
    prints the command that removes it. Until then, every image under the old name can run in every
    environment.
  - The app asks for no permission and gets no access to a repository. Its one callback URL is
    the console's `/github-accounts/callback`.
  - `ehosctl` keeps the app's client id as the chart's `governance.github.app.clientId`, and its
    client secret in the Secret `ehos-github-app` in `ehos-system`. It keeps nothing else that
    GitHub returns.
  - Without an app, no person can link a GitHub account. The console's **GitHub accounts** page and
    `ehosctl github link` say so, and trusting a repository warns. Run
    `ehosctl upgrade --github-app` to add one later.
  - The accounts that people linked before the app keep deploying until the app answers for the
    first time. Then EHOS removes them, and their people link them again by signing in.
- `--four-eyes` (`ehosctl` 0.17 and later) keeps whoever deployed a candidate or asked for its
  promotion from approving that promotion, for an installation of several people
  ([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md),
  [Who approves](#6--deploy-an-application)). Without it, a new installation runs without four
  eyes and each approval is recorded as a self-approval
  ([D-128](adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
  `upgrade`, and an `install` over an earlier one, keep what they find, a value set by hand with
  Helm included, and an installation made before EHOS 0.14.0 keeps the four eyes it ran with;
  `--no-four-eyes` turns them off. It is the chart's `governance.promotion.fourEyes`; installed
  with Argo CD or `helm template`, which do not read the cluster, give it, since without it four
  eyes is on.

  ```bash
  SMTP_PASSWORD="$(security find-generic-password -s ehos-smtp -w)" ehosctl upgrade \
    --installation trial --smtp-host smtp.example.com --smtp-username ehos --mail-from ehos@example.com
  ```

### Install with public certificates

An installation with public certificates gets the certificate of the console and of each
application's address from Let's Encrypt, which every browser trusts. People see no warning and
trust no CA of the installation. It needs `ehosctl` 0.37 and EHOS 0.27 or later. It also needs
a host of your company's own, such as `ehos.client.example`, and seven DNS records in its DNS
([D-158](adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)).

1. Make the server with port 53 open. Let's Encrypt asks acme-dns, a small DNS server on the
   server, for the record that proves the console's host is yours. Only the server modules of
   EHOS 0.27.0 and later open the port.

   ```bash
   ehosctl server up --provider oci --public-certificates
   ```

   If an earlier release made the server, its modules keep port 53 closed. Move the server to
   the modules of 0.27.0 or later. Give the release that you install, such as 0.28.0:

   ```bash
   ehosctl server up --public-certificates --version 0.28.0
   ```

2. Install. `install` installs the prerequisites and acme-dns, makes the two Let's Encrypt
   accounts, and stops. It prints the seven records with their values.

   ```bash
   ehosctl install --host ehos.client.example --public-certificates
   ```

3. Make the seven records at your DNS provider, as the next section says.
4. Run the same command again, after you made all seven. `install` asks the name servers of your
   zone for each record. If one is missing or wrong, it says what to change, and installs nothing.
   If each is correct, it installs EHOS with certificates from Let's Encrypt.

The result: the console answers at `https://ehos.client.example` with no warning.
`~/.ehos/trial/ca.crt` then holds Let's Encrypt's roots, ISRG Root X1 and X2. The CI that
`ehos_app` generates needs no CA: leave the repository variable `EHOSCTL_CA_PEM` empty. Give another
pipeline that runs `ehosctl` the file as `EHOSCTL_CA_FILE`.

- A later `install` or `upgrade` keeps the public certificates without the flag. It keeps
  acme-dns's account and the two account keys, because your records name them. If a record
  changed, it shows a warning and continues.
- `install` refuses a host under sslip.io, and a registered domain such as `client.example`.
  Give a host under your domain.
- An installation that runs with its own CA moves to public certificates with the same command:
  [Move an installation to public certificates](#move-an-installation-to-public-certificates).
- Every address of an application, ephemeral environments included, is in the public
  Certificate Transparency logs within minutes, where anyone can read it.
- Let's Encrypt issues at most 50 certificates in a week for one registered domain, shared with
  the other certificates of your company. Each address of each environment is one certificate.
- An administrator cannot remove the finalizer of an ACME order or challenge of either account by
  hand. The admission policy refuses it, so that only cert-manager changes them.

### Make the DNS records for public certificates

`install` prints the seven records with the values of your installation. The values are the same at
every DNS provider. Only the form that a provider takes them in is different. This example is for
the host `ehos.client.example` in the zone `client.example`, on a server at `203.0.113.10`:

| Name | Type | Value | What it is for |
| --- | --- | --- | --- |
| `ehos.client.example` | `A` | `203.0.113.10` | Sends the console's host to the server. |
| `*.ehos.client.example` | `A` | `203.0.113.10` | Sends the address of each application to the server. |
| `_acme-dns.ehos.client.example` | `NS` | `ehos.client.example.` | Lets acme-dns on the server answer for the console's DNS challenge. |
| `_acme-challenge.ehos.client.example` | `CNAME` | `<id>._acme-dns.ehos.client.example.` | Points Let's Encrypt to the record that acme-dns writes for the console. |
| `ehos.client.example` | `CAA` | `0 issue "letsencrypt.org; accounturi=<console account>; validationmethods=dns-01"` | Lets only the console's account get a certificate for the console's host. |
| `ehos.client.example` | `CAA` | `0 issuewild ";"` | Lets no account get a wildcard certificate for the console's host. |
| `*.ehos.client.example` | `CAA` | `0 issue "letsencrypt.org; accounturi=<addresses account>; validationmethods=http-01"` | Lets only the addresses' account get a certificate for an application's address. |

Copy `<id>` and the two account URIs from what `install` printed. Use a short TTL, such as
300 seconds, until `install` finds every record.

If your team keeps the zone in Terraform or OpenTofu:

- Add the records in a change between the two runs of `install`. The values are known only after
  the first run.
- Give the two `CAA` records of the host as one record set with two values, if your provider holds
  one record set for each name and type. Cloud DNS and Route 53 do.

After the install, the console shows the same records under **Installation**, **DNS records**, with
a button that copies each value and a tab for each provider below. EHOS checks the records at your
name servers each day. If a record changes, the page shows its state and what to change. Select
**Check records now** to check them at once.

Do not make other records under the host. A record of its own, such as `edge.ehos.client.example`,
replaces the wildcard for that name: `install` refuses a record at `edge.<host>`, and warns of the
others. Do not make an `AAAA` record: the server answers on its IPv4 address only. Do not add
another `CAA` record at the two names: Let's Encrypt then follows that one too.

#### Route 53

1. Open the hosted zone of `client.example`.
2. Create each record. In **Record name**, type the part before the zone: `ehos`, `*.ehos`,
   `_acme-dns.ehos`, `_acme-challenge.ehos`. Route 53 adds `.client.example`.
3. Type the value as `install` printed it. Route 53 takes the trailing dot of a name, and takes
   the `CAA` value as one line, with the quotes.

With the AWS CLI, give the full name, such as `_acme-dns.ehos.client.example.`.

#### Cloud DNS

1. Open the zone of `client.example`.
2. Add each record set. In **DNS name**, type the part before the zone. Cloud DNS adds the zone.
3. Give each name in a value with its trailing dot, such as `ehos.client.example.`. Give the `CAA`
   value as one line, with the quotes.

With `gcloud dns record-sets create`, give the full name with its trailing dot, and the value in
`--rrdatas`.

#### Cloudflare

1. Open **DNS** of `client.example`.
2. Add each record. In **Name**, type the part before the zone: `ehos`, `*.ehos`, `_acme-dns.ehos`,
   `_acme-challenge.ehos`.
3. Set **Proxy status** of the two `A` records to **DNS only**. The proxy of Cloudflare ends TLS
   with a certificate of its own, and the server never gets the requests that Let's Encrypt sends.
4. Give a `CAA` record its three fields: the flags `0`, the tag (`issue` or `issuewild`), and the
   text between the quotes, without the quotes.

While Universal SSL is on for the zone, Cloudflare answers a `CAA` question with records of its
own, in place of yours
([CVE-2026-14440](https://nvd.nist.gov/vuln/detail/CVE-2026-14440)). `install` then says that a
name has another `CAA` record. Give the host a zone of its own at another provider, with an `NS`
record for `ehos.client.example` in your Cloudflare zone, and make the seven records in that zone,
with `@` for the host and `*` for its wildcard. Turn off Universal SSL only if no proxied
site in the zone needs its certificates: Cloudflare then removes them, and those sites stop
taking new HTTPS connections.

#### GoDaddy

1. In your Domain Portfolio, open `client.example`, then **DNS**.
2. Select **Add New Record** for each record. In **Name**, type the part before the zone: `ehos`,
   `*.ehos`, `_acme-dns.ehos`, `_acme-challenge.ehos`. GoDaddy adds `.client.example`.
3. Type the value of an `A`, `NS` or `CNAME` record as `install` printed it, without the trailing
   dot of a name.
4. For a `CAA` record, paste the value as `install` printed it into **CAA RDATA**. GoDaddy fills
   in the flag, the tag, the domain and the parameters from it.

#### Another DNS provider

- **The name.** If the provider adds the zone to the name, type the part before the zone, such as
  `_acme-dns.ehos`. If it takes the full name, type `_acme-dns.ehos.client.example`.
- **The trailing dot.** A value that is a name, of the `NS` and the `CNAME` record, ends with a
  dot when the provider takes full names. Without the dot, some providers add the zone again, and
  the value becomes `ehos.client.example.client.example`. `install` then says the value is wrong.
- **The `CAA` value.** If the provider takes one line, type it as `install` printed it. If it takes
  three fields, type `0`, the tag (`issue` or `issuewild`), and the text between the quotes.
- **No `CAA` record.** `install` cannot continue without the three `CAA` records. Give the host a
  zone of its own at a provider that takes them. An `NS` record for `ehos.client.example` in your
  zone sends the host there; make the seven records in the new zone. Or move the DNS of the domain.
- **No `NS` record under the zone.** acme-dns cannot answer for the console without it. Move the
  DNS of the domain to a provider that takes it, such as the three above.

### Move an installation to public certificates

An installation that runs at `ehos.<a-b-c-d>.sslip.io` with its own CA can move to a host of your
company's own, under certificates from Let's Encrypt. It keeps its applications, environments and
people. Do the move one time, before your company's people use the installation. It needs
`ehosctl` 0.37 and EHOS 0.27 or later.

The move has these consequences:

- Each person must sign in again at the new host, because EHOS names the new host in each
  credential that it issues.
- Each application rolls out one time, with the new address of EHOS. Its code does not change.
- Links to the old host stop. Each address of an application moves under the new host.
- Each passkey stops working. A browser uses a passkey only at the host that it was made for.
  After the move, each person adds a new passkey on the tab 2FA of their account, and
  removes the old one.
- EHOS removes the CA of the installation and its key.

Before you start:

- Remove each domain that is mapped to an application. `install` refuses the move while one is
  mapped.
- Tell each person who has passkeys and no authenticator app to add an authenticator app, or to
  keep their recovery codes. Without one of them, that person cannot sign in after the
  move. A person who manages people can then reset the 2FA of that person.
- Remove ephemeral environments that you do not need. Let's Encrypt issues at most 50
  certificates in a week for one registered domain, and each address needs one. `install` refuses
  the move above that limit. Your company's other certificates under that domain count too.
- Make sure port 53 of the server is open: `ehosctl server up --public-certificates`. If an EHOS
  release before 0.27.0 made the server, add `--version` with 0.27.0 or later. The modules of an
  earlier release keep port 53 closed.

1. Run `install` with the new host. It installs acme-dns, makes the two Let's Encrypt accounts,
   prints the seven records, and stops. EHOS continues to answer at the old host.

   ```bash
   ehosctl install --host ehos.client.example --public-certificates
   ```

2. Make the seven records, as [the section above](#make-the-dns-records-for-public-certificates)
   says.
3. Run the same command again. `install` checks the records, then asks Let's Encrypt for the
   certificate of the console at the new host. EHOS continues to answer at the old host while it
   waits, for at most 10 minutes.
4. When the certificate is issued, `install` moves EHOS to the new host and removes the old CA.
   Then it waits for at most 15 minutes for the certificates of the addresses.

The result: the console answers at `https://ehos.client.example` with no warning. `install` lists
each address that does not have its certificate yet. cert-manager continues to ask for it.

If Let's Encrypt does not issue the certificate of the console in 10 minutes, `install` stops and
says why. Nothing that people use changes: EHOS answers at the old host with its own CA. Correct
the records, then run the command again.

After the move, do these steps in this order:

1. Give each repository of an application the new address, and delete its CA. The CI that
   `ehos_app` generates reads the repository variables `EHOSCTL_URL` and `EHOSCTL_CA_PEM`. The
   runner of GitHub trusts Let's Encrypt, and the old CA no longer verifies the console.

   ```bash
   gh variable set EHOSCTL_URL --repo <owner>/<repository> --body https://ehos.client.example
   gh variable delete EHOSCTL_CA_PEM --repo <owner>/<repository>
   ```

   `install` prints these commands when the move ends. `ehosctl trusts list --app <application>`
   lists the repositories that EHOS trusts for an application. Give another pipeline that runs
   `ehosctl` the new `EHOSCTL_URL`, and the contents of `~/.ehos/trial/ca.crt` as
   `EHOSCTL_CA_FILE`.
2. Remove the old CA from each device that trusts it. The CA no longer signs anything, and its key
   is gone.
3. Tell your company's people the new address of the console and of each application.

If the installation runs with its own CA at a host of your company's own already, give that host.
The move is the same, but the host does not change, so nobody signs in again and the links keep
their addresses. Delete the variable `EHOSCTL_CA_PEM` of each repository, and give another
pipeline the new `EHOSCTL_CA_FILE`: the old CA no longer verifies the console.

A move from public certificates to another host is not possible yet.

### Map a domain to an application

A domain of your company can show a production application in place of its own address. For
example, your company's people open `ledger.client.example` in place of
`ledger.production.ehos.client.example`. The installation needs public certificates, and the
installation administrator lists the domains of the company that EHOS may map.

1. Give the domains to `upgrade` with `--allowed-domain`, one time for each domain. EHOS then maps
   names under them only. The domains that you give replace the list: give each domain that you
   keep. A later `install` or `upgrade` keeps the list. This needs `ehosctl` 0.39.0 or later.

   ```bash
   ehosctl upgrade --allowed-domain client.example
   ```

   If EHOS runs the newest release already, `upgrade` changes nothing, and prints the `install`
   command that applies the domains. Run that command.

2. In the console, open the application, then **Domains**. This needs the role
   `ehos.administrator`. The domains of all applications are under **Installation**, then
   **Domains**.
3. Select **Map a domain**, type the domain, choose the production environment, and select **Map
   domain**. Or map it with `ehosctl`. The name of the application is the name that
   `ehosctl apps` shows, such as `ledger`.

   ```bash
   ehosctl domains map --app ledger --env production ledger.client.example
   ```

4. Make the CNAME record that the page of the domain, or `ehosctl domains show <domain>`, shows at
   the DNS provider of the domain. Choose your provider on the page to see how it takes the name
   and the value. If your team keeps the zone in Terraform or OpenTofu, add the record after you
   map the domain: EHOS gives its value only then.

The result: EHOS checks the record at the name servers of the domain. If the record is not
correct, the page says what to change. The state of the mapping then changes:

1. **Waiting for DNS**: EHOS checks the record until it is correct.
2. **Issuing**: EHOS gives the domain to the cluster, and Let's Encrypt issues its certificate.
3. **Switching**: EHOS checks the record again, accepts sign-ins at the domain, and moves the
   application to the domain.
4. **Active**: the application answers at the domain alone. Its own address stops.

A mapping of another public entry goes from **Issuing** to **Active**, and the entry keeps its own
address. If Let's Encrypt does not issue the certificate, the mapping is **Failed** and the page
gives the reason. Remove the mapping, correct the cause, and map the domain again.

EHOS checks the record of an active domain every hour. If two checks in a row find another record,
the mapping is **Lost**, and EHOS stops sign-ins at the domain. It is **Active** again after two
correct checks in a row.

Before you map the entry `web`, read the warning of the form. It lists the applications that get
credentials for this application at its own address. That address stops when the domain shows the
application.

To remove a mapping, open the page of the domain and select **Remove mapping**. If the
application answers at the domain, EHOS first moves it back to its own address, and the state is
**Removing** until then. If the last deployment of the application failed in its rollout, the move
waits for the next deployment. When the mapping is gone from the list, delete the CNAME record at
your DNS provider.

### How many connections the server accepts

The ingress controller limits the connections that clients keep open, so that it stays within its
memory. An `ehosctl` of 0.72.0 or later sets these limits at each install and upgrade:

| Port | Connections from one client address | Connections from all addresses together |
| --- | --- | --- |
| 443 (HTTPS) | 64 | 280 |
| 80 (HTTP) | 16 | 64 |

A browser tab with the console keeps about 2 connections open, so the server serves about 100 to
150 people at once. The ingress controller closes a connection past a limit at once, and writes
the client's address in its log. `ehosctl server status` shows how many connections it refused in
the last hour, and the last address. A refusal from `127.0.0.1` means that all addresses together
held the most.

If clients reach EHOS through one address, list that address:

- a proxy or a load balancer in front of the server that hides the clients' addresses;
- an office whose people reach the internet through one address.

```bash
ehosctl install --ingress-uncapped 203.0.113.7 --ingress-uncapped 198.51.100.0/24
```

`ehosctl upgrade` takes the same options. Each `--ingress-uncapped` takes an IPv4 address or a
range. EHOS keeps the list at later installs and upgrades. A new `--ingress-uncapped` replaces the
whole list, and `--no-ingress-uncapped` removes it. `ehosctl` refuses a range wider than /8, and a
range that holds the addresses of the cluster's pods. On a cluster that does not say the ranges
of its pods, it refuses every address. An address on the list is outside both limits. Its clients can take the ingress
controller past its memory, so list only an address that you control.

The limits do not stop an attack from many addresses. While the connections of all addresses
together are at their limit, the ingress controller refuses every new client, also the people who
use EHOS. Only protection in front of the server stops such an attack: the cloud provider's
protection, or a service of its own.

The limits hold between reloads of the ingress controller's configuration. The ingress controller
reloads when a route or its pods change, for example when an application deploys. After a reload
it counts again from zero, while the connections that were open stay open (#2533).

### How many requests an address can send without a sign-in

EHOS counts the requests of each client address that come without a sign-in. Past a limit, it
answers 429, "too many requests", with the time to wait:

| What the address sends | Requests in a minute |
| --- | --- |
| Pages of the console, from a browser that is not signed in | 600 |
| Forms that ask EHOS to mail a link | 30 |
| Requests for the keys that applications verify credentials with | 600 |
| Requests for the schemas | 600 |
| Credentials that EHOS refuses | 600 |

EHOS does not count a person who signed in, or a credential that it accepts. A person who signs in
opens about 10 pages first. So about 60 people behind one address can sign in with a password
during the same minute, and about 30 can ask for a mailed link.

If more people sign in at the same time from one address, list that address in the values of the
chart. Also list each address that you gave to `--ingress-uncapped`:

```yaml
governance:
  ingress:
    uncountedAddresses:
      - 203.0.113.7
      - 198.51.100.0/24
```

`ehosctl upgrade` does not keep this value yet
([#2968](https://github.com/EmpoweredHouse/eh-os/issues/2968)). Upgrade such an installation with
`helm upgrade` and your own values, and keep the value in them.

If a load balancer in front of the server hides the addresses of its clients, all of them share one
count. Without its address on the list, anyone who sends 10 requests in a second keeps new people
from signing in. The limits for wrong passwords stay for an address on the list.

If TLS ends at a proxy in front of EHOS (`governance.ingress.tls.secretName` is empty), EHOS does
not know the clients' addresses and counts none. Set limits at that proxy.

### How long an upload to the server can take

`ehosctl deploy` can send up to 32 MiB of graph documents. It waits as long as the upload takes at
1 Mbit/s: about 4.5 minutes for 32 MiB. The server accepts an upload that is this slow:

- The ingress controller passes the console's HTTPS connections to the governance plane unopened.
  It gives a client 60 seconds to send the start of a connection, and sets no limit after that.
- The governance plane closes a request when the client sends no data for 15 seconds. It sets no
  limit on the time of the whole upload of a deployment or a build.

If a proxy in front of the server ends TLS, the ingress controller reads each request itself, and
gives the whole request 60 seconds. A deployment of 32 MiB then needs an upload of about 4.5 Mbit/s
or more. The proxy in front can have limits of its own: read its documentation.

To check the limits on your server, keep 70 connections open to port 443 from this computer for
1 minute, with the server's address in place of `<address>`:

```bash
bash -c 'for i in $(seq 1 70); do exec {fd}<>/dev/tcp/<address>/443; done; sleep 60'
```

While it runs, `ehosctl server status` shows the refusals and the address of this computer. On a
cluster that `ehosctl server` did not make, read them in the log of the ingress controller:
`kubectl -n ehos-ingress logs -l app.kubernetes.io/name=traefik | grep 'max number of connections'`.

## 4 · Invite the first person

Open the console once, and trust its CA or click through the warning of the browser as step 3
says, before you run the
command. The link that it prints expires after 15 minutes.

```bash
ehosctl server invite you@example.com --installation trial
```

`ehosctl install` ends by naming this command for its installation. Through the tunnel, it runs
EHOS's own release command in the governance pod, `Ehos.Release.invite`, and prints a link that
signs that person in once, within 15 minutes. The link is a password: open it yourself, do not
paste it anywhere. The first person invited is the platform's administrator. With an `ehosctl`
older than 0.8.0, `install` printed the `kubectl exec` line this replaces.

Everyone after is invited by the administrator in the console's **People**. With an SMTP server
(step 3), EHOS mails the person their link, and nobody else sees it. Without one, **People** shows
the same kind of link as the command, and the person may also be invited with it. That link is a
password too: send it to that person alone, in a direct message to an account you know is theirs,
never in a channel, a ticket or a thread others read. If anyone else may have seen it, invite them
again: a new invitation ends every earlier link (#446; with an EHOS older than 0.8.0 it did not,
and the person had to be disabled and enabled first). `ehosctl people invite` ends it too, but
gives no new one: the person then needs a link from **People** or `ehosctl server invite`. That
works only while the link is unused. If it may already have been used, whoever used it holds the account and
may have set its password: disable the person, which signs everyone out of it, and keep them
disabled, since enabling them would let that password in again (#460).
`ehosctl people invite <email>` makes the account too, but never shows a link: EHOS's API gives
none, since it would sign in whoever reads it
([D-80](adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)).

A person who has joined cannot be invited again from the console. One who forgot their password
asks for a sign-in link on the login page, which EHOS mails them when it has an SMTP server;
without one, they get a new link from `ehosctl server invite`, with their email, and only from it
(#441). Run it
only once you know the request comes from them, and send the link as for an invitation.

From here on, every step is also an `ehosctl` command, signed in with `ehosctl login
--installation trial`. A developer who deploys an application to this installation follows
ehos-tools' [golden path](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/golden-path.md),
which has these steps from their side, with what each prints and what to do when it does not
work.

## 5 · Prepare the environments

A version reaches production only by **promotion**
([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
It is first deployed as a **candidate** to an ephemeral environment of its application, where it
can be tried. Then it is promoted to production, which takes another person's approval. So the
installation needs two places for data
([D-108](adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md)):

- the chart's PostgreSQL instance `shared`, for production;
- the instance `trial`, for what is tried.

In the console, or with `ehosctl`:

1. **Resources**: set the **Class** of `shared` to *Production environments*, then **Set class**
   (`ehosctl resources classify shared production`). Set the class of `trial` to *Non-production
   environments* (`ehosctl resources classify trial non_production`). A resource serves production
   environments or the others, never both, and one not set serves none. You cannot change a class
   later.
2. **Environments**: create `production`, of type *production*
   (`ehosctl env create production --type production`).
3. **Environments → production**, section *Resources*: choose `shared` as the default for
   postgres and **Set default resource** (`ehosctl env bind production shared`).
4. **Environment templates**: create `sandbox` as the default environment template, and choose `trial` as its postgres
   (with `ehosctl` 0.28.0 or later: `ehosctl env template create sandbox --default`, then
   `ehosctl env template bind sandbox trial`). An ephemeral environment made from it gets its
   database on `trial`.

`ehosctl env show production` then lists `postgres shared default`.

Skip step 3 and every promotion of an application that needs a database is refused with
`needs.database: production has no resource bound for a postgres database`. Skip step 4 and its
candidate is refused the same way in its ephemeral environment.

## 6 · Deploy an application

An application made from EHOS's template publishes, from its own CI on `main`, one image index for
both architectures and the bundle EHOS reads, as the artifact `ehos-deployment` (`image` and
`ehos.bundle`, with the manifest in `ehos.bundle/ehos.manifest.json`):

```bash
gh run download <run> -R EmpoweredHouse/<application> -n ehos-deployment -D ~/.ehos/trial/<application>
```

Once the repository names the installation and EHOS trusts it, each run of CI also registers its
**build** with EHOS: the image, the bundle, and the commit GitHub's token names
([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
By default, CI deploys none of them. You deploy the build that you want to try from the
application's **Builds**, or with `ehosctl deploy <application> --env <environment> --build <id>`.
From `ehos_app` 0.30.0, a repository that sets the variable `EHOS_PREVIEWS` to `true` also gets a
preview of each of its own pull requests
([D-156](adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)).
The generated `DEVELOPMENT.md`, "Registering builds with EHOS", says how to set up registration,
once per repository and per developer: the trust, with `refs/heads/main` beside the pull requests'
ref once a ruleset protects `main`; the repository's `EHOSCTL_URL` and `EHOSCTL_CA_PEM`; and each
developer's GitHub account. Each developer links their own account: they select
**Link a GitHub account** on the console's **GitHub accounts** page, or run `ehosctl github link`,
and sign in with GitHub. No one confirms the link. This needs an installation with a GitHub App
(`--github-app` above).
The application's page lists its builds under **Builds**, and `ehosctl builds list <application>`
does too.

**Who approves.** A promotion is approved by the application's process owner: someone bound
`ehos.process_owner` on it, in **Role bindings**.

- **An installation of one person** needs nothing more: a new installation runs without four
  eyes, so whoever deployed the candidate or asked for the promotion may approve it, and each
  approval is recorded as a self-approval. One made before EHOS 0.14.0 keeps the four eyes it had
  until `ehosctl upgrade --no-four-eyes`.
- **An installation of several people** turns four eyes on with `--four-eyes` (step 3): neither
  whoever deployed the candidate nor whoever asked for the promotion may then approve it. Invite
  the process owner (step 4) and bind them.

The application's first promotion makes its roles and capabilities the current ones in production, as does
any later one that changes them. Approving such a promotion also needs `ehos.application.register`
there ([D-119](adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)). So bind the process owner `ehos.registrar` as well, the role that holds
that alone, on the application in production. Until then, **For you** on **Home** does not list the
promotion as waiting for them, nor are they mailed about it; the application's own promotions page still shows it, and its
review says what is missing.

**Hosts outside the installation.** An application is meant to reach only the
hosts its `ehos.yaml` names in `needs.egress` ([`ehos.yaml`](ehos-yaml.md#the-fields-of-ehosyamlv5)),
each through a proxy of its own, and a database outside the installation that it is bound to.
Some ways out stay open: read
[where what runs falls short](architecture/operation/hosts-outside.md#where-what-runs-falls-short)
before you rely on this. A deployment that adds, removes or changes one needs
`ehos.application.register` as well as `ehos.application.deploy` in its environment, so bind
`ehos.registrar` on the application in the ephemeral environment too to whoever deploys there;
a promotion that does needs it as above.

On a server of one node, the traffic is meant to leave from the server's public address, which
`ehosctl server status` names: the reserved address on Oracle
([D-124](adr/0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md);
one made before EHOS 0.11.0 moves once, "The address" under [Looking after it](#looking-after-it)),
the Elastic IP on AWS, the static address on GCP and the floating IP on OVHcloud, each kept until
`down`. On Oracle Cloud, a request from a proxy's pod left from the reserved address. Nobody has
checked the other providers yet. A service that admits its callers by address, such as one that
binds an API key to it, can be given it, with two cautions:

- **It is the installation's address, not the application's.** Whatever leaves the server
  leaves from it: every pod, EHOS's and the cluster's own included. A service that admits it admits
  them all.
  Keep the key that service gives the application in that application's secrets alone, and take the
  address as a second check, never as the caller's identity.
- **It goes with the server.** Note each service you give it to. Before `ehosctl server down`, which
  releases it to the provider and so to anyone, take it out of each. When the server is made again,
  or its address moves, take the old one out of each at once and give each the new one.

An installation of several nodes gives no single address: a proxy's connections leave through
whichever node it runs on, so give no service one node's address there
([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).

**1 · Register the application.** In the console, **Applications**, select **Register an
application** and upload the manifest file; or `ehosctl apps register` with the same file.

**2 · Make its ephemeral environment.** In **Environments**, make one of type *ephemeral* for the
application, for example `<application>-try`. It is made from `sandbox` and expires in a day
unless it is extended.

**3 · Deploy the candidate there.** From a build CI registered, the newest of `main`:

```bash
ehosctl deploy <application> --env <application>-try --build latest --ref refs/heads/main
```

or, in the console, the application's **Builds**, then **Deploy to an ephemeral environment** on
the build. The deployment names the build, and through it the commit and the run, wherever it is
shown, and a promotion's review then links to GitHub's comparison with production's commit and
lists the commits between them, each a pull request's title when pull requests are merged squashed.
Without a registered build, deploy the artifact's files: in **Deploy**, the ephemeral environment,
the image as `ghcr.io/empoweredhouse/<application>@sha256:…` from `image`, and the manifest file,
which leaves out the graph documents the landscape draws; the terminal's `--bundle` below sends
them.

- **Preview** shows what EHOS would do and why it would refuse. Nothing changes until you confirm.
- EHOS then makes the application's database schema and roles on `trial`, grants them, runs its
  migrations and starts it, in about a minute and a half.
- It answers at `https://<application>.<application>-try.ehos.<a-b-c-d>.sslip.io`. Try it there.

Or from the terminal, where `deploy` waits until the deployment is active and says so, or says why
it failed:

```bash
ehosctl deploy <application> --env <application>-try \
  --image "$(cat ~/.ehos/trial/<application>/image)" --bundle ~/.ehos/trial/<application>/ehos.bundle
```

**4 · Promote it to production.**

1. On the application's tab **Promotions**, the row of the version shows the candidate. Open
   **Actions** and choose **Promote <application>-try to production**.
2. The process owner is mailed a link to it, when the installation sends mail, and finds it under
   **For you** on **Home** too ([D-151](adr/0151-a-requested-promotion-is-mailed-to-the-nearest-of-the-people-it-waits-for-never-to-its-requester.md)). They review what the approval binds to (the
   image, the manifest, the authority it changes, and what production would refuse) and choose
   **Approve promotion**.
3. Production's deployment is then decided from the same image and manifest, against production's
   own data and secrets, and moves as any deployment does. Through the API it is
   `POST /api/v1/applications/<application>/promotions`, then
   `POST /api/v1/promotions/<id>/approve` (`ehosctl promote` and `ehosctl approve` come with
   EmpoweredHouse/ehos-tools#246).

`ehosctl deploy --env production` is refused (`promotion_required`), the first time included.
`ehosctl apps show <application>` says, later, which version is the current one in each environment and
whether it is active. A later version is tried and promoted the same way, and production's data is
kept.

## 7 · Let people in

Nobody may use an application until a role of it is bound to them, the platform's administrator
included. In **Role bindings**: choose **Bind roles**, the person as **Principal**, the application in production as where,
and the application's role (`<application>.<role>`), then **Bind 1 role**; or `ehosctl role-bindings bind <application>.<role> --to
<email> --app <application> --env production`. An application's role is bound in one of its
environments. Without it, EHOS refuses to sign them in to the application (*No role bound to you
there grants anything*), and `ehosctl call` exits 3: *None of your roles is bound in
<application>*.

People sign in with the **Sign in** button at the top of the application's pages, which sends them
to EHOS and back; a page that needs a person sends them there itself. The template's home page is
still Phoenix's welcome page, open to anyone, and none of its pages needs a person yet
(ehos-tools#198).

## Allow an AI assistant

People can reach the applications from an AI assistant, such as claude.ai, ChatGPT or Claude Code,
through the MCP server of the installation. A person signs in to EHOS from the AI assistant only
when the installation lists the client of that AI assistant. An AI assistant sends what it reads in
an application to its provider. List a client only when your company accepts that.

To list or remove a client, you need `ehos.assistant_client.manage` at the whole platform. Only
`ehos.administrator` grants it.

### Allow claude.ai, ChatGPT or Claude Code

EHOS knows the clients of these AI assistants. The chart names their hosts, `claude.ai` and
`chatgpt.com`, in `governance.assistants.clientHosts` by default.

1. In the console, open **Installation**, then **AI assistant clients**.
2. Under **Allow a known AI assistant**, choose **Allow** for the AI assistant.

   With ehosctl 0.69.0 or later, you can also run one of these commands:

   ```sh
   ehosctl assistant-clients add claude
   ehosctl assistant-clients add chatgpt
   ehosctl assistant-clients add claude-code
   ```

The AI assistant shows as **Allowed**, and its client shows under **Listed AI assistant clients**.
People can now sign in from it. They find the address of the MCP server and the steps on the
**AI assistants** page of the console.

Claude Code is a program on the person's computer. It receives the sign-in on a port of the
computer. Any program on that computer can use the same client, so EHOS tells the person at each
sign-in.

If the button is not available, the chart does not name the host of that AI assistant. The page
tells which host to add. Add it to `governance.assistants.clientHosts`, as the next section says.

The egress proxy admits `claude.ai` and `chatgpt.com` also when no client is listed. EHOS fetches
from them only for a listed client. If your company allows none of these AI assistants, set
`clientHosts: []`.

If your values do not set `governance.assistants.clientHosts`, the installation admits the 2
hosts after the upgrade. A client listed before can then work again. To keep the hosts out, set the
value, for example to `[]`, before you upgrade.

### Allow another AI assistant

A client is named by a URL, at which its provider publishes a short document about the client. Get
this URL from the provider of the AI assistant. EHOS reads this document through the egress proxy,
so the chart must name the host of the URL.

1. Add the host of the URL to `governance.assistants.clientHosts` in the values of the chart. Keep
   the hosts of the known AI assistants that you allow. Upgrade the installation.

   ```yaml
   governance:
     assistants:
       clientHosts: [claude.ai, chatgpt.com, assistant.example]
   ```

2. List the URL. In the console, open **Installation**, then **AI assistant clients**, and give the
   URL under **List another AI assistant client**. Or run:

   ```sh
   ehosctl assistant-clients add https://assistant.example/oauth/client.json
   ```

   For a program on the person's computer, select **A program on the person's computer**, or give
   `--on-computer`.

### What EHOS checks

When a person signs in, EHOS asks for their password and their consent. EHOS refuses the sign-in
when the document of the client is not correct, or when its host does not answer. The
[API of the AI assistant clients](installation-api.md#the-ai-assistant-clients) says what EHOS
checks.

If you remove a client, people can no longer sign in from it, and EHOS ends each sign-in from it
within 10 minutes. A person who changes their password also ends their sign-ins from AI assistants.

## Keep an installation off the license server

By default, the egress proxy admits `get-license.empowered.house`, the license server of
EmpoweredHouse. An installation that does not set `governance.license.serverUrl` gets this address
when you upgrade it. EHOS calls the license server only in these cases:

- an administrator starts to register the installation;
- the installation holds a license that asks for a report.

The [licensing page](licensing.md) says what the report contains.

If your company allows no connection to EmpoweredHouse, set `governance.license.serverUrl` to `""`
in the values of the installation. `ehosctl upgrade` does not keep this value yet. Upgrade such an
installation with `helm upgrade` and your own values, and keep the value in them.

## Use a database outside the installation

An application can keep its data in a PostgreSQL database that your company runs outside the
installation, for example on Cloud SQL or RDS. The provider of that database then takes its
backups, restores it and fails it over. EHOS still makes each application's schema and roles
there, and drops them with an ephemeral environment. This section is for the administrator of the
installation, who is also an administrator of that database. The
[glossary](architecture/glossary.md) defines the words of EHOS.

> **Nobody has checked RDS yet.** The check of EHOS passed on a Cloud SQL instance. If a line of the
> check cannot pass on RDS, EHOS refuses every deployment there
> ([#1859](https://github.com/EmpoweredHouse/eh-os/issues/1859)).

If EHOS itself uses a database of your own, do not run the `ehosctl resources` commands of this
section that change the list. The warning in [Keep it running](#keep-it-running) says why.

EHOS does not take a backup of such a database and does not restore it. EHOS opens no data session
there either: a person reaches the data with the provider's own means, as
[the next section](#give-a-person-a-way-to-an-applications-data-on-a-database-outside-the-installation)
says.

What you need first:

- A PostgreSQL server at version 16 or later. Several databases of EHOS can be on one server, and
  the roles that EHOS makes for each database connect to that database only. You, the managing
  role and the `administratorRole` can give a role the right to connect to more. Applications on one server share its
  connections, its catalogue and its locks.
- A route from the server of EHOS to a private address of the database. On GCP, give the
  instance a private address on the network of the server, `ehos-<installation>`, with private
  services access, or use Private Service Connect. On AWS, use the same VPC. Write down the subnets
  that the database answers from, each `/20` or narrower. A managed database changes its address
  when it fails over. With private services access, allocate a range of `/20` or narrower, and
  give that range. Each instance with private services access on that network gets its address
  from the ranges of the network. A workload that EHOS binds to the database reaches each of these
  instances on the port of the database. The commands are in
  [the section below](#set-up-a-cloud-sql-instance).
- On GCP, `ehosctl server down` removes the network of the server. Remove the instance, its
  peering, its range and its private zone before you run it, as
  [the section below](#set-up-a-cloud-sql-instance) says. `ehosctl server up --replace`
  replaces the server alone, and keeps the network and the database.
- The certificate of the CA that signed the certificate of the database, in PEM, such as
  `billing-ca.pem`. The provider publishes it: the server CA of a Cloud SQL instance, or the
  certificate bundle of the region on RDS.
- A DNS name that you control, which points at the database, such as `billing-db.example.com`.
  The certificate of the database must name it: EHOS and `psql` verify the name. A restore makes
  a new server at a new address. You then change the name, not the entry, and the new server's
  certificate must name it too. On Cloud SQL, the name and its record come from
  [the section below](#set-up-a-cloud-sql-instance).
- A login role of your own on the database, which may create roles and databases. You run every
  statement below as this role, and the entry names it as its `administratorRole`. Its name
  must not start with `ehos_` or `pg_`, and must not be `public`: the chart refuses such a name.
  Below, it is `your_role`.
- A machine that reaches the database and has `psql`, such as a bastion host in the same network.
- `ehosctl` 0.50.0 or later, and an installation that runs a release of EHOS later than 0.31.0.
- A server that `ehosctl server up` made for the installation. `ehosctl resources add-database`
  connects through its tunnel, and does not run against a local cluster.

### Set up a Cloud SQL instance

Do these steps on a Cloud SQL instance before step 1. Run each `gcloud` command as a person who
may change the instance. Below, the instance is `billing`.

To give an instance a private address on the network of the server, allocate a range for it and
connect the network to Google's services. Then make the instance with `--network` and
`--no-assign-ip`:

```bash
gcloud services enable servicenetworking.googleapis.com --project=<project>
gcloud compute addresses create billing-range --project=<project> --global --purpose=VPC_PEERING --addresses=10.100.0.0 --prefix-length=20 --network=ehos-<installation>
gcloud services vpc-peerings connect --project=<project> --service=servicenetworking.googleapis.com --ranges=billing-range --network=ehos-<installation>
gcloud sql instances create billing --project=<project> --database-version=POSTGRES_17 --region=<region> --network=projects/<project>/global/networks/ehos-<installation> --no-assign-ip
```

Give the other flags of your instance too, such as `--edition` and `--tier`. Without
`--edition`, Cloud SQL can choose its Enterprise Plus edition, which costs more. The range
must not overlap the networks of the cluster: `10.42.0.0/16` and `10.43.0.0/16` on a
server that `ehosctl` made.

To remove them, delete the instance first. Export its data or take a backup before you delete
it: a deleted instance loses its data and its automatic backups. Google keeps the connection for
some time after that, and `gcloud services vpc-peerings delete` fails. Remove the peering from the
network instead, then the range and the private zone of step 3:

```bash
gcloud sql instances delete billing --project=<project>
gcloud compute networks peerings delete servicenetworking-googleapis-com --project=<project> --network=ehos-<installation>
gcloud compute addresses delete billing-range --project=<project> --global
gcloud dns record-sets delete <the name> --project=<project> --zone=billing-db --type=A
gcloud dns managed-zones delete billing-db --project=<project>
```

1. Make the instance refuse connections without TLS, give it a certificate that names the
   instance, and let Cloud SQL rotate that certificate. Clients that verify the old certificate
   of the instance fail after this change:

   ```bash
   gcloud sql instances patch billing --ssl-mode=ENCRYPTED_ONLY --server-ca-mode=GOOGLE_MANAGED_CAS_CA --server-certificate-rotation-mode=AUTOMATIC_ROTATION_DURING_MAINTENANCE
   ```

   The certificate of the instance is valid for 1 year. With this mode, Cloud SQL rotates it
   during a maintenance update, up to 180 days before it expires. If you skip the maintenance
   updates, rotate it yourself with `gcloud sql ssl server-certs` before it expires. Without a
   valid certificate, EHOS and the applications cannot connect.

2. Read the DNS names that the certificate names:

   ```bash
   gcloud sql instances describe billing --format="yaml(dnsName,dnsNames)"
   ```

   Use the name of the connection that EHOS uses. The name of the public address is `dnsName`,
   such as `a1bb33a926af.3b4b5hiwzwbtj.us-east1.sql.goog.`. An instance with a private address
   only has no `dnsName`. Its name is the entry of `dnsNames` with `connectionType:
   PRIVATE_SERVICES_ACCESS`, such as `cebe75e94858.3b4b5hiwzwbtj.europe-west3.sql-psa.goog.`.
   With another connection, use the entry of `dnsNames` with its connection type. The name ends
   with a dot. Give the name with its dot as the host of the entry. Without the dot,
   EHOS and `psql` do not verify the certificate.
3. Make a DNS record for the name that points at the address of the instance. Google publishes
   no record for it. Make the record where the server of EHOS and the machine that runs `psql`
   look it up. For a private address, a private zone in Cloud DNS on the network of the server is
   enough. The pods on the server then find the name:

   ```bash
   gcloud services enable dns.googleapis.com --project=<project>
   gcloud dns managed-zones create billing-db --project=<project> --dns-name=<the name> --visibility=private --networks=ehos-<installation>
   gcloud dns record-sets create <the name> --project=<project> --zone=billing-db --type=A --ttl=300 --rrdatas=<the private address>
   ```

4. Write the CA bundle of the instance to a file:

   ```bash
   gcloud sql ssl server-ca-certs list --instance=billing --format="value(cert)" > billing-ca.pem
   ```

   The file holds the root CA and the sub CA of the region. A rotated certificate of the
   instance has the same CAs, so the file stays correct.
5. Make your own role. `gcloud sql users create` does not ask for a password, and other users of
   your machine can read a `--password` on its command line. Make the password in a file that
   only you can read. `openssl rand -base64` writes no apostrophe, so the password is valid in
   the flags file. Put it in a new flags file, give the file to `gcloud`, and then delete the file:

   ```bash
   (umask 077 && openssl rand -base64 24 | tr -d '\n' > your-role.password)
   rm -f your-role.flags.yaml
   (umask 077 && printf -- "--password: '%s'\n" "$(cat your-role.password)" > your-role.flags.yaml)
   gcloud sql users create your_role --instance=billing --flags-file=your-role.flags.yaml
   rm your-role.flags.yaml
   ```

   Cloud SQL makes the role a member of `cloudsqlsuperuser`. That role may create roles and
   databases. It also holds `pg_monitor`, `pg_signal_backend` and `pg_checkpoint`.

Do not make the database `apps` with `gcloud sql databases create` or in the console of Google
Cloud. The statements of step 1 make it, and stop if it is there already.

With the default CA of Cloud SQL, `GOOGLE_MANAGED_INTERNAL_CA`, the certificate names no DNS
name, and the check fails at `certificate`. A certificate that names a DNS name of your own needs
the CA mode `CUSTOMER_MANAGED_CAS_CA`, with a CA pool of your own in Certificate Authority
Service.

If the machine that runs `psql` has no DNS record for the name, give the address of the instance
as `hostaddr` beside the name. `psql` connects to `hostaddr` and verifies the certificate against
`host`:

```bash
psql "host=a1bb33a926af.3b4b5hiwzwbtj.us-east1.sql.goog. hostaddr=10.20.0.3 dbname=postgres user=your_role sslmode=verify-full sslrootcert=billing-ca.pem"
```

The statements of step 1 take from `PUBLIC` the right to connect to `postgres` and `template1`,
which `cloudsqlsuperuser` owns. The check leaves aside `cloudsqladmin`, the database of Google.

### 1 · Prepare the database

1. Make a password for the managing role, in a file that only you can read:

   ```bash
   (umask 077 && openssl rand -base64 24 | tr -d '\n' > ehos-manager.password)
   ```

2. Print the statements that prepare the database, with your own names:

   ```bash
   ehosctl resources prepare-sql --database apps --username ehos_manager > prepare.sql
   ```

3. On the machine that reaches the database, run the statements as your own role. Connect to the
   database `postgres`; the statements make the database `apps` themselves. `psql` stops at the
   first statement that fails, such as a role or a database that is there already:

   ```bash
   psql -v ON_ERROR_STOP=1 "host=billing-db.example.com dbname=postgres user=your_role sslmode=verify-full sslrootcert=billing-ca.pem" -f prepare.sql
   ```

4. In `psql`, as your own role, set the password of the managing role. Paste the content of
   `ehos-manager.password` two times:

   ```text
   \password "ehos_manager"
   ```

The statements make the managing role `ehos_manager`. It may create roles, may create schemas in
`apps` alone, and may give the roles that EHOS makes the right to connect to `apps`. The
statements also take from `PUBLIC` the right to connect to each database of the server, `apps`
included: a role connects to `apps` only when EHOS or you give it that right. `psql` shows a
warning for a database that you do not own. Ask its owner to run the same `REVOKE`, or the check
fails.

Do not sign in as the managing role. EHOS signs in as this role only from its own Jobs.

### 2 · List the database

Run, through the tunnel to the server:

```bash
ehosctl resources add-database billing --installation trial \
  --host billing-db.example.com --port 5432 --database apps --version 16 \
  --ca-file billing-ca.pem --address-range 10.20.0.0/24 --address-range 10.20.1.0/24 \
  --username ehos_manager --administrator-role your_role \
  --password-file ehos-manager.password
```

- `--version` is the major version that the server runs.
- Give `--address-range` one time for each subnet of the database.
- Give `--channel-binding` only for a server that cannot bind a sign-in to its TLS connection, as
  [Bind the sign-in to TLS](#bind-the-sign-in-to-tls) says. Without it, the value is `require`.

`ehosctl` shows what it adds and asks you before it changes anything. If the chart refuses the
entry, `ehosctl` shows the reason and changes nothing. Then `ehosctl` writes the Secret
`ehos-data/ehos-external-billing` with the password, installs EHOS again with the database in its
list, and prints:

```text
✓ trial lists the database billing outside the installation. ehosctl made the Secret of its managing role.
```

Keep the password file until the check passes.

### 3 · Read the check

EHOS checks the database about one minute after the installation, then every hour. During the first hour that the
check fails, it runs every 5 minutes. Run:

```bash
ehosctl resources check billing
```

The command reads the last check, and starts none. Before the first check, it says that EHOS has
not checked the database yet, and exits 1.

When the database is fit, each line starts with `✓` and the command exits 0. A line with `✗` says
what is wrong and what to do. The [troubleshooting table](#troubleshooting) gives the cause of
each. The console shows the same lines on the page of the resource, under **Resources**.

When the check passes, delete the password file: `rm ehos-manager.password`.

### 4 · Set its class

A resource serves production environments or the other environments, never both. You cannot
change the class later. Set it one time, to `production` or to `non_production`:

```bash
ehosctl resources classify billing production
```

### 5 · Bind it

Bind the database in an environment, as the default for its applications:

```bash
ehosctl env bind production billing
```

Or bind it for one application only, here `ledger`:

```bash
ehosctl env bind production billing --application ledger
```

`ehosctl` says that EHOS opens no data session on that database. The next deployment of an
application that needs a database gets its own schema there, such as `ehos_ledger_production` for
`ledger`. The schema has two roles: one migrates the schema, and the application runs as the other. The
deployment waits until the schema is ready. Then `ehosctl apps show ledger` shows it active. If
it waits, its page in the console gives the reason, which the
[troubleshooting table](#troubleshooting) explains.

### Bind the sign-in to TLS

The Jobs of EHOS sign in to the database with a password, over TLS. By default, EHOS binds each
sign-in to its TLS connection (SCRAM-SHA-256-PLUS). A person on the path may hold a certificate from
the CA of the entry, but not the key of the server. That person then cannot take the password. That
person also cannot pass the sign-in on. PostgreSQL binds the sign-in of a role whose password it
keeps as SCRAM-SHA-256. If the server cannot bind, EHOS does not sign in, and the check fails at
its `channelBinding` line. The line says why, and which value of `channelBinding` works:

- `prefer` for a role whose password the server keeps as md5. Before you lower the value, try to
  set the password again as SCRAM-SHA-256: `SET password_encryption = 'scram-sha-256';`, then
  `\password "ehos_manager"`.
- `prefer` for a server certificate with no hash to bind to, such as an Ed25519 certificate.
- `prefer` behind a proxy that signs EHOS in itself, such as PgBouncer with its own list of users,
  unless it offers SCRAM-SHA-256-PLUS.
- `disable` behind a proxy that ends TLS and passes the sign-in on, such as a load balancer that
  ends TLS.

Lower the value only for a server that you know cannot bind, such as one whose provider says so,
or for one that you know is behind a proxy that ends TLS.
The check reads what the server answers. A person on the path with a certificate from the CA of
the entry can choose that answer, and so make the check advise a lower value.

With `prefer` or `disable`, a person on the path with a certificate from the CA of the entry can
take the password. That person can sometimes also pass the sign-in on. The
`channelBinding` line of the check then passes with this warning. If the path may have been held,
rotate the password of the managing role. To set the value on a database that is listed already,
add `channelBinding: prefer` or `channelBinding: disable` to its entry in your values, and upgrade.

EHOS gives each application bound to the database the same value. An application applies it to
the connection that the installer of `ehos_app` 0.50.0 or later wrote, on Postgrex 0.23.1 or
later. That connection then refuses a server that cannot bind, until you lower the value of the
entry. A second connection of the application binds only if it passes the value.

### Remove the data of a deployment

An ephemeral environment of an application drops the schema and the roles of its deployments when
EHOS removes it. A production environment that EHOS removes keeps them, and a production
environment made again with the same name gets them back. An ephemeral environment of no
application keeps them too. To drop them, run the statements in the chart's README, section
"Databases outside the installation", as your own role. They name no password. For the
transaction alone, they give your role the rights of the managing role, so you do not sign in as
it.

Do not drop the data of an environment that EHOS did not remove, except to start again without
data. Until you start again, its deployments do not become ready, or EHOS refuses
them because the data is gone. To start again:

1. On the page of the environment, a person who manages resources selects **Start again without
   data** for the application. The command is `ehosctl env start-without-data production ledger`.
2. Deploy a new version of the application. The deployment makes the schema again, empty, and
   the new version runs its migrations there. Each person who had a group of the schema loses
   it: give it again where it is still right.

### Take away a database that is gone for good

If a database outside the installation is gone for good, EHOS cannot drop the data of its
ephemeral environments there. An example is a database that its provider deleted. The removal of
each such environment then waits at `DatabaseUnreachable`, and the name of the environment stays
taken. Mark the database gone, then take its entry away.

Before you start, remove each environment that is bound to the database and that you can take
down, or remove its resource binding. EHOS keeps the data of a production environment. EHOS refuses
the mark while an environment that is not removed is bound to the database. Once the mark is
there, EHOS binds nothing new to the database, and a new ephemeral environment does not get it
from its environment template.

1. Mark the database gone:

   ```bash
   ehosctl resources mark-gone billing --installation trial
   ```

   `ehosctl` shows what it marks, asks, and installs EHOS again. EHOS then does not check the
   database. The page of the resource in the console shows **Gone**.
2. Wait for the removals. Each removal drops nothing on the database, and deletes the passwords of
   its roles. For each schema that a removal leaves, EHOS records `resource.left` in the audit
   record, with the 4 roles of the schema. `ehosctl audit` shows them. The name of the
   environment is free again.
3. When `ehosctl resources show billing` shows no resource binding, take the database out of the
   list:

   ```bash
   ehosctl resources remove-database billing --installation trial
   ```

   `ehosctl` installs EHOS again without the database, and deletes the Secret of its managing
   role.

If the database answers again, do these steps before you list it again:

1. As your own role, take `LOGIN` from each role that the `resource.left` events name, for
   example `ALTER ROLE "ehos_ledger_pr_12_app" NOLOGIN;`. These roles keep their passwords, and
   EHOS no longer holds them.
2. Drop those roles and their schemas with the statements in the chart's README, section
   "Databases outside the installation". Drop only a schema that the console shows bound to no
   environment.

The removal of an environment also names its schemas in the audit record (`environment.remove`,
`environment.expire`). The 4 roles of a schema are `<schema>_owner`, `<schema>_app`,
`<schema>_read` and `<schema>_write`. Read these when a `resource.left` event is missing. This
occurs when EHOS deletes a resource binding just after an upgrade.

## Give a person a way to an application's data on a database outside the installation

On a database outside the installation, EHOS gives no person access to the data. No role binding
of EHOS gives this access or takes it away, and EHOS does not record it. You give it with SQL on
the database, as its administrator, and the log of your provider records it.

EHOS does not write the rules of the database for sign-in, which your provider keeps. On an
instance that EHOS runs, the instance admits the role of a data session only through the data
gateway. On a database outside the installation, a role that you make signs in from each address
that your rules and your network admit.

EHOS makes two group roles for each schema there:

- `<schema>_read`, which reads the tables of the schema;
- `<schema>_write`, which also writes their rows.

The schema of `ledger` in `production` is `ehos_ledger_production`. `ehosctl resources show billing`,
and the page of the resource in the console, list each schema and its two groups. EHOS gives your
role, the `administratorRole` of the entry, the right to grant each group. Your role does not get
the data itself.

Run each statement below in `psql`, connected to the database `apps` as your own role.

1. Make a role for the person, if they have none. Use a role of their own, never a role that the
   provider gives to every user. Give it a connection limit:

   ```sql
   CREATE ROLE "ann@example.com" WITH LOGIN CONNECTION LIMIT 3;
   ```

2. Set a first password for the role, and give it to the person by a secure channel. Do not put a
   password in a statement. A statement can stay in the history of your shell and in the log of
   the server.

   ```text
   \password "ann@example.com"
   ```

3. Make the role a member of one group of one schema:

   ```sql
   GRANT "ehos_ledger_production_read" TO "ann@example.com" WITH INHERIT TRUE, SET FALSE;
   ```

   With `SET FALSE`, the person cannot act as the group, so what they make is their own.
4. Give the role default time limits. The person can change them in their own session:

   ```sql
   ALTER ROLE "ann@example.com" SET statement_timeout = '5min';
   ALTER ROLE "ann@example.com" SET idle_in_transaction_session_timeout = '10min';
   ```

The person connects from a machine that reaches the database, with the host, the port, the
database `apps`, `sslmode=verify-full` and the CA of the database. They change their password with
`\password` in `psql`. They read the tables of `ehos_ledger_production`, and of no other schema of
EHOS.

To take the access back, run:

```sql
REVOKE "ehos_ledger_production_read" FROM "ann@example.com";
```

When a person leaves the company, drop their role: `DROP ROLE "ann@example.com";`. PostgreSQL
refuses to drop a role that still owns an object. Move or drop what it owns first. A connection
that is open stays open until it ends. To end it, run `pg_terminate_backend` as a role with the
right to end connections.

## Looking after it

### Learn that EHOS stopped, or refuses callers

EHOS mails each administrator of the whole platform who has signed in and is not disabled when one
of these occurs:

- EHOS stopped outside an upgrade, and runs again. The mail says when it stopped, and gives the
  command that shows why.
- EHOS and the ingress controller refused 1,000 connections and requests in 5 minutes. The mail says
  how many at least, and names the address with the most if EHOS knows it.

EHOS sends at most one mail of each kind in an hour. If the installation sends no mail, EHOS writes
only a line at `warning` in its own log. EHOS counts the refusals of the ingress controller only
where the installation keeps its security logs. If you run more than one server of EHOS, each one
counts only its own refusals. If you restart the server yourself, EHOS sends the mail too.

EHOS cannot tell you that it is down. Let a service outside the server check the console:

1. Choose a service that requests an address each minute and tells you when the request fails.
2. Give it the address `https://<your console>/.well-known/openid-configuration`.
3. Tell it to expect the status 200.

If the certificates of the installation are from its own CA, give the service that CA. If only
listed addresses reach the server, add the address of the service to the list.

### Keep it running

- **A restart** (`sudo reboot` on the server, or Oracle restarting it) needs nothing: k3s, the
  databases, EHOS and the applications come back in under two minutes, with their data. Reopen
  the tunnel. Do not *stop* the instance in Oracle's console: starting it again needs free capacity,
  as making it does.
- **A data instance's connections** (EHOS 0.24.0 and later,
  [D-149](adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)):
  each instance keeps `reservedConnections` for its applications, 40 unless the chart's
  `dataResources.postgres` entry names more, and lets people's database sessions take
  `sessionConnections`, 10 unless named. PostgreSQL reads the first only when it starts, so the
  upgrade that brings it, and any change to it, restarts the instance: CloudNativePG does it by
  itself, and the instance's applications lose their connections for the seconds it takes. The
  chart refuses an instance whose connections do not fit within its `max_connections`, and one
  older than PostgreSQL 16.
- **The sign-in of EHOS to its own database** is bound to its TLS connection. So a server that
  has a certificate that EHOS trusts, but not the key of the database, cannot take the password.
  It also cannot pass the sign-in on. On the database that `ehosctl install` makes, this always
  holds.

  > **Do not run `ehosctl upgrade` or `ehosctl install` on an installation whose EHOS uses a
  > database of your own.** Do not run `ehosctl resources add-database`, `mark-gone` or
  > `remove-database` there either: they install EHOS again in the same way. These commands cannot
  > keep the values that name your database under `governance.database`. An `ehosctl` before 0.78.0
  > drops them and does not say so. EHOS can then start on a new, empty database in the cluster.
  > `ehosctl` 0.78.0 and later refuses, and changes nothing.
  >
  > The refusal reads only the last revision that Helm deployed. It does not find your database if
  > the revision that moved EHOS to it failed, or if you uninstalled the release. In both cases, use
  > Helm first, not `ehosctl`.

  Change such an installation with `helm upgrade`. If you uninstalled the release, use
  `helm upgrade --install`: without `--install`, Helm refuses. Give the chart every value that the release has
  now, not only the values of the database: Helm can put a value that you leave out back to its
  default. For another version of EHOS, two values change:

  - Set `image.digest` to the digest of that version. With the old digest, the old EHOS runs.
  - Leave out `installed`, the record that `ehosctl` keeps of the version.

  [Installing EHOS](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/install.md)
  in ehos-tools lists the values of the database.

  Your chart's values can name a database of your own
  (`governance.database.cloudnativepg.enabled: false`). That database must then offer
  SCRAM-SHA-256-PLUS. PostgreSQL offers it for a role whose password it keeps as SCRAM-SHA-256.
  Otherwise EHOS cannot sign in after the upgrade to this version, and its pods do not start. For
  a database behind a proxy, set `governance.database.channelBinding`:

  - `disable` behind a proxy that ends TLS and passes the sign-in on, such as a load balancer
    that ends TLS;
  - `prefer` behind a proxy that signs EHOS in itself, such as PgBouncer with its own list of
    users, unless it offers SCRAM-SHA-256-PLUS.

  With either value, if a person on the path to the database holds a certificate that EHOS trusts
  for it, that person can take the password. That person can sometimes also pass the sign-in on.
  EHOS logs this as it starts, and the console's installation page and `ehosctl status` show it.
  With `governance.database.tls: false` the value is `disable`, and any person on the path can
  take the password, with no certificate.
- **The sign-in of EHOS's Jobs to a database outside the installation** is
  bound to its TLS connection too, unless its entry sets `channelBinding`. A database that cannot
  bind, such as one whose managing role has an md5 password, refuses EHOS after the upgrade to
  this version. Its check then fails, and its deployments wait. The check's `channelBinding` line
  names the value that works ([Bind the sign-in to TLS](#bind-the-sign-in-to-tls)).
  Each application with a database restarts once in the upgrade, as EHOS gives it the value in a
  new variable. An application applies the value to the connection that the installer of
  `ehos_app` 0.50.0 or later wrote, on Postgrex 0.23.1 or later.
- **EHOS down**: if the console is unreachable, applications keep serving the people already signed
  in, for what their credential grants until it expires; nobody can sign in again, and nothing can
  be deployed until it is back.
- **Upgrades**: EHOS with `ehosctl upgrade`, to the newest release or `--to <version>`, with
  `ehosctl` 0.41.0 or later for EHOS 0.29.0 and later ([Install EHOS](#3--install-ehos)). If EHOS
  uses a database of your own, do not run it: the warning under "The sign-in of EHOS to its own
  database" above says why. The command prints
  the notes of every release on the way first, refuses to go back to an older version without
  `--allow-downgrade`, since migrations do not run backwards, and asks before a release that changes
  the governance database, since you cannot go back after such a change. To write a copy first,
  answer no, and [copy EHOS's own database](#copy-the-database-of-ehos). While a new version rolls
  out, a server of the earlier version still answers. Once the new version has changed the database,
  that server refuses each change and each credential, except a sign-in to the console: try again
  when the upgrade has finished. For the same reason, an older version installed with
  `--allow-downgrade` over a database that a newer one changed refuses them until you upgrade
  again. An EHOS installed with `mix ehos.install` before Stage 13 recorded no version: `upgrade` finds it by its image's digest,
  and moves one no release's image matches only with `--allow-unrecorded`. An application is
  upgraded by deploying its new image, as in step 6. `ehosctl versions` names a newer EHOS.
- **What stops during an upgrade**: an upgrade replaces each pod of EHOS. A new pod of EHOS that
  starts before its old pod stops waits for free room on the server, and does not stop the pod of
  an application to make room. The times below come from an upgrade on a server of 2 CPUs, with
  the replicas that the chart gives by default:
  - The console, the API and the sign-in of applications do not stop. Each of these parts starts
    its new pod before it stops the old one.
  - The data gateway, the relay and the MCP server replace their two pods one at a time. While
    each pod is replaced, 20 to 80 seconds each time, one pod does all the work. A session past the
    limits of one pod, such as the tunnels of the data gateway, is refused until the second pod is
    ready.
  - OpenBao stops for about 1 minute, and the log stores for less. They stop before their new pod
    starts. Such a pod takes back the room of its old pod. If the pod of an application took that
    room in the meantime, EHOS stops that pod, as before. NATS, the log collectors and the
    databases of EHOS work the same way.
  - The new pods of EHOS need 153m of CPU and 336 MiB of memory free beside what the pods of the
    server request. If the server has less, some new pods wait, and their old pods keep working.
    `ehosctl upgrade` then fails after 10 minutes, and the upgrade is not complete. The new pods
    still start by themselves when the server has room. Then run `ehosctl upgrade` again with the
    same version: it completes the upgrade, and changes nothing that is already in place. [The smallest server](#1--make-the-server) does not have this room beside an
    application. To see what the pods request, open the tunnel and run `kubectl describe node`: the
    section "Allocated resources" shows it.
  - If an upgrade waits for room, make room: give the server more CPU or memory, or remove an
    ephemeral environment. A pod that waits shows `Pending` in `kubectl get pods -n ehos-system`.
- **Logs**: what EHOS and the applications write is kept for seven days on the server's disk; past
  80% of the disk, the oldest days go first
  ([D-94](adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)).
  They are read through EHOS: the console's logs pages, or `ehosctl logs`.
- **Secrets' values**: OpenBao keeps them on the server's disk, encrypted with a key the
  installation keeps in a Secret; it unseals itself after a restart. Back both up, apart, as below.
- **The secrets of two-factor authentication (2FA)**: the governance database keeps them, encrypted with a key that
  the installation keeps in a Secret. Back the key up, apart from the database, as
  [Back up the 2FA key](#back-up-the-2fa-key) says.
- **AI assistants** sign people in to EHOS through the clients that an administrator lists, as
  [Allow an AI assistant](#allow-an-ai-assistant) says. A developer can also use the built-in
  client `mcp-inspector`, only if the chart's `governance.assistants.mcpInspector` is `true`. It is `false` unless you
  set it. A developer uses this client to test what an application opens to AI assistants, with
  the MCP Inspector on their own computer. Each sign-in asks for the person's password and their
  consent, and lasts at most 1 day. It reaches no production environment: the developer adds the
  address `https://mcp.<host>/<environment>` of another environment. If you set it back to
  `false`, EHOS refuses its sign-ins at once, and ends them within 15 minutes, or within 75 minutes
  for one begun during the rollout. `governance.assistants.signIn.absolute` and `idle` set how long a sign-in to an AI
  assistant lasts: at most, and by default, 7 days and 1 day unused
  ([D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)).
- **The MCP server** lets an AI assistant reach the applications. Where the data gateway runs, it
  runs at `https://mcp.<host>/` for production and `https://mcp.<host>/<environment>` for another
  environment. Point `mcp.<host>` at the ingress controller, as you
  do for the console's host. The MCP server needs the console's address with no port. If the
  console's address has a port, set the chart's `mcp.enabled` to `false`. Then the chart makes
  no MCP server, and an assistant has no address to call. The **AI assistants** page of each
  person then says that the installation does not run the MCP server. The MCP server also does
  not run where a proxy in front ends the applications' TLS (`environments.ingress.tls`
  `false`): it calls each application at its public address, which it cannot reach outside the
  cluster. It does not run where `environments.ingress.httpsOnly` is `false` either: the ingress
  controller redirects plain HTTP to the MCP server to HTTPS. Give each assistant the `https://`
  address. An assistant that calls the `http://` address sends its token unencrypted before the
  redirect. The MCP server has a PodDisruptionBudget, as each component of EHOS that can run
  more than one pod has: an eviction, such as one by `kubectl drain`, stops one of its ready pods
  at a time. The budget does not limit a pod that is deleted or a rolling update. On a server of
  one node, `kubectl drain` waits for the second pod of each component that runs more than one,
  by default the MCP server, the data gateway and its relay, until you stop it, for example with
  `--disable-eviction`. The ingress controller limits the
  requests from each client address with `mcp.rateLimit`. Behind a proxy that hides the
  clients' addresses, all clients share one limit. The chart makes the key that the MCP
  server's pods share, and keeps it across upgrades while the MCP server stays on. If the chart
  turns the MCP server off, it deletes the key, and makes a new one when the server comes back.
  Each confirmation that a person had not given by then ends. If you render the chart without the
  cluster, as `helm template` and Argo CD do, make a Secret in EHOS's namespace with a key of at
  least 64 bytes under `key`, and name it in `mcp.requestState.existingSecret`. If you name none,
  each render makes a new key, which ends each confirmation that a person has not given yet. Do
  not name the chart's own Secret, `<release>-mcp-request-state`: the chart refuses it.
- **Events between applications** are on unless the chart's `events.enabled` is `false`. With them
  on, an application whose manifest lists events publishes them, and receives those it is granted,
  through a bus proxy EHOS runs for it. If you set `events.enabled` to `false` after events ran,
  the server's volume stays, with the accounts and events that it holds. The numbers below are not
  yet measured with applications on a server: the chart runs a NATS server in
  `ehos-system`. It asks for 55m of CPU and 80 MiB of memory, and is limited to 1.1 CPU and
  576 MiB. It keeps its data on a volume of 10 GiB on the server's disk, and fills at most 90% of
  it. `events.nats` in the chart's values changes these numbers. The operator gives each
  environment an account on the server. An account holds at most 64 MiB for each of its streams:
  512 MiB for a production environment, with 8 streams, and 64 MiB for an ephemeral one, with 1.
  A stream of 64 MiB holds about 30,000 events of 2 KB. The volume of 10 GiB holds two production
  environments, such as staging and production, and 128 ephemeral ones. If an account does not
  fit beside the others, the operator makes it once another environment is removed: an ephemeral
  environment waits for it, and EHOS says why; a production environment is ready without it, and
  its events wait. `events.streams` and `events.accounts` change these numbers. In each
  environment, the operator makes a stream for each application that publishes events. A stream
  deletes a message after 7 days by default, or earlier when the stream is full: it then deletes its
  oldest messages first. `events.streams.maxAgeHours` changes the 7 days. If the
  server loses its volume, the operator makes the streams again. The status of the environment then
  names each application that lost its stream, under `eventsStreamsLost`: reset the relay of each
  of these applications, so that it publishes its events again. The environment page of the console
  shows how each application takes the events that it subscribes to. It shows a subscriber that acknowledges no message, that the server stops, or that loses or will soon
  lose a message which the stream deletes. The operator makes the keys the
  server trusts on its first start, in the Secret `ehos-nats-keys`. Do not delete it. If it is
  deleted, the operator makes new keys at its next start and restarts the server, which then trusts
  only the new keys. Uninstalling EHOS keeps the
  Secret and the volume.
- **The token of the cluster**, if you gave one, expires after 90 days. Run
  `ehosctl install --version <the version that runs>` with the new one as `GHCR_TOKEN`.
- **Removing everything**: `ehosctl server down` removes the server, its network and its disk, with
  every database on it. It releases the server's address, which the provider
  may give to someone else: take it out of whatever admits it first, such as a mail relay's rule or a
  service an application calls ([Deploy an application](#6--deploy-an-application)).
  This cannot be undone, and nothing copies the databases of the applications (#249). You can first
  [copy EHOS's own database](#copy-the-database-of-ehos). `down` says all this, with
  the installation's provider, region and console, and removes nothing until you type the
  installation's name (`ehosctl` 0.25 and later). `--yes` skips the question only with
  `--installation` on the command line, so a script names the server it removes.
  `down` keeps `~/.ehos/<installation>/`, from which `up` makes the server again. If you do not
  make it again, first move two things in that folder to another place: the recovery kits in
  `recovery-kits/`, and the copies of EHOS's database in `backups/`. Then remove
  `~/.ehos/<installation>/`. Then remove its copy and the state passphrase from the shared
  password manager. Keep the passphrase if another installation uses it, or while you keep a copy of
  EHOS's database that it opens. The file of the recovery kit
  ([The recovery kit](#the-recovery-kit)) holds the keys of the snapshots and of these copies. The
  company removes the file only when it keeps none of them.
  An `up` from a copy that stays makes a new server. If no other installation pulls with the
  machine account ([A token for the cluster](#a-token-for-the-cluster)), revoke each of its tokens
  now. Until you revoke a token, it reads the packages for up to 90 days. Remove the account, or
  its access to the packages. Then remove its sign-in and its token from the shared password
  manager and from the recovery kit.
- **Deletion protection**: on AWS and GCP the provider refuses deleting the server from its console,
  its API or its CLI, to anyone who has not lifted it first; whoever may change the instance may
  lift it, so it guards against a mistake, not against a person. On GCP it stops a `tofu destroy`
  run by hand at the server as well, after the destroy has removed the firewall rules, so the server
  stays but cannot be reached: `ehosctl server down`, and `up --replace` when it replaces the
  server, lift the protection first, changing nothing else; should they stop after it, they say so,
  and the next `up` turns it back on. On AWS the module has OpenTofu lift it before it terminates
  the server, so a `tofu destroy` is not stopped there. A server made by an earlier release is
  protected once `ehosctl server up --version <this release or later>` moves it to these modules.
  Oracle and OVHcloud have no such protection on an instance: there, only who may delete instances
  in the account guards it, such as an Oracle IAM policy that denies `INSTANCE_DELETE`
  (ehos-tools#430).
- **Making it again**: `down`, then steps 1 to 7. The address changes, and with it every URL and
  the CA.
- **The address** outlives the server: `up --replace` and another availability domain keep it, and
  only `down` releases it
  ([D-124](adr/0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md)).
  On Oracle, a server made by an EHOS release before 0.11.0 has an ephemeral address instead.
  `ehosctl server up --version 0.11.0` (or later) moves it to a reserved one once. That gives it a
  **new address**, in place, without making the server again. Oracle may give the old one to
  someone else's machine at once, which then answers at every old host name, and sends mail as
  you through a relay that still admits the old address. So:
  - before the move, pause the pipelines that name the console (`EHOSCTL_URL`);
  - at once after it, take the old address out of whatever admits it, such as a mail relay's rule
    or an API key bound to the server's address, and give it the new one;
  - open the tunnel again;
  - run `ehosctl install --version <the version that runs> --host ehos.<a-b-c-d>.sslip.io` with the
    new address (`ehosctl` 0.17 and later), since the console's host still names the old one.
    Every application's address changes with it. It also issues the installation's CA again for the
    new host, with the same key, so replace every copy of its certificate you gave out, such as a
    pipeline's `EHOSCTL_CA_FILE`. Give the pipelines their new `EHOSCTL_URL`, and tell people to
    stop using the old addresses.

  If `up` stops after the old address is deleted but before the new one is attached, the server
  has no public address: run `up` again, which attaches it. A new server that `up` could not give
  its address cannot reach the internet either: run `up` again within fifteen minutes, while its
  first boot still waits for the network. Past them its first boot has failed, and
  `up --replace` makes it again.

### Reserve memory for k3s on a server that runs

A server made with the modules of an EHOS release before 0.47.0 gives all of its memory to pods. If the
pods fill it, k3s can run out of memory. A server made with the modules of 0.47.0 or 0.48.0 has the
reserve, but not the threshold at which [k3s evicts pods](#1--make-the-server). `ehosctl` does not change a
server that runs, so you add them by hand. The steps below set both, and
let pods start after an eviction. They also apply to a server that has only the reserve. An
installation keeps the release of its modules: if you make its server again, give `ehosctl server up`
this release or later as `--version`, or do these steps again.

1. [Open the tunnel](#2--open-the-tunnel), and read the memory of the node:

   ```bash
   KUBECONFIG=~/.ehos/trial/kubeconfig kubectl --context ehos-trial get nodes \
     -o custom-columns=CAPACITY:.status.capacity.memory,ALLOCATABLE:.status.allocatable.memory
   ```

   If `ALLOCATABLE` is 1150976Ki (1 GiB and 100 MiB) less than `CAPACITY`, the server has all of this.
   Stop here.

2. Read the memory that the pods request, in the line `memory` under *Allocated resources*:

   ```bash
   KUBECONFIG=~/.ehos/trial/kubeconfig kubectl --context ehos-trial describe nodes
   ```

3. Read the memory that the pods use, in the last line:

   ```bash
   KUBECONFIG=~/.ehos/trial/kubeconfig kubectl --context ehos-trial top pods -A --sum
   ```

4. Add 1124Mi to each of the two numbers. Compare each sum with `CAPACITY`, where 1Mi is 1024Ki.

   **Do not continue if one of the sums is more than `CAPACITY`.** Leave about 800 MiB between the sum
   for use and `CAPACITY`: in our measurement, an upgrade of EHOS used that much more than normal
   traffic. After the restart in step 6, all pods together must stay below the new `ALLOCATABLE`:

   - If the pods request more, k3s stops running pods that do not fit, production's among them. A
     stopped pod starts again only when there is room for it.
   - If the pods use more, k3s evicts pods, or the kernel stops processes in them, a database's among
     them.

   Give the server more memory first ([Make the server](#1--make-the-server)), or remove ephemeral
   environments.

5. Sign in to the server with your SSH key. `ehosctl server status` gives its address:

   ```bash
   ssh -i <your key> ubuntu@<address of the server>
   ```

   Then add the four settings:

   - `system-reserved` is the reserve.
   - `eviction-hard` is the threshold. It replaces the thresholds that k3s sets itself, so it names the
     two for the disks too.
   - `enable-admission-plugins` lets a pod that requests memory or CPU start after an eviction. It
     replaces the list that k3s sets itself, so it names `NodeRestriction` too.
   - `terminated-pod-gc-threshold` limits the pods that have ended, evicted ones too, that k3s keeps.

   ```bash
   sudo mkdir -p /etc/rancher/k3s/config.yaml.d
   sudo tee /etc/rancher/k3s/config.yaml.d/ehos-memory.yaml <<'EOF'
   kubelet-arg+:
     - system-reserved=memory=1Gi
     - eviction-hard=memory.available<100Mi,imagefs.available<5%,nodefs.available<5%
   kube-apiserver-arg+:
     - enable-admission-plugins=NodeRestriction,PodTolerationRestriction
   kube-controller-manager-arg+:
     - terminated-pod-gc-threshold=200
   EOF
   ```

6. Restart k3s on the server, at a time when no deployment runs:

   ```bash
   sudo systemctl restart k3s
   ```

   If both sums fit, the pods continue to run, so the console and the applications stay up. The
   Kubernetes API does not answer for some seconds. In that time, EHOS cannot deploy.

   If the command fails, or step 7 gets no answer after 2 minutes, delete
   `/etc/rancher/k3s/config.yaml.d/ehos-memory.yaml` and restart k3s again.
   `sudo journalctl -u k3s` gives the reason.

7. Do step 1 again. `ALLOCATABLE` is now 1150976Ki less than `CAPACITY`.

8. On the server, read the two other settings from the last start of k3s:

   ```bash
   sudo journalctl -u k3s | grep -oE 'enable-admission-plugins=[A-Za-z,]+|terminated-pod-gc-threshold=[0-9]+' | tail -n 2
   ```

   The output is `enable-admission-plugins=NodeRestriction,PodTolerationRestriction` and
   `terminated-pod-gc-threshold=200`.

To remove what you added, delete `ehos-memory.yaml` and restart k3s again. A server that had the
reserve before these steps keeps it.

### Collect the server's own logs on a server that runs

The security logs also hold the lines that the server writes for SSH, sudo and k3s. They show who
signed in to the server, who used sudo, and what k3s did. A server made with the modules of this
EHOS release or later writes these lines to a file that EHOS collects. A server made with an earlier
release does not, and `ehosctl` does not change a server that runs. So you add three files by hand.
EHOS removes the arguments and the variables of a sudo command before it keeps the line.

You need this EHOS release or later on the installation, and your SSH key for the server. The steps
do not restart k3s, EHOS or an application.

1. Sign in to the server with your SSH key. `ehosctl server status` gives its address:

   ```bash
   ssh -i <your key> ubuntu@<address of the server>
   ```

2. Check that the server uses rsyslog. The command prints `active`:

   ```bash
   systemctl is-active rsyslog
   ```

   If it prints another word, stop here: without rsyslog, the server writes no line for EHOS.

3. Write the three files. The first makes the directory, the second writes the lines, and the third
   keeps the file small:

   ```bash
   sudo tee /etc/tmpfiles.d/ehos.conf >/dev/null <<'EOF'
   d /var/log/ehos 2750 syslog root -
   d /var/log/ehos-apiserver 0750 root root -
   f /var/log/ehos-apiserver/audit.log 0640 root root -
   EOF
   sudo tee /etc/rsyslog.d/40-ehos.conf >/dev/null <<'EOF'
   template(name="ehos_node" type="list" option.jsonf="on") {
     property(outname="time" name="timereported" dateFormat="rfc3339" format="jsonf")
     property(outname="host" name="hostname" format="jsonf")
     property(outname="program" name="programname" format="jsonf")
     property(outname="pid" name="procid" format="jsonf")
     property(outname="level" name="syslogseverity-text" format="jsonf")
     property(outname="message" name="msg" format="jsonf")
   }
   if ($programname == ["sshd", "sshd-session", "sudo", "k3s"]) then {
     action(type="omfile" file="/var/log/ehos/node.log" template="ehos_node" fileOwner="syslog" fileGroup="root" fileCreateMode="0640")
   }
   EOF
   sudo tee /etc/logrotate.d/ehos >/dev/null <<'EOF'
   /var/log/ehos/node.log {
     daily
     rotate 7
     missingok
     notifempty
     compress
     delaycompress
     create 0640 syslog root
     postrotate
       /usr/lib/rsyslog/rsyslog-rotate
     endscript
   }
   EOF
   ```

4. Make the directory, then restart rsyslog. The system's journal keeps the lines that arrive
   during the restart:

   ```bash
   sudo systemd-tmpfiles --create /etc/tmpfiles.d/ehos.conf
   sudo systemctl restart rsyslog
   ```

5. Read the newest sudo command in the file. It is a line of JSON with the command that you ran:

   ```bash
   sudo grep COMMAND= /var/log/ehos/node.log | tail -n 1
   ```

   If there is no line, run `sudo rsyslogd -N1`, which gives an error in the rule. Then run
   `ls -ld /var/log/ehos`. It must show the owner `syslog` and the group `root`.

6. In the console, open **Installation**, **Logs**, **Security**. Search for `COMMAND=`. The line
   shows the name of the node, who ran the command and the program, without its arguments.

   If the installation keeps no logs of its own (`telemetry.store.enabled` is `false`), the console
   says that EHOS cannot read the logs. Search for the same line at the destination of the logs.

EHOS does not tell you when these lines stop. If you make the server again, give `ehosctl server up`
this release or later as `--version`, or do these steps again.

To stop the lines, delete the three files and restart rsyslog. Then delete the file with the lines
that the server still keeps:

```bash
sudo rm /etc/tmpfiles.d/ehos.conf /etc/rsyslog.d/40-ehos.conf /etc/logrotate.d/ehos
sudo systemctl restart rsyslog
sudo sh -c 'rm -f /var/log/ehos/node.log*'
```

EHOS keeps the lines that it already took until the retention of the security logs ends.

### Record who changed the cluster on a server that runs

The security logs also hold the audit log of the Kubernetes API: who changed something in the
cluster, what they changed and when. It also has each read of a Secret and each command that
a person runs in a pod. A server made with the modules of this EHOS release or later writes it.
A server made with an earlier release does not. You add two files by hand and restart k3s once.

You need this EHOS release or later on the installation, and your SSH key for the server. The
Kubernetes API does not answer for some seconds during the restart, and nothing can deploy then. The
pods keep running.

1. Do steps 1 to 4 of
   [Collect the server's own logs on a server that runs](#collect-the-servers-own-logs-on-a-server-that-runs)
   with the files of this release, also if you did them before. The first file now makes the
   directory of the audit log too.

2. Check that the audit log is there. The command prints `640 root:root`:

   ```bash
   sudo stat -c '%a %U:%G' /var/log/ehos-apiserver/audit.log
   ```

   If it prints an error, do step 1 again. Without this file, EHOS cannot read what the
   API server writes.

3. Write the policy, which says what the API server records. It never records the body of
   a request, so no value of a Secret is in the log:

   ```bash
   sudo tee /etc/rancher/k3s/ehos-audit-policy.yaml >/dev/null <<'EOF'
   # What the API server writes to its audit log (EHOS, D-264). The first rule that matches decides.
   apiVersion: audit.k8s.io/v1
   kind: Policy
   rules:
     # A refused change of a Secret can quote its value in the answer, which is not written.
     - level: Metadata
       omitStages: [ResponseComplete, Panic]
       verbs: [create, update, patch]
       resources:
         - {group: "", resources: [secrets, "secrets/*"]}
     # Each request for a Secret or a service account's token, a read too, whoever sends it.
     - level: Metadata
       omitStages: [RequestReceived]
       resources:
         - {group: "", resources: [secrets, serviceaccounts/token]}
     # Each way into a pod, and its output.
     - level: Metadata
       omitStages: [RequestReceived]
       resources:
         - {group: "", resources: [pods/exec, pods/attach, pods/portforward, pods/proxy, pods/log, pods/ephemeralcontainers, services/proxy, nodes/proxy]}
     # A write to these states can change labels, which the cluster's rules trust.
     - level: Metadata
       omitStages: [RequestReceived]
       verbs: [update, patch]
       resources:
         - {group: "", resources: [namespaces/status]}
     - level: Metadata
       omitStages: [RequestReceived]
       userGroups: ["system:serviceaccounts"]
       verbs: [update, patch]
       resources:
         - {group: "", resources: [pods/status]}
     # The cluster's own components report states all the time.
     - level: None
       users: &cluster ["system:apiserver", "system:kube-controller-manager", "system:kube-scheduler", "system:kube-proxy", "system:k3s-supervisor", "system:k3s-controller", "k3s-cloud-controller-manager"]
       resources: &status
         - {group: coordination.k8s.io, resources: [leases]}
         - {group: "", resources: [events]}
         - {group: events.k8s.io}
         - {group: authentication.k8s.io, resources: [tokenreviews]}
         - {group: authorization.k8s.io}
         - {group: "", resources: ["*/status"]}
         - {group: apps, resources: ["*/status"]}
         - {group: batch, resources: ["*/status"]}
         - {group: policy, resources: ["*/status"]}
         - {group: networking.k8s.io, resources: ["*/status"]}
         - {group: apiextensions.k8s.io, resources: ["*/status"]}
         - {group: apiregistration.k8s.io, resources: ["*/status"]}
         - {group: flowcontrol.apiserver.k8s.io, resources: ["*/status"]}
         - {group: postgresql.cnpg.io, resources: ["*/status"]}
         - {group: cert-manager.io, resources: ["*/status"]}
     - level: None
       userGroups: ["system:serviceaccounts", "system:nodes"]
       resources: *status
     # Every other write, whoever sends it.
     - level: Metadata
       omitStages: [RequestReceived]
       verbs: [create, update, patch, delete, deletecollection]
     # The other reads of the cluster's own components and of workloads.
     - level: None
       users: *cluster
     - level: None
       userGroups: ["system:serviceaccounts", "system:nodes"]
     - level: None
       nonResourceURLs: ["/healthz*", "/livez*", "/readyz*", "/version", "/api", "/api/*", "/apis", "/apis/*", "/openapi/*"]
     # What is left is a person's.
     - level: Metadata
       omitStages: [RequestReceived]
   EOF
   ```

4. Tell k3s to use it. This file adds to the configuration of k3s and replaces nothing in it:

   ```bash
   sudo mkdir -p /etc/rancher/k3s/config.yaml.d
   sudo tee /etc/rancher/k3s/config.yaml.d/ehos-audit.yaml >/dev/null <<'EOF'
   kube-apiserver-arg+:
     - audit-policy-file=/etc/rancher/k3s/ehos-audit-policy.yaml
     - audit-log-path=/var/log/ehos-apiserver/audit.log
     - audit-log-maxsize=10
     - audit-log-maxbackup=24
     - audit-log-maxage=8
   EOF
   ```

5. Restart k3s, then wait until the command prints the node as `Ready`:

   ```bash
   sudo systemctl restart k3s
   sudo k3s kubectl get nodes
   ```

   If k3s does not start, remove the file of step 4 and restart k3s again. The server then runs as
   before:

   ```bash
   sudo rm /etc/rancher/k3s/config.yaml.d/ehos-audit.yaml
   sudo systemctl restart k3s
   ```

6. In the console, open **Installation**, **Logs**, **Security**. Search for `system:admin`. A line
   shows who made the request, what the request did and to which object.

The server keeps 250 MB of the audit log at most. The file on the server also has the arguments of
the commands that people run in pods, which can hold a password. Only root and the log collector of
EHOS read it. EHOS removes the arguments before it keeps the line.

The name in a line is the name in the person's certificate, which `ehosctl server tunnel` gives to
each installation administrator. A person who uses the admin file of k3s is `system:admin` in the
line, so do not share that file.

To stop the audit log:

1. Remove the settings. If you added the log to the server by the steps above, remove the file of
   step 4:

   ```bash
   sudo rm /etc/rancher/k3s/config.yaml.d/ehos-audit.yaml
   ```

   If the server has the log from its first boot, the settings are in `/etc/rancher/k3s/config.yaml`.
   Remove the 5 items there that start with `audit-`.

2. Do not remove the policy while a setting names it: k3s then does not start. This command must
   print nothing:

   ```bash
   sudo grep -rs 'audit-policy-file' /etc/rancher/k3s/config.yaml /etc/rancher/k3s/config.yaml.d
   ```

3. Restart k3s, and make sure that the cluster answers:

   ```bash
   sudo systemctl restart k3s
   sudo k3s kubectl get nodes
   ```

4. Remove the policy and the log that the server still keeps. Leave the directory, which the log
   collector has open:

   ```bash
   sudo rm /etc/rancher/k3s/ehos-audit-policy.yaml
   sudo sh -c 'rm -f /var/log/ehos-apiserver/audit*.log'
   ```

### Remove the role `ehos_sessions` that EHOS 0.24.0 to 0.28.0 left

EHOS 0.24.0 to 0.28.0 made a database role, `ehos_sessions`, on each data instance with an
application's database. That role can read and change the data of every application on its
instance. Its password is in the Secret `ehos-sessions-<instance>` in `ehos-data`. Nothing in EHOS
uses the role, and EHOS 0.29.0 and later remove it:

1. The operator takes from the role its sign-in, its right to make roles, its memberships and its
   password, on every instance.
2. Each deployment with a database runs its grants again, which take back what the role holds on
   that application's schema.
3. CloudNativePG then drops the role.

These steps need nothing from you, except on an instance where no deployment runs grants for a
schema that the role holds. That is an instance that keeps the schema of a removed deployment, or
an instance restored from a backup made with EHOS 0.24.0 to 0.28.0. Do the steps below after the
upgrade.

1. See what each instance waits for:

   ```bash
   kubectl -n ehos-data get database -o custom-columns='DATABASE:.metadata.name,WAITS:.metadata.annotations.ehos\.empowered\.house/sessions-role-waits'
   ```

   An instance with `<none>` has no `ehos_sessions`, or waits for nothing from you. If an instance
   waits for "CloudNativePG to disarm ehos_sessions", the role can still sign in there: look at
   CloudNativePG's operator first. If an instance waits for the grants of a deployment, look at
   that deployment's condition `DataReady`.

2. Do steps 3 to 5 for each data instance. Find the instance's primary pod:

   ```bash
   pod=$(kubectl -n ehos-data get pod -l cnpg.io/cluster=<instance>,cnpg.io/instanceRole=primary -o name)
   ```

3. End the connections that were open as `ehos_sessions` before the upgrade. The role cannot sign
   in again, but its open connections stay, also after CloudNativePG drops the role. A connection
   whose role is gone shows no role name, so the statement also ends those:

   ```bash
   kubectl -n ehos-data exec "$pod" -c postgres -- psql -d apps -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE backend_type = 'client backend' AND (usename = 'ehos_sessions' OR usename IS NULL)"
   ```

4. List the roles that are not named as EHOS and CloudNativePG name theirs. Anyone with the
   password of `ehos_sessions` could make a role, and such a role stays after `ehos_sessions` is
   dropped. Nothing records which roles it made, so the list is a start, not a proof:

   ```bash
   kubectl -n ehos-data exec "$pod" -c postgres -- psql -d apps -c "SELECT rolname, rolcanlogin FROM pg_roles WHERE NOT rolname ~ '^(pg_|ehos_.*_(owner|app)$)' AND rolname NOT IN ('postgres', 'streaming_replica', 'apps_owner', 'ehos_sessions')"
   ```

   If the list is not empty, find out who made each role before you drop it.

5. If the instance waits for "CloudNativePG to drop ehos_sessions" and says that "some objects
   depend on it", a schema still grants to the role. Take from `ehos_sessions` all that it holds
   in the database `apps`:

   ```bash
   kubectl -n ehos-data exec "$pod" -c postgres -- psql -d apps -c 'DROP OWNED BY ehos_sessions'
   ```

   The statement removes the privileges of the role, and the objects it owns. It owns no object
   that EHOS made. In 1 minute or less, CloudNativePG drops the role, and the instance shows
   `<none>` in step 1.

6. Delete the Secret of the role, for every instance. Once an instance shows `<none>` in step 1,
   or waits only for the drop, the role there has no password, and the Secret opens nothing:

   ```bash
   kubectl -n ehos-data get secret -o name | grep '^secret/ehos-sessions-' | xargs -r kubectl -n ehos-data delete
   ```

### Share an installation with another installation administrator

An installation administrator makes and removes the server with `ehosctl server`, and installs and
upgrades EHOS with `ehosctl install` and `upgrade`. A developer who deploys an application is not
one. Invite a developer as a person (step 4), and give them `ca.crt` only.

`ehosctl server handover --installation <installation> --email <their email>` prints the steps of
this section, with the values of your installation.

Keep these in a password manager that the installation administrators share:

- the state passphrase;
- if the cluster pulls private images, the token of the machine account
  ([A token for the cluster](#a-token-for-the-cluster)).

The copy of `~/.ehos/<installation>/` does not go in the shared password manager.
`ehosctl server export` writes it to a file that only the key of the person opens (below).

The company that owns the installation keeps its recovery kit in a password manager of its own
([The recovery kit](#the-recovery-kit)). The recovery kit holds the key of OpenBao and the 2FA
key. If the shared password manager holds a copy of one of these keys, move that copy to
the password manager of the company. If it holds the SSH key that every installation administrator
shared before each had their own, delete that key after `ehosctl server admin remove shared`.

Do not share these:

- an SSH key: each installation administrator has a key of their own, which `admin add` puts on
  the server;
- the access to the cloud account: the company gives each installation administrator a sign-in and
  a role of their own ([Who owns the installation](#who-owns-the-installation)). On GCP,
  `roles/compute.admin` on the project is enough for `ehosctl server`, since the server has no
  service account. Do not give Owner or Editor;
- the GitHub token that reads EHOS's releases: each installation administrator makes their own;
- the key of OpenBao, the 2FA key and the recovery kit. With the `kubeconfig` that
  `ehosctl server tunnel` writes, the person can read both keys from the cluster.

**The cloud role reads every secret.** The key of OpenBao, the encryption key of k3s and the data
of OpenBao are on the one disk of the server. A person who may copy that disk can read the value of
every secret that people supplied. On GCP, `roles/compute.admin` may make a snapshot of the disk.
Give the cloud role to installation administrators only.

To add an installation administrator:

1. The person makes an SSH key on their workstation:
   `ehosctl server admin key --installation <installation>`. The command makes
   `~/.ssh/ehos_<installation>_admin` if it is not there, and prints its fingerprint. They send you
   the `.pub` file. The private key stays on their workstation.
2. Add the person with their name as an installation administrator:

   ```bash
   ehosctl server admin add <name> --public-key <their key>.pub --installation <installation>
   ```

3. Compare the fingerprint that the report shows with the one that `admin key` showed on their
   workstation. If the two differ, remove the person at once.
4. Give the person the items of the shared password manager, and a copy of the installation, as
   below. Their `ehosctl server tunnel` writes a `kubeconfig` with a certificate of their own.

[The installation administrators of a server](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-admin.md)
says what `admin add`, `admin remove` and `admin list` do.

**One installation administrator owns the state.** OpenTofu keeps the state of the server in a
file on the workstation that ran `up`. Two copies of it diverge. An `up` from an old copy can make
a second server, and a `down` from it can remove resources that the current server uses. The
installation administrator who owns the state does not see it. Until the state is shared and locked
(#251), only that installation administrator runs `ehosctl server up` and `down`. `ehosctl` keeps
this rule: it refuses `up` and `down` in a copy. The others keep the copy to open the tunnel, and
to restore the installation if that workstation is lost.

SSH admits only the addresses of the entries of the installation. An entry has one or more blocks,
and usually a name. An entry that an `ehosctl` before 0.68.0 wrote has no name. `allow` needs
`ehosctl` 0.68.0 or later. The first `up` writes the entry of the first installation
administrator, and each later `up` keeps every entry. If the others must open the tunnel, the
installation administrator who owns the state adds an entry for each of them:

```bash
ehosctl server allow --installation <installation> --name <their name> --address <their address>
```

Give each block of the entry as `--address`: the entry gets these blocks alone. `allow` changes the
firewall rule of SSH, and nothing else on the server. A copy refuses `allow`. To see the entries,
run `ehosctl server allow --installation <installation> --list`. To remove one, run
`ehosctl server allow --installation <installation> --remove <name>`, or give the block of an
entry without a name. `ehosctl` refuses to remove the last entry.

To give a copy, and keep the state, run this with the `.pub` file of the person:

```bash
ehosctl server export --installation <installation> --to <their key>.pub
```

To hand the state over, add `--hand-over`. After this, `ehosctl` refuses `up` and `down` on your
workstation, and the person owns the state.

The command writes `ehos-<installation>-<date>.age` in the current directory, readable by you
alone. Only the key of the person opens it, so you can send it by any channel. It holds the state
passphrase: remove the file when the person has imported it. A copy is current until the next
`up`, `allow` or `admin remove`. Export it again after each of these, for each person who keeps a
copy. An `up --force` from an older copy applies the SSH entries of that copy.

`export` does not write over a file. A second export of the day has the same default name, so give
each export its own file with `--output`, for example `--output ehos-<installation>-<person>.age`.

A copy is not a recovery kit, because it holds no key of the cluster. For the company, write a
recovery kit with `ehosctl server recovery-kit` ([The recovery kit](#the-recovery-kit)).

The file leaves out what the next commands write again: `tofu/`, the files of the tunnel, and
`kubeconfig`, the administrator credential of the cluster.
[Giving an installation to another installation administrator in a file](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-export.md)
says what the file holds, and what `import` refuses.

Both workstations need `ehosctl` 0.64.0 or later, and age 1.3.2 through mise:
`mise install aqua:FiloSottile/age@1.3.2`.

To import the file on the workstation of the person:

1. Run `ehosctl server import <file>`. If `~/.ehos/<installation>/` is there, such as an older
   copy, add `--force`. `import` then moves the folder to
   `~/.ehos/<installation>.before-import-<time>`. The command opens the file with
   `~/.ssh/ehos_<installation>_admin`, or with the key that `--ssh-key` gives. It puts the copy in
   `~/.ehos/<installation>/`. It keeps the state passphrase in macOS's keychain, or in the Secret
   Service on Linux. `ehosctl server` reads it there when `EHOS_STATE_PASSPHRASE` is not set.
2. Run the commands that `import` prints:
   - After a hand-over, `ehosctl server allow --installation <installation>`, then
     `ehosctl server tunnel`. `allow` gives the entry with your user name on this computer the
     public addresses of your computer, and changes nothing else on the server. If your entry has
     another name, add `--name <your entry>`.
   - For a copy, `ehosctl server tunnel` alone. Send your public IPv4 address to the owner of the
     state, who adds it with `ehosctl server allow --name <your name> --address <your address>`.
3. Run `ehosctl install --installation <installation> --version <the version that runs>`. It adds
   the installation to the configuration of `ehosctl`. Without `GHCR_TOKEN`, the cluster keeps the
   token that it holds.
4. Remove the file.

If the owner of the state cannot run `up` or `down` any more, a copy takes the state over with
`ehosctl server up --installation <installation> --force`. Every other copy is then stale. Do this
only when the owner agrees, or when no owner is left.

If an installation administrator leaves:

1. The company removes their access to the cloud account, and reads its audit log, as steps 1
   and 2 of
   [Get in when no installation administrator is left](#get-in-when-no-installation-administrator-is-left)
   say. Disable them as a person in EHOS.
2. If the cluster pulls with their own token, move it to the token of the machine account before
   they revoke theirs. Run `ehosctl install --version <the version that runs>` with that token as
   `GHCR_TOKEN`. The cluster pulls its images with the token of the last `install` or `upgrade`.
   If their token is revoked first, the cluster cannot pull a new image.
3. If they could read the token of the machine account, replace it. Make a new token for the
   machine account, and run `ehosctl install` with it as in step 2. Then revoke the old token. If
   they could sign in as the machine account, change its password and its 2FA first, and
   revoke each of its tokens except the new one. Check its email address, its recovery codes, its
   SSH keys and the applications that it authorized. Put the new token in the shared password
   manager. Put it in the recovery kit of the company too, with the sign-in if it changed
   ([The recovery kit](#the-recovery-kit)).
4. Remove their key and their access to the cluster:

   ```bash
   ehosctl server admin remove <name> --installation <installation>
   ehosctl server admin list --installation <installation>
   ```

   On GCP, `admin remove` refuses while their key is the provisioning key. First run
   `ehosctl server up --installation <installation> --provisioning-key <your key>.pub`,
   with the key of an installation administrator who stays.
   If the list shows `shared`, the key that every installation administrator shared before each had
   their own, run `ehosctl server admin remove shared --installation <installation>` too.
5. Keep only the SSH entries of the people who stay. `admin remove` removes the entry with the
   name of the person, but not an entry with another name, an entry without a name, or the last
   entry. From a copy, it prints the command that the owner of the state runs.
   1. Give each person who stays an entry with their addresses:
      `ehosctl server allow --installation <installation> --name <name> --address <address>`.
   2. List the entries: `ehosctl server allow --installation <installation> --list`.
   3. Remove each entry that is not of a person who stays, an entry without a name too:
      `ehosctl server allow --installation <installation> --remove <name or block>`.

   SSH then refuses the addresses of the person who left. If a person who stays has an address or
   a block of the person who left, such as a shared office network, SSH still admits it. Make
   such a block narrower if you can.
6. Keep the snapshots of OpenBao and the recovery kit where the person who left cannot reach
   them. With the key of OpenBao, they can read every snapshot. `ehosctl` cannot rotate the key yet
   ([Rotate the key of OpenBao](#rotate-the-key-of-openbao)).
7. The owner of the state writes a new recovery kit, with a new passphrase
   ([The recovery kit](#the-recovery-kit)). Steps 4 and 5 changed the server. If the person kept an
   old file and its passphrase, they can still read the keys and the state passphrase in it.

An SSH session that the person has open stays open after `admin remove`, with `sudo`. After step 5,
end each open SSH connection on the server with `sudo pkill -u ubuntu sshd`. This also ends your
own connection and the tunnels of the others. It does not end a process that the person started,
such as a `tmux` session, a job under `sudo` or a timer. Look for these with
`ps -eo user,pid,lstart,cmd` and `systemctl list-timers`. The
certificate of their own that `tunnel` gave them stops working at once. A kubeconfig with the
administrator certificate of k3s does not: `tunnel` wrote it with the shared key, or with `ehosctl`
0.49.0 or earlier. It works for up to a year from the server and from inside the cluster
([The installation administrators of a server](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-admin.md)).
A person who had root can have left access in another place, such as another user or a scheduled
job. `admin list` shows the keys of the user `ubuntu` and each
binding to `cluster-admin`. If you do not trust them, make a new server.

`ehosctl` cannot change the state passphrase or the credentials of the cluster yet (#1115): what
they could read stays valid.

### Get in when no installation administrator is left

If no installation administrator is left, the company that owns the installation gets in through
its cloud account. It needs no installation administrator and not the company that built the
installation. This section is for GCP, and for Oracle Cloud on a server made with EHOS 0.34.0 or
later. On AWS, OVHcloud and an older Oracle Cloud server, a new SSH key makes the server again.

Prerequisites:

- On GCP, a sign-in to the project with a role that changes its roles, such as Owner.
- On Oracle Cloud, a sign-in to the tenancy as a member of the group `Administrators`, and the
  `oci` command with an API key of your own.
- The recovery kit of the company ([The recovery kit](#the-recovery-kit)): the file and its
  passphrase, and the token of the machine account if the cluster pulls images with one. If the file
  or its passphrase is lost, do steps 1 and 2, then follow
  [Without a current copy](#without-a-current-copy).
- `ehosctl` 0.77.0 or later, which opens the file.

1. Remove the access to the cloud account of each person who left and of the company that built
   the installation:
   - On GCP, remove every role in the project. Look also at the roles on each service account, and
     on the folder or organization above the project. List the keys of each service account, and
     delete each key that nobody accounts for.
   - On Oracle Cloud, remove each of them from the groups of the tenancy, and delete their API
     keys, auth tokens and customer secret keys. Read the policies of the tenancy, and delete each
     statement that gives them access by another group or a dynamic group. Whoever may update the
     instance (`use instances`) can put a key on the server: make sure that only the company has
     that right, and that no dynamic group matches the instance.
2. Read the audit log of the account since they left. On GCP:

   ```bash
   gcloud logging read 'logName="projects/<project>/logs/cloudaudit.googleapis.com%2Factivity" AND timestamp>="<date>"' \
     --project <project> --format 'table(timestamp, protoPayload.authenticationInfo.principalEmail, protoPayload.methodName, protoPayload.resourceName)'
   ```

   On Oracle Cloud:

   ```bash
   oci audit event list --compartment-id <tenancy OCID> --start-time <date> --end-time <now> \
     --all --query 'data[].{time:"event-time", who:data."identity"."principal-name", what:"event-type", on:data."resource-name"}' \
     --output table
   ```

   Look for changes to the metadata of the instance `ehos-<installation>`, to the metadata of the
   project on GCP, and to its firewall (the
   security list on Oracle Cloud). Look also for firewall policies on GCP, and for network security
   groups on Oracle Cloud. Look for snapshots, boot volume backups and clones, disk images
   and machine images, and to whom they were shared or exported. A copy of the disk reads every
   secret. Delete each copy that you do not need, and replace the secrets that people
   supplied if a copy left the project.
3. Make sure that the copy is current. An `up` from an old copy can make a second server, or stop
   halfway.
   1. Run `ehosctl server import <file>` with the passphrase of the file. If
      `~/.ehos/<installation>/` is there, add `--force`: `import` moves the folder to
      `~/.ehos/<installation>.before-import-<time>`. It puts the copy in
      `~/.ehos/<installation>/`, and prints "Exported": the time when the file was made. It keeps
      the state passphrase in the keychain of your computer, or says how to read it from the file.
      It writes neither the key of OpenBao nor the 2FA key to the computer or the cluster. Keep the
      file, which still holds them.
   2. Run the command of step 2 again, from 1 day before that time. "Exported" is not the time of
      the state: a copy that is already old can be exported again. If you do not know that the
      owner of the state made the file right after an `up`, start from the day when the server
      was made. If the audit log does not reach back to that day, the copy can be old: follow
      [Without a current copy](#without-a-current-copy).
   3. Look for each line after that time that makes, replaces or removes the instance
      `ehos-<installation>`, its address, its network or its firewall, whoever made it. The audit
      log gives the time in UTC.

   On GCP, the method of such a line ends in `insert` or `delete`. On Oracle Cloud, its event type
   holds `Launch`, `Create`, `Terminate` or `Delete`, as in
   `com.oraclecloud.computeApi.LaunchInstance.end`. If you find such a line, the copy is old: do not
   run `up` from it. Follow [Without a current copy](#without-a-current-copy) instead.

   A change in place does not make the copy old. `up` sets the values of the copy again: the
   addresses that SSH admits, and the size of the server, which restarts it. If the server was
   resized after the copy, give `up` the size it has now (`--instance-type`, or `--ocpus` and
   `--memory-gb`).

   Without `--replace`, `up` refuses a plan that removes or replaces a resource, and changes
   nothing. It does not refuse a plan that makes one. If `up` refuses because the plan removes or
   replaces a resource, the copy is old too. Do not run it again with `--replace`. That makes the
   server again without its disk. Follow [Without a current copy](#without-a-current-copy).
4. If the copy is old, remove `~/.ehos/<installation>/`, and follow
   [Without a current copy](#without-a-current-copy).
5. Make a new SSH key for the company: `ssh-keygen -t ed25519 -f ~/.ssh/<installation>_owner`.
6. Make that key the provisioning key, and name yourself an installation administrator with it. If
   `import` did not keep the state passphrase in the keychain, set `EHOS_STATE_PASSPHRASE` to it:

   ```bash
   ehosctl server up --installation <installation> --ssh-key ~/.ssh/<installation>_owner \
     --provisioning-key ~/.ssh/<installation>_owner.pub --administrator <your name> --force
   ```

   The copy in the recovery kit does not own the state: `--force` takes the state over.

   The server keeps its disk and its address. The report shows your name. On Oracle Cloud, a timer
   on the server adds your key within 2 minutes, and `up` waits for it. On GCP, the old
   provisioning key leaves the metadata of the instance; on Oracle Cloud, it stays in the metadata
   that Oracle set when it made the instance, which changes nothing on the server. It logs in from
   the line of an installation administrator, or from `shared`, until step 7 removes it.

   From the copy of the kit, `up` keeps the SSH entries of the copy, and does not add your address.
   If `up` stops because SSH does not answer, admit your address, then run `up` again with the
   same options:

   ```bash
   ehosctl server allow --installation <installation> --name <your name>
   ```

   `allow` works here because `up --force` took the state over before the apply. If `up` stops
   after the apply for another reason, run it again with the same options.
7. Add the new installation administrator, and remove each person who left:

   ```bash
   ehosctl server admin add <name> --public-key <their key>.pub --installation <installation>
   ehosctl server admin remove <name of a person who left> --installation <installation>
   ehosctl server admin list --installation <installation>
   ```

   If the list shows `shared`, run `ehosctl server admin remove shared` too. The list shows the keys
   in the file of the user `ubuntu`, and each binding to `cluster-admin`. Remove each one that you
   do not know. A person who left had root on the server, and can have left access in another
   place, such as another user or a scheduled job. If you do not trust them, make a new server.
8. Give the new installation administrator what
   [Share an installation with another installation administrator](#share-an-installation-with-another-installation-administrator)
   names. They run `ehosctl server tunnel` with their key.
9. Do steps 2, 3, 5 and 6 of "If an installation administrator leaves" in that section, and end
   the open SSH sessions as the paragraph after those steps says: the token that the cluster
   pulls with, the SSH entries, the open sessions, and OpenBao.
10. Write a new recovery kit on this computer, which owns the state now
    ([The recovery kit](#the-recovery-kit)). Give it a new passphrase.

You stay an installation administrator with the provisioning key. On GCP, `admin remove` refuses
to remove you while your key is the provisioning key. Keep the private key where only the company
reaches it, apart from the recovery kit: it is the way in next time. On Oracle Cloud, the server adds a key from the metadata only
when the key there changes: if the key in the metadata is yours already and does not log in, put
another key there first, wait 2 minutes, then put yours back.

#### Without a current copy

Use `ehosctl server adopt` when the copy of `~/.ehos/<installation>/` is old, or when the copy or
the passphrase is lost. It writes a new state from the cloud account. It changes nothing in the
account. It needs `ehosctl` 0.58.0 or later, and it works on GCP and Oracle Cloud.

> **On Oracle Cloud, use `ehosctl` 0.61.0 or later.** With a state from an older `adopt`, the next
> `up` deletes the reserved public address of the server and makes no new one. The domain of the
> installation then points to an address that the server no longer has, and the address does not
> come back. `up` from 0.61.0 refuses such a state and changes nothing. If an older `adopt` wrote
> the state, move `~/.ehos/<installation>` aside and run `adopt` again.

Do steps 1 and 2 of [Get in when no installation administrator is left](#get-in-when-no-installation-administrator-is-left) first. A person who still has access to the account can
change the server while you adopt it.

1. If you restored a copy, move it aside. `adopt` refuses a folder that holds a state:

   ```bash
   mv ~/.ehos/<installation> ~/.ehos/<installation>.old
   ```

2. Make a new state passphrase of at least 16 characters in the password manager of the company,
   and save it there first. Do not use the passphrase of the old copy: the people who left can know
   it. Then paste this command. If `State passphrase:` does not show, press Enter. When it shows,
   paste the passphrase, then press Enter. The terminal does not show the passphrase:

   ```bash
   printf 'State passphrase: ' && IFS= read -rs EHOS_STATE_PASSPHRASE && echo && [ -n "${EHOS_STATE_PASSPHRASE:+set}" ] && export EHOS_STATE_PASSPHRASE && echo 'The passphrase is set.'
   ```

   If `The passphrase is set.` does not show, the passphrase was empty: run the command again.

3. On GCP, sign in with `gcloud auth login` and `gcloud auth application-default login`. `adopt`
   lists the resources with the first, and OpenTofu reads them with the second. The account must
   be able to read the firewall policies in effect on a network, as the owner of the project can.
   On Oracle Cloud, `adopt` uses the profile `DEFAULT` of `~/.oci/config`, or the profile that
   `--oci-profile` names. `adopt` does not record this profile. Its user must be able
   to list the compartments of the tenancy, and to read the network and compute resources of each
   compartment. These statements in a policy of the root compartment give the rights to a group
   that the user is a member of:

   ```text
   Allow group <group> to inspect compartments in tenancy
   Allow group <group> to read virtual-network-family in tenancy
   Allow group <group> to read instance-family in tenancy
   Allow group <group> to inspect volume-family in tenancy
   ```

   If the group is in an identity domain other than `Default`, write it as
   `group '<domain>'/'<group>'`. `adopt` needs no right to change a resource.

4. Make the SSH key of step 5 of [Get in when no installation administrator is left](#get-in-when-no-installation-administrator-is-left). Then write the new state:

   ```bash
   # GCP
   ehosctl server adopt --installation <installation> --provider gcp --gcp-project <project> \
     --ssh-key ~/.ssh/<installation>_owner
   # Oracle Cloud
   ehosctl server adopt --installation <installation> --provider oci \
     --ssh-key ~/.ssh/<installation>_owner
   ```

   On Oracle Cloud, add `--oci-profile <profile>` if the profile of step 3 is not `DEFAULT`.
   If `adopt` refuses, read the paragraphs after step 6.
5. Go on with step 6 of [Get in when no installation administrator is left](#get-in-when-no-installation-administrator-is-left): `up` with your provisioning key and your name. Skip
   step 4 there, because the folder is new. `adopt` keeps no address, so this `up` admits SSH from
   the addresses of your computer alone. A person who left can have added an address to the
   firewall. After this `up`, admit an address that `adopt` printed only when the audit log shows
   who added it:
   `ehosctl server allow --installation <installation> --name <entry> --address <address>`.
   An `allow` before this `up` writes an entry, and `up` then does not admit your computer.
   On Oracle Cloud, give `up`
   `--oci-profile` with a profile that can change the server, unless that profile is `DEFAULT`.
   `up` records the profile.
6. If `~/.ehos/<installation>.old/` holds copies of EHOS's database in `backups/`, or recovery kits in
   `recovery-kits/`, move those that you want to keep to another place.
7. Write a new recovery kit ([The recovery kit](#the-recovery-kit)). It holds the new folder and the
   new passphrase. Keep the old recovery kit as long as that section says: it holds the passphrase
   that opens the old copies. Remove the old copy of the folder and its passphrase from the password
   manager that the installation administrators share. Delete `~/.ehos/<installation>.old`.

`adopt` finds each resource of the module by its name, `ehos-<installation>`. It also lists some
other resources on the network of the module:

- on GCP, the firewall rules, the subnets and the instances on the network, the network
  interfaces of the server on another network, and the firewall policies that apply to the network;
- on Oracle Cloud, in the root compartment of the tenancy and in each compartment under it, the
  gateways of each kind, the route tables, the security lists, the network security groups, the
  subnets, the DRG attachments and the instances attached to the subnet. With many compartments,
  this takes some minutes.

It refuses if a resource of the module is missing, if one is there two times, or if one of those
other resources is not one that the module makes. The refusal names each resource, and `adopt`
writes nothing. On GCP, a folder or the organisation can set a hierarchical firewall policy, which
the owners of the project cannot remove. `adopt` does not refuse it. It shows a warning for each
rule of such a policy that lets traffic in to the server or mirrors it. Compare each rule with the
audit log of the organisation.

`adopt` does not list other kinds of resources, such as a route or a peering on GCP. The audit log
of step 2 of
[Get in when no installation administrator is left](#get-in-when-no-installation-administrator-is-left)
shows them. `ehosctl` before 0.60.0 lists only the root compartment on Oracle Cloud, and does not
list the firewall policies or the other network interfaces on GCP.

If the refusal names two networks or two servers `ehos-<installation>`, an `up` from an old copy
can have made the second. Keep the server, with its network, that serves the installation and holds
its databases: the domain of the installation resolves to its public address, and the audit log
shows when it was made. If the domain and the audit log do not point to the same server, remove
neither: get in by hand as [If adopt refuses](#if-adopt-refuses) says.

Before you remove any resource that `adopt` names, find who made it and what uses it, in the audit
log and in the console. You cannot undo a deletion.

- If `adopt` names two resources of one kind, such as two internet gateways, keep the one that the
  server uses, such as the gateway that its route table names. Remove only the other. If you
  cannot tell which one the server uses, remove neither.
- Remove a resource only if nothing else needs it. Then run `adopt` again.
- If a resource must stay, get in by hand as [If adopt refuses](#if-adopt-refuses) says.

`adopt` then plans with the new state. If the plan makes, removes or replaces a resource, `adopt`
refuses. The server can then be from an older release of EHOS than the newest. Run `adopt` again
with `--version` and that release. A copy of the folder names its release in `release/release.json`.
If the plan changes a resource in place, `adopt` names the attributes that change, such as the
metadata of the instance. Compare each change with the audit log before step 5, which runs `up`
and applies it.

`adopt` shows the addresses that SSH admits and the provisioning key that it found. Compare them
with the audit log too. Step 5 replaces the provisioning key with yours.

Do not run `up` from an old copy that you find later. It acts on the server as the copy describes
it, and puts the old provisioning key back in the metadata. Run `adopt` instead.

#### If adopt refuses

If `adopt` refuses, and you cannot fix the account or find the release that made the server, you
can still get root on the server without `ehosctl`. Then `ehosctl` cannot change the server, or remove it, until `adopt`
succeeds. On GCP, put your key in the metadata of the instance in place of the old one, and admit
your address:

```bash
gcloud compute instances add-metadata ehos-<installation> --zone <zone> --project <project> \
  --metadata ssh-keys="ubuntu:$(cat ~/.ssh/<installation>_owner.pub)",block-project-ssh-keys=TRUE,enable-oslogin=FALSE
gcloud compute firewall-rules update ehos-<installation>-ssh --project <project> \
  --source-ranges <your address>/32
ssh -i ~/.ssh/<installation>_owner ubuntu@<address of the server>
```

The user `ubuntu` has `sudo`. Read the rest of the metadata with
`gcloud compute instances describe`, for a startup script or the serial port that you did not
expect. The installation administrators who left still log in with the keys on their lines in
`/home/ubuntu/.ssh/authorized_keys`, and on the line `shared`: delete those lines by hand.

On Oracle Cloud, put your key in the extended metadata of the instance. In the console of Oracle
Cloud, set the source of the ingress rule for TCP port 22 in the security list
`ehos-<installation>` to `<your address>/32`, and delete the other rules for port 22. Then log in
within 2 minutes:

```bash
oci compute instance update --instance-id <instance OCID> --force \
  --extended-metadata "{\"ehos-provisioning-key\": \"$(cat ~/.ssh/<installation>_owner.pub)\"}"
ssh -i ~/.ssh/<installation>_owner ubuntu@<address of the server>
```

The timer adds the key on a line `ehos-provisioning-key`. Delete the lines of the people who left
by hand, as on GCP.

### Backing up and restoring OpenBao

OpenBao holds the values of the secrets people supply
([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
A backup is two things, kept in different places: snapshots of its data, unreadable without the key,
and the key, which holds nothing without a snapshot. You take the snapshots by hand, as below. The
recovery kit of the company holds the key ([The recovery kit](#the-recovery-kit)).

Nobody holds a token for OpenBao; a backup uses the account `ehos-openbao-admin`, which no pod runs
as, through a token `kubectl` makes for it. That account may change OpenBao's policies, so it can
give itself any right: never let anyone but the cluster's administrators make a token for it. With
the tunnel open and `KUBECONFIG=~/.ehos/trial/kubeconfig`, forward OpenBao's port in one terminal:

```bash
kubectl -n ehos-system port-forward service/ehos-openbao 8200:8200
```

and in another, in a directory of your own, define how to reach it and log in as the admin
account. The tokens go through a pipe and a file readable by you alone, never on a command line,
where other users of the machine could see them. A refusal stops with OpenBao's reason and leaves
the file as it was:

```bash
kubectl -n ehos-system get secret ehos-openbao-ca -o jsonpath='{.data.ca\.crt}' | base64 -d > openbao-ca.crt
bao() { curl -sS --fail-with-body --cacert openbao-ca.crt --resolve ehos-openbao.ehos-system.svc:8200:127.0.0.1 "$@"; }
(set -o pipefail; umask 077; kubectl -n ehos-system create token ehos-openbao-admin --audience ehos-openbao --duration 10m | sed 's/.*/{"role":"ehos-admin","jwt":"&"}/' | bao https://ehos-openbao.ehos-system.svc:8200/v1/auth/kubernetes/login -d @- | sed -E 's/.*"client_token":"([^"]+)".*/X-Vault-Token: \1/' > openbao-token.header.new && mv openbao-token.header.new openbao-token.header)
```

**Back up** a snapshot, named only once it is whole:

```bash
(umask 077; bao -H @openbao-token.header https://ehos-openbao.ehos-system.svc:8200/v1/sys/storage/raft/snapshot -o "openbao-$(date +%F).snap.part" && mv "openbao-$(date +%F).snap.part" "openbao-$(date +%F).snap")
```

Keep the snapshots apart from the recovery kit: together they give every secret value. Make sure
that the recovery kit is not older than the key: `ehosctl server status` warns when the keys differ.

> **The recovery kit holds the keys of the Secret, not the key that OpenBao runs with.** If a person
> changed the Secret and OpenBao did not restart, a new recovery kit may not open the snapshots, and
> `status` does not warn. Keep the recovery kit from before the change. Do not restart OpenBao before
> you know why the Secret changed: the running OpenBao can have the last copy of the old key.

**Restore** a snapshot into the same installation, which takes OpenBao back to that moment;
`-w '%{http_code}\n'` prints 204 when it is done:

```bash
bao -w '%{http_code}\n' -H @openbao-token.header --data-binary @openbao-2026-10-13.snap https://ehos-openbao.ehos-system.svc:8200/v1/sys/storage/raft/snapshot
```

**Restore into a new installation**, made with `ehosctl install`, whose OpenBao has a key of its
own. Use the recovery kit of the installation that the snapshot is from. Keep it, also when
`ehosctl server up` or `ehosctl install` tells you to write a new one. Write the new one only after
these steps.

1. Force the snapshot in:

   ```bash
   bao -w '%{http_code}\n' -H @openbao-token.header --data-binary @openbao-2026-10-13.snap https://ehos-openbao.ehos-system.svc:8200/v1/sys/storage/raft/snapshot-force
   ```

2. If you have a copy of the governance database, restore it now
   ([Open a copy](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-backup.md#open-a-copy)).
   The next step asks about the 2FA key too, and checks that key against the authenticator apps in
   the database.
3. Put the keys back at a terminal, with the tunnel open:

   ```bash
   ehosctl server restore-keys <recovery kit>.age --installation trial
   ```

   age asks for the passphrase of the file. Then `ehosctl` asks before it writes each key, and any
   answer but yes changes nothing. If the recovery kit is of another installation, each question gives
   both names. `ehosctl` writes the key of OpenBao. If OpenBao is sealed or does not run, `ehosctl`
   then restarts it, and says whether it is unsealed. `ehosctl` keeps each key that it replaces in
   the cluster, in a Secret whose name it prints.
4. If `ehosctl` says that it did not restart OpenBao, OpenBao was still unsealed, and only a restart
   tests the key. Restart it, then run the command of step 3 again:

   ```bash
   kubectl -n ehos-system rollout restart deployment/ehos-openbao
   ```

5. Write a new recovery kit when the installation works.

If OpenBao stays sealed, the key is not the key of the snapshot. Run the command of step 3 again with
the recovery kit of the installation that the snapshot is from.

> **Do not put an old key back into an OpenBao that works.** If you did not restore a snapshot, and the
> key in the cluster is right, answer no to the question about the key of OpenBao. With a wrong key,
> OpenBao is sealed after its next restart. The command then goes on to the 2FA key, and
> ends with an error, because one key is not in place.

OpenBao finds a key by its id. If the recovery kit has other ids than the installation, `ehosctl`
changes nothing, shows both sets, and prints a command that puts the keys in. Run that command only
for a restored snapshot. Do not set the ids first: an id with no key keeps OpenBao from starting.

[Putting the keys of a recovery kit back into a cluster](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-restore-keys.md)
has the order, and each answer of the command.

**If the Secret of the key was removed**, the chart refuses to install or upgrade until it is back,
since a new key would leave the data unreadable. Do not restart OpenBao: its pod can hold the last
copy of the key. Run the command of step 3 with the last recovery kit. Here the command also needs
the state passphrase and your SSH key, to compare the key in the pod with the recovery kit:

- If the two are the same, answer yes, then do step 4.
- If the two differ, the question says so. The key in the pod is the last one that the Secret held, and
  can be the last copy of the right key. Answer no, unless you are sure of the recovery kit. After a
  yes, `ehosctl` first keeps the key of the pod in the cluster.
- If the command cannot read the key in the pod, the question says so. Answer no: a yes loses the copy
  in the pod.

After a no, the last copy of the key can still be in the pod alone. Keep it at once, as
[If the Secret is not in the cluster](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-restore-keys.md#if-the-secret-is-not-in-the-cluster)
says. Then do one of these:

- If the key of the recovery kit is the right one, run the command of step 3 again, and answer yes.
- If the key of the pod is the right one,
  [make the Secret again](#make-the-secret-of-the-key-of-openbao-again) from it.

**If the key is in a Secret of your own**, which `secrets.seal.existingSecret` names, `recovery-kit`
reads it there, but `restore-keys` does not write it. If that Secret does not hold the key of the
recovery kit, `restore-keys` refuses, and prints a command that puts it there. That command gives
the key from `age` to `kubectl` through a pipe, and writes no file. Run it in bash or zsh, only if
the key in that Secret is wrong. Then restart OpenBao as in step 4, and read its state, which
`restore-keys` does not check for a Secret of your own. `mise use -g aqua:FiloSottile/age@1.3.2`
installs `age`.

First wait until this shows only the new pod, because the old pod still answers with the old key:

```bash
kubectl -n ehos-system get pods -l app.kubernetes.io/component=openbao
```

Then read the state. It is `Sealed false` when the key is right:

```bash
kubectl -n ehos-system exec deployment/ehos-openbao -- bao status
```

**When you are done**, end the session and remove its token. After a forced restore OpenBao no
longer knows the token and answers 403, which is expected:

```bash
bao -X POST -H @openbao-token.header https://ehos-openbao.ehos-system.svc:8200/v1/auth/token/revoke-self; rm -f openbao-token.header
```

#### Back up the key of OpenBao before EHOS 0.48.0

An EHOS before 0.48.0 has no 2FA key, and `ehosctl` writes no recovery kit for it. Back
the key of OpenBao up by hand before you upgrade. The commands below are for the installation `trial`.
They need the tunnel and `age`, which `mise use -g aqua:FiloSottile/age@1.3.2` installs. If
`secrets.seal.existingSecret` names a Secret of your own, use its name in place of
`ehos-openbao-seal`.

```bash
(unset data f; set +ax -o pipefail; umask 077; f="openbao-seal-trial-$(date +%F).age"; [ ! -e "$f" ] && data=$(kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system get secret ehos-openbao-seal -o jsonpath='{.data}') && [[ "$data" == *'"current":'* && "$data" != *'"current":""'* ]] && printf '%s' "$data" | age -p -o "$f")
```

age asks for a passphrase, and the key goes to it through a pipe. If the file of today is there
already, or the field `current` of the Secret is missing or empty, the command stops and writes
nothing. Open the file once, to test the passphrase: `age -d <file> > /dev/null`. Give the file and
its passphrase to the company, apart from the snapshots. The file does not hold the ids of the keys.
If `secrets.seal.currentKeyId` or `previousKeyId` is set, write each id down with the file. Then
upgrade EHOS, and write the recovery kit.

If the server is lost before that, restore into a new installation as above. In place of step 3, put
the key back from this file. The command first copies the key of the new installation to the Secret
`ehos-openbao-seal-before-restore`. If that Secret is there already with another key, it changes
nothing:

```bash
(unset data old; set +ax -o pipefail; on_trial() { kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system "$@"; }; data=$(age -d <file>.age) && [[ "$data" == *'"current":'* && "$data" != *'"current":""'* ]] && old=$(on_trial get secret ehos-openbao-seal -o jsonpath='{.data}') && [ -n "$old" ] && if [ "$old" = "$data" ]; then echo "The key is in place"; else { printf '{"apiVersion":"v1","kind":"Secret","metadata":{"name":"ehos-openbao-seal-before-restore","namespace":"ehos-system"},"data":%s}' "$old" | on_trial create -f - || [ "$(on_trial get secret ehos-openbao-seal-before-restore -o jsonpath='{.data}')" = "$old" ]; } && printf '{"data":%s}' "$data" | on_trial patch secret ehos-openbao-seal --type merge --patch-file /dev/stdin; fi)
```

Do not restart OpenBao before the command prints `patched` or `The key is in place`. If it prints
neither, such as after a lost connection, run it again: it goes on from where it stopped. If it
still stops, `ehos-openbao-seal-before-restore` can hold a key from an earlier restore. Keep that
Secret, and write another name in the two places of the command.

If the lost installation had other ids than `ehos-1`, now set the same ids in `secrets.seal` with Helm.
Do not set them before the Secret holds the keys: an id with no key keeps OpenBao from starting. Then
restart OpenBao as in step 4. When only the new pod is there, `bao status` says `Sealed false`.

An earlier version of this guide wrote the key to a file `openbao-seal.json` that is not encrypted. To
restore from it, put `cat openbao-seal.json` in place of `age -d <file>.age`. If the server still runs,
write a recovery kit now, and do not leave that file on a computer.

#### Make the Secret of the key of OpenBao again

An uninstall keeps the data of OpenBao and the Secret of its key. If the Secret was removed after it,
the chart refuses to install EHOS again. `restore-keys` works only where EHOS is installed, so make the
Secret by hand, with the marks by which Helm knows it.

From a recovery kit whose only key of OpenBao is `ehos-1`, as `recovery-kit` printed it:

```bash
(unset key; set +ax -o pipefail; key=$(age -d <recovery kit>.age | tar -xzOf - ehos-keys.d/openbao-current | base64) && [ -n "$key" ] && printf '{"apiVersion":"v1","kind":"Secret","metadata":{"name":"ehos-openbao-seal","namespace":"ehos-system","labels":{"app.kubernetes.io/managed-by":"Helm"},"annotations":{"meta.helm.sh/release-name":"ehos","meta.helm.sh/release-namespace":"ehos-system","helm.sh/resource-policy":"keep"}},"data":{"current":"%s"}}' "$key" | kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system create -f -)
```

If the recovery kit has another id or a previous key, this command is not enough. The Secret then
needs each key, and the Helm release needs their ids
([Take a key from the file without ehosctl](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-recovery-kit.md#take-a-key-from-the-file-without-ehosctl)).

From the key of the pod, which you kept in the Secret `ehos-openbao-seal-by-hand`:

```bash
(unset data; set +ax -o pipefail; data=$(kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system get secret ehos-openbao-seal-by-hand -o jsonpath='{.data}') && [[ "$data" == *'"current":'* && "$data" != *'"current":""'* ]] && printf '{"apiVersion":"v1","kind":"Secret","metadata":{"name":"ehos-openbao-seal","namespace":"ehos-system","labels":{"app.kubernetes.io/managed-by":"Helm"},"annotations":{"meta.helm.sh/release-name":"ehos","meta.helm.sh/release-namespace":"ehos-system","helm.sh/resource-policy":"keep"}},"data":%s}' "$data" | kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system create -f -)
```

If the connection is lost before a command prints `created`, run the command again. If it then says
`AlreadyExists`, the first run made the Secret.

If you kept the file `previous` of the pod in another Secret, add it to the new Secret as the field
`previous`. Without it, the chart refuses to install while `secrets.seal.previousKeyId` is set.

If EHOS was uninstalled, run `ehosctl install`, then `ehosctl server restore-keys` with the recovery
kit. That command checks OpenBao, and puts the 2FA key back if its Secret was removed
too.

### Copy the database of EHOS

The governance database holds the people, the role bindings, the audit record and the deployments of
the installation. `ehosctl server backup`, in `ehosctl` 0.77.0 and later, writes an encrypted copy of
it to your computer.

> **A copy covers EHOS's own database only, and no command restores it yet.** It does not hold the
> databases of the applications, which still have no backup
> ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)). To read a copy, a person opens it with
> `age` and `pg_restore`.

Make a copy before you upgrade EHOS. With the tunnel open:

```bash
ehosctl server backup --installation trial
```

The command prints the paths of 2 files in `~/.ehos/trial/backups/`. Move both to another place than
this computer, apart from the state passphrase and the recovery kit.

The state passphrase opens the copy, unless you give the public key of a person with `--to`. A
person who has the copy and the passphrase can read the whole database. Keep the passphrase of that
day as long as you keep the copy: a later passphrase does not open it. For a copy made with `--to`,
the person keeps the private key instead.

The copy does not hold the 2FA key or the key of OpenBao.
[The recovery kit](#the-recovery-kit) holds them. The command refuses an EHOS that uses a
database of your own: copy that one with the means of its provider.
[Backing up the database of EHOS](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-backup.md)
in ehos-tools has the rest.

<!-- The old address of this section, which ehosctl 0.79.0 and earlier link. -->
<a id="back-up-the-key-of-second-factors"></a>

### Back up the 2FA key

A person can protect their account with two-factor authentication (2FA): a code from an
authenticator app on their phone. EHOS keeps the secret of each authenticator app in the governance
database, encrypted with a key of its own. So a copy of the
database alone gives nobody the codes. The key is in the Secret `ehos-governance-second-factor-key`,
or in the Secret that `governance.secondFactorKey.existingSecret` names.

The recovery kit of the company holds the key ([The recovery kit](#the-recovery-kit)). Keep it apart
from any copy of the governance database: together they give the secrets of the authenticator apps. The state
passphrase in the recovery kit also opens the copies that `ehosctl server backup` encrypts with it.
Write the recovery kit before the first person adds an authenticator app. An upgrade from an EHOS before 0.48.0
makes the key, so write a recovery kit after it.

If you restore a copy of the governance database, give EHOS the key that it was made with. With the
tunnel open and `KUBECONFIG=~/.ehos/trial/kubeconfig`, run this at a terminal, with the recovery kit
that holds that key:

```bash
ehosctl server restore-keys <recovery kit>.age --installation trial
```

> **Answer no to the question about the key of OpenBao, unless you also restored its snapshot.** A wrong
> key seals OpenBao at its next restart. After a no, the command goes on to the 2FA key,
> and ends with an error because one key is not in place.

If the command says that the ids of the keys of OpenBao differ, it changes neither key. Do not run
the command that it prints, unless you also restored the snapshot of OpenBao. Put the 2FA key back
by hand, as
[Take a key from the file without ehosctl](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/server-recovery-kit.md#take-a-key-from-the-file-without-ehosctl)
says. Then name the new Secret, `ehos-second-factor-key-restored`, in
`governance.secondFactorKey.existingSecret` with Helm. `ehosctl install` and `upgrade` keep the name.

For the 2FA key, it first asks the governance plane whether its key reads the
authenticator app that a person added last:

- If the key is right and is not the key of the recovery kit, the command refuses. With the key of the
  recovery kit, EHOS would refuse the codes of the authenticator apps.
- If the key is wrong and is the key of the recovery kit, the command changes nothing. The recovery kit
  is then of another installation, or of another time.
- If another key is wrong, or nobody has an authenticator app, the command asks you. After your yes, it keeps the key
  that it replaces in the cluster, writes the key of the recovery kit, and restarts the governance
  plane. The console does not answer for a short time. The command then checks the key again.

> **An EHOS before 0.50.0 cannot check the key.** The command then says so, asks you, and puts the key
> of the recovery kit in place. Nothing proves that the key is right until a person signs in with a
> code from an authenticator app added before.

**If the Secret that the chart made for the key was removed or is empty**, the chart refuses an install
or an upgrade of the EHOS that runs. EHOS and its keys then stay as they are. A new key would make EHOS
refuse the codes of the authenticator apps.
The chart of EHOS 0.51.0 or earlier does not refuse, and makes a new key. So does each chart after an
uninstall. Do not restart the governance plane: it can have the last copy of the key. Run the same
command. If the governance plane runs with the key of the recovery kit, the command asks you, writes
the key and restarts nothing. If it runs with another key that is right, the command refuses, and
prints a command that puts that key back in the Secret. If you have no recovery kit,
[make the Secret again](#make-the-secret-of-the-2fa-key-again).

If `governance.secondFactorKey.existingSecret` names a Secret of your own, `restore-keys` does not
write it. If that Secret does not hold the key of the recovery kit, the command refuses, and prints a
command that puts it there. For such a Secret, the command does not check whether its present key is
right. Run the printed command only if codes from the authenticator apps are refused. It needs `age`, runs in bash
or zsh, and writes no file. Then restart the governance plane:

```bash
kubectl -n ehos-system rollout restart deployment/ehos-governance
```

An earlier version of this guide wrote the key to a file that is not encrypted. If a recovery kit holds
the same key, delete that file. If you restore the database of that key, and the file is your only
copy, make a Secret from it:

```bash
kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system create secret generic ehos-second-factor-key-restored --from-file=second-factor-key=<file>
```

Then name the Secret in `governance.secondFactorKey.existingSecret` with Helm. `ehosctl install` and
`upgrade` keep the name. When a code from an authenticator app works, write a recovery kit, and delete the file.

**A restore without the key refuses every code from an app.** EHOS starts with a new key, and the
secrets of the authenticator apps added before can no longer be read. Each person who added an
authenticator app then needs
one of their recovery codes. The recovery codes do not depend on the key.

EHOS adds no authenticator app while it runs with another key than the one that wrote the secrets already in
its database. A person who tries sees "This installation runs with another 2FA key",
and the governance plane writes an error to its log as it starts. Give EHOS the key from the
recovery kit, as above. Then the authenticator apps work again, and people can add new ones.

If the key is lost for good, the authenticator apps added before the restore never work again.
Each of those people removes their authenticator app on their account page, after a sign-in with a recovery code. A person
who manages people resets the 2FA of the others, as
[Get a person back in after a lost phone](#get-a-person-back-in-after-a-lost-phone) says. When no
authenticator app from before the restore is left, people can add new ones.

<!-- The old address of this section. -->
<a id="make-the-secret-of-the-key-of-second-factors-again"></a>

#### Make the Secret of the 2FA key again

Use this when EHOS runs, the chart refuses because the Secret holds no key, and you have no recovery
kit. The commands are for the installation `trial`, and need the tunnel. Run them in one terminal, in
bash or zsh. They write no key to a file or to the terminal.

First look at the Secret. This shows the names and the sizes of its fields:

```bash
kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system describe secret ehos-governance-second-factor-key
```

- If there is no such Secret, go on.
- If the only field with bytes has another name, it can be the key. Give it the right name, then run
  the install or the upgrade again:

  ```bash
  kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system patch secret ehos-governance-second-factor-key --type json -p '[{"op":"move","from":"/data/<field>","path":"/data/second-factor-key"}]'
  ```

- If no field has bytes, remove the Secret:

  ```bash
  kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system delete secret ehos-governance-second-factor-key
  ```

This defines a command that makes the Secret from a key, with the marks by which Helm knows it. It
does not write over a Secret: it ends with `AlreadyExists`.

```bash
make_key_secret() ( unset key; set +ax; key=$(tr -d '\n'); [ ${#key} -eq 60 ] || { echo "No key" >&2; exit 1; }; printf '{"apiVersion":"v1","kind":"Secret","metadata":{"name":"ehos-governance-second-factor-key","namespace":"ehos-system","labels":{"app.kubernetes.io/managed-by":"Helm"},"annotations":{"meta.helm.sh/release-name":"ehos","meta.helm.sh/release-namespace":"ehos-system","helm.sh/resource-policy":"keep"}},"data":{"second-factor-key":"%s"}}' "$key" | kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system create -f - )
```

Take the key from the first of these places that has it. `No key` means that a place does not have it.

1. The governance plane, if it runs. Each authenticator app that works now then keeps working:

   ```bash
   kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system exec deployment/ehos-governance --container governance -- printenv SECOND_FACTOR_KEY | tr -d '\n' | base64 | make_key_secret
   ```

2. A Secret in which `ehosctl` or a person kept a copy. The first command lists the names:

   ```bash
   kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system get secrets -o name | grep second-factor
   ```

   ```bash
   kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system get secret <name> -o jsonpath='{.data.second-factor-key}' | make_key_secret
   ```

3. A revision of Helm, the last one first. The first command lists the numbers:

   ```bash
   helm --kubeconfig ~/.ehos/trial/kubeconfig --kube-context ehos-trial -n ehos-system history ehos
   ```

   ```bash
   helm --kubeconfig ~/.ehos/trial/kubeconfig --kube-context ehos-trial -n ehos-system get manifest ehos --revision <number> | awk '$1 == "second-factor-key:" {print $2}' | make_key_secret
   ```

When a command prints `created`, run the install or the upgrade again. If the key is not from the
governance plane, restart the governance plane:

```bash
kubectl --kubeconfig ~/.ehos/trial/kubeconfig --context ehos-trial -n ehos-system rollout restart deployment/ehos-governance
```

Then make sure that a code from an authenticator app added before works, and write a recovery kit. If the code does
not work, the copy is of another time. Remove the Secret that you made, and take the next copy.

> **A new key ends every authenticator app that people added before, and nothing undoes it.** Make one only if
> none of these places has the old key. Look also for the file that an earlier version of this guide
> wrote. Each person with an authenticator app then needs a recovery code or a passkey to sign in. Nobody
> can add an authenticator app until each old one is removed.

This makes the Secret with a new key:

```bash
openssl rand -base64 32 | tr -d '\n' | base64 | make_key_secret
```

Run the install or the upgrade again, restart the governance plane with the command above, and write a
recovery kit.

### Get a person back in after a lost phone

A person who lost the phone with their authenticator app, and their recovery codes, cannot sign
in. In most cases a people manager helps them on the console's **People** page: they reset the
two-factor authentication (2FA) of the person. A people manager cannot do it for an administrator of the platform, nor for
themselves. If no other administrator of the platform can help, run the command below on the
server. It also helps a person who forgot their password where the installation sends no email.

Make sure first that the request comes from the person. Then, with the tunnel open and
`KUBECONFIG=~/.ehos/trial/kubeconfig`:

```bash
kubectl -n ehos-system exec deployment/ehos-governance --container governance -- bin/ehos eval 'Ehos.Release.reset_second_factor("you@example.com")'
```

The command removes the passkeys, the authenticator apps and the recovery codes of the person. It ends their
sessions and their terminals. It mails no link and no code. It prints two things:

- A link that sets a new password and signs the person in, one time, within 60 minutes. For a
  person who has not joined yet, it is an invitation link instead.
- A code of 10 letters and digits, which works one time, for 60 minutes. The person enters it
  when they set up 2FA again, in place of the link that EHOS would mail.

Give both to the person alone, as for an invitation link: whoever has them can take the account.
The old password of the person no longer signs them in. If the link or the code expires, run the
command again.

The command runs apart from the governance plane, so a console page that the person still has open
stays open until the end that its sign-in would have had
([#2860](https://github.com/EmpoweredHouse/eh-os/issues/2860)). If someone else may hold the
phone, restart the governance plane after the command. Each open page then signs in again, and
fails:

```bash
kubectl -n ehos-system rollout restart deployment/ehos-governance
```

EHOS records the change as made on the server, and tells the person at their next
sign-in, or by email where the installation sends it.

### Rotate the key of OpenBao

> **`ehosctl` cannot rotate the key of OpenBao yet.** Do not rotate it with Helm by hand. The chart
> takes a new key and its id through `secrets.seal`: `currentKeyId`, and `previousKeyId` for the
> key before it. OpenBao finds a key by its id. With an id that has no key, OpenBao does not start.
> With a wrong key, it stays sealed, with every secret in it.

If the key of an installation was changed by hand already, use `ehosctl` 0.76.0 or later there.
`ehosctl install` and `upgrade` then keep `existingSecret`, `currentKeyId` and `previousKeyId` of
`secrets.seal`. If the last change of the key failed, they refuse and change nothing. An earlier
`ehosctl` sets `currentKeyId` back to `ehos-1`, while the Secret holds the new key, and OpenBao can
then fail to unseal. Write a new recovery kit after the change
([The recovery kit](#the-recovery-kit)): it holds the new key, and the previous one while the Secret has it.

Until `ehosctl` can rotate the key, know what the current key opens:

- **Every snapshot made with it.** A snapshot made before a rotation stays readable with the key
  that sealed it. A person who holds that key and a snapshot reads every secret in the snapshot.
- **The data in the cluster.** Each person with the `kubeconfig` of the cluster reads the key from
  the Secret `ehos-openbao-seal`.
- **The recovery kit.** A person who opens its file reads the key.
- **The keys that `restore-keys` replaced.** They stay in Secrets of `ehos-system` whose names hold
  `-replaced-` or end in `-before-restore`. A copy that you made by hand stays in
  `ehos-openbao-seal-by-hand`. Such a Secret can hold the last copy of the right key.
  First make sure that OpenBao is unsealed after a restart, and that a code from an authenticator app added before
  works. Then remove the Secret, if no snapshot or copy of the database that you keep needs its key.
- **A copy of the disk.** The key, the encryption key of k3s and the data of OpenBao are on the one
  disk of the server. A person who may copy the disk in the cloud account reads every secret.

So, when a person who knew the key leaves:

1. Keep the snapshots and the recovery kit where that person cannot reach them.
2. Remove their cloud role and their access to the cluster
   ([Share an installation](#share-an-installation-with-another-installation-administrator)).

## The server check in CI

Steps 0 to 6, a restart, EHOS down, G-23 and an upgrade, without a person, as the installation
administrator does them, with the server's and the cluster's own access, which also reaches the
console's functions as the platform's administrator:
`mix ehos.server.check --version <V> --provider oci [--upgrade-to <W>]`, from a checkout of eh-os,
runs the `ehosctl` release eh-os pins, downloaded and checked by its SHA-256. It makes the
installation `check` from nothing, installs release V, deploys `ehos-ledger` through the functions the console
calls, runs Stage 10's checks, and with `--upgrade-to`, upgrades to W, finds ledger still serving
and is refused the way back; it prints each step's time beside Stage 10's 23.4 minutes. `mix
ehos.server.check down` removes it, then the installation's folder, `~/.ehos/check` or the one `--name` names, so the next run starts from
nothing, and succeeds when nothing was made. It asks nothing and reads
no keychain. CI's **Server check** workflow runs both, started by hand only
([D-85](adr/0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md),
issue #259), on Oracle for now. It checks releases, not commits
([D-95](adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md)):
a commit is checked on k3d by the Cluster job, which also upgrades the newest release to it.

Before the first run, in the repository's *Settings*, *Environments*, make the environment
`server-check`, with yourself as its required reviewer: until it is limited to `main`, which it
should be once a run has passed, anyone who may push a branch could run changed code with its
secrets, and the reviewer is what stops that. Give it these secrets:

| Secret | What |
| --- | --- |
| `EHOS_STATE_PASSPHRASE` | A passphrase of its own for the check's state, at least 16 characters; keep a copy, since it is what opens the state if `down` ever fails |
| `OCI_TENANCY_OCID`, `OCI_REGION` | The tenancy and its home region, as in `~/.oci/config` |
| `OCI_USER_OCID`, `OCI_FINGERPRINT`, `OCI_PRIVATE_KEY` | An API key of a user made for the check, in a group whose policy lets it manage the networks, reserved public addresses and instances `deploy/tofu/oci` makes in the tenancy and nothing else (`virtual-network-family` holds the addresses); the key's PEM, whole |

The images are pulled, and eh-os's releases read, with the job's own token, so no registry token is
stored; the `ehos-ledger` package must grant this repository read access (*Manage Actions access*),
as for the Cluster job. Then
*Actions*, *Server check*, *Run workflow*, with the release to install and, for Stage 13's closing
test, the one to upgrade to. The job's summary holds the steps and their times.

The check's server is Always Free's 2 OCPUs and 12 GB, which a tenancy has one of: run it with no
other ARM server up, your `trial` included, or the tenancy is billed for the second (on Pay As You
Go) or `up` fails for capacity. If `down` fails, the run keeps the encrypted state, and the
release's modules when `up` had kept them, as the artifact `server-check-state` for a week:
download it into `~/.ehos/check/`, then run `ehosctl server down --installation check --version
<the version the run installed>` with the passphrase in `EHOS_STATE_PASSPHRASE`, the check's own
Oracle API key in `~/.oci/config` (the `server-check` environment's), and a token that reads
eh-os's releases, which fetches the modules again when the artifact has none. A run cut off
in the middle of `tofu apply` may have left the state locked (`tofu force-unlock`) or missing what
it was making, which the console then shows. If even that is lost, every resource it made is tagged
`ehos-installation: check` in Oracle's console.

## Troubleshooting

| You see | Why | What to do |
| --- | --- | --- |
| `Out of host capacity` from `up` | Oracle has no free ARM machine there now | Again later, or `--availability-domain` |
| `ssh: connect … Operation timed out` | The firewall does not admit your current address | `ehosctl server allow --installation <name>`, which gives your entry the addresses of this computer (step 1) |
| `The cluster does not answer through the tunnel` | The tunnel closed | `ehosctl server tunnel`, with `EHOS_STATE_PASSPHRASE` as in step 2 |
| `Permission denied (publickey)` from `ehosctl server tunnel` | The tunnel tried `~/.ssh/ehos_oci`, and `up` put another key on the server | `ehosctl server tunnel --ssh-key <the key up was given>` |
| `403` or `rate limit` from `mise use -g github:EmpoweredHouse/ehos-tools` | GitHub limits requests without a token from one address | `MISE_GITHUB_TOKEN` set to any GitHub token, on the same command |
| `GitHub refused the request because the limit of requests is reached` from a command that reads EHOS's releases | GitHub limits the requests without a token from one address | `GITHUB_TOKEN` set to a fine-grained token with read-only access to public repositories, on the same command |
| `GitHub does not show EHOS's releases without a token` from a command that reads EHOS's releases, such as `server up`, `install`, `upgrade` or `versions` | GitHub refused a request without a token | `GITHUB_TOKEN` set to a fine-grained token with read-only access to public repositories, on the same command. `gh auth token` works too, but it can also write to every repository you can |
| `The installation … uses other keys than its last recovery kit holds` from `server status`, `install` or `upgrade` | The key of OpenBao or the 2FA key changed after the last recovery kit | Do not restart OpenBao or EHOS before you know why. If the change is right, write a new recovery kit. If not, put the key back with `ehosctl server restore-keys` ([The recovery kit](#the-recovery-kit)) |
| `No recovery kit of the installation … is recorded` from the same commands | Nobody wrote one, or `ehosctl` could not record it | `ehosctl server recovery-kit` ([The recovery kit](#the-recovery-kit)) |
| `… is not installed, or not at the version EHOS pins` | A tool `ehosctl` runs is missing | `ehosctl doctor` names it and the `mise install` that adds it |
| A connection to the console fails, or its certificate is not EHOS's | EHOS's console is restarting, or stopped: nothing else answers for its address | Wait a minute; `kubectl -n ehos-system get pods` |
| `production has no resource bound for a postgres database` | Step 5 not finished | Classify `shared` and bind it |
| A deployment waits at `Granting` or `EnvironmentNotReady` | Its pods cannot pull yet, or the environment lacks the pull credential | `kubectl -n ehos-system get ehosdeploy -o yaml` names the reason |
| A deployment waits at `GrantsUnschedulable`, or its removal at `ReclaimUnschedulable` | No node has the CPU or memory its Job asks for; EHOS's own pods take most of a one-CPU server (#892) | A bigger server, with at least the CPUs and memory of [the smallest server](#1--make-the-server). On Oracle, `ehosctl server up --ocpus 2 --memory-gb 12` gives the default size. Name both: `up` keeps the memory it was given (D-138). If the server already has that, give it more than it has now, or remove ephemeral environments |
| `install` refuses: Traefik's release *still has cluster-wide rights*, or Traefik's service account *may list the Secrets of every namespace* or *may read the Secrets in ehos-system* | Traefik could read the cluster's Secrets, EHOS's signing keys among them: an upgrade of its release failed, or a binding made outside it grants them ([D-117](adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md), ehos-tools#429) | `helm history traefik -n ehos-ingress` says why the upgrade failed. A binding outside the release is not named: it is a ClusterRoleBinding, or a RoleBinding in `ehos-system`, whose subjects are `ehos-ingress`'s `traefik` or a group it is in (`system:serviceaccounts`, `system:serviceaccounts:ehos-ingress`, `system:authenticated`); `kubectl get clusterrolebinding -o wide` and `kubectl -n ehos-system get rolebinding -o wide` list them. Remove that one; the RoleBindings in `ehos-ingress` and `ehos-addresses` are Traefik's own, which it needs |
| `This machine's network answers DNS itself` from `install`, or `The name server … gave no answer to check: it answered servfail` for each name server of the zone | The network of your machine can answer each question to a name server with its own resolver. The name servers can also fail to serve the zone | `dig example.com @198.51.100.53`: an answer shows that the network answers DNS, since no DNS server runs at that address. Then run `install` from another network, such as the hotspot of a phone |
| *You cannot sign in to this application* | No role of the application is bound to you | Step 7 |
| `✗ reachable: The server does not answer` from `ehosctl resources check` | The server of EHOS has no route to the database, or the name, the port or the address ranges of the entry are wrong | Check that the name points at the database, that a route from the server of EHOS reaches it, and that its firewall admits the server. Each address of the database must be in a listed range |
| `✗ certificate: The server's certificate does not verify against the entry's ca` | The entry has another CA, or the certificate of the database does not name the host of the entry | Give the CA that signed the certificate of the database, and a host that the certificate names. On Cloud SQL, give the name with its trailing dot ([Set up a Cloud SQL instance](#set-up-a-cloud-sql-instance)) |
| `✗ certificate: The server does not offer TLS` | TLS is off on the database | Turn on TLS on the database |
| `✗ certificate: The entry's ca holds no certificate in PEM` | The `ca` of the entry is empty, or is not a certificate in PEM | Give the CA that signed the certificate of the database, in PEM |
| `✗ channelBinding: The server asks for the password in clear or as md5` | The server keeps the password of the managing role as md5, or does not ask for a password | Set the password again as SCRAM-SHA-256 ([Bind the sign-in to TLS](#bind-the-sign-in-to-tls)), or set `channelBinding: prefer` in the entry |
| `✗ channelBinding: The server's certificate has no hash to bind the sign-in to` | The certificate of the server has a key such as Ed25519 | Give the server an RSA or ECDSA certificate, or set `channelBinding: prefer` in the entry |
| `✗ channelBinding: The server does not offer a bound sign-in` | A proxy signs EHOS in itself, or a proxy ends TLS | Set `channelBinding: prefer` in the entry, or `disable` behind a proxy that ends TLS |
| `✗ channelBinding: The server refuses the binding of the sign-in` | A proxy in front of the server ends TLS | Set `channelBinding: disable` in the entry |
| `✓ channelBinding: … the entry sets channelBinding to prefer` or `disable` | The entry lowers the binding. A person who holds a certificate from its CA on the path can take the password | Set `require` when the server can bind. If the path may have been held, rotate the password of the managing role |
| `✗ signIn: The server closed the connection during the sign-in` | The server, or a proxy in front of it, ended the connection after TLS was set up | Read the log of the server, or of the proxy, for why it ended the sign-in. If the log has no such sign-in and the entry sets `channelBinding` to `prefer` or `disable`, a person on the path may have the password: rotate the password of the managing role |
| `✗ signIn: The server refuses the managing role` | The password in the Secret `ehos-data/ehos-external-<database>` is not the password of the managing role, or the role may not sign in | Set the password again with `\password` as your own role, from the password file. Then replace the Secret: `kubectl -n ehos-data create secret generic ehos-external-billing --type=kubernetes.io/basic-auth --from-literal=username=ehos_manager --from-file=password=ehos-manager.password --dry-run=client -o yaml \| kubectl apply -f -`. EHOS checks again within 5 minutes during the first hour that the check fails, and within the hour after that |
| `✗ tlsRequired: The server asks for a password without TLS` | The database accepts a connection without TLS | Make the database refuse it: on Cloud SQL, `gcloud sql instances patch INSTANCE --ssl-mode=ENCRYPTED_ONLY`; on RDS, set `rds.force_ssl` to 1 |
| `✗ version: The server runs PostgreSQL 15; EHOS needs 16 or later` | The database is too old | Upgrade the database to PostgreSQL 16 or later with the tools of the provider |
| `✗ version: The server runs PostgreSQL 17, and the chart lists 16` | The entry gives another version | Correct the version of the entry |
| `✗ grantConnect: The managing role may not grant CONNECT on the database` | The managing role cannot give the roles of EHOS the right to connect | As the owner of the database, run `GRANT CONNECT ON DATABASE "apps" TO "ehos_manager" WITH GRANT OPTION;` |
| `✗ superuser`, `✗ createDatabase`, `✗ createRole`, `✗ replication`, `✗ bypassRls` or `✗ memberships` | The managing role has more rights than EHOS needs, or fewer | Run the statements of `ehosctl resources prepare-sql` again for a new role, or change the role as the line says. Do not give EHOS the administrator role of the provider |
| `✗ publicDatabase: PUBLIC holds …` | Every role may create objects in the database of EHOS | Run the `REVOKE` that the line names, as your own role |
| `✗ publicConnect: PUBLIC may connect to …` | Every role may connect to a database of the server, the database of EHOS included | Run `REVOKE CONNECT ON DATABASE … FROM PUBLIC` as the owner of each database that the line names. Before you take it from the database of EHOS on an installation that ran before, give the managing role the right in the row above. Applications there then cannot open new connections until the next check passes, within the hour, and EHOS gives their roles the right. Do not give the roles of EHOS `CONNECT` yourself: a removal then cannot drop them |
| `✗ administratorRole: …` | The entry names no role of your own as `administratorRole` | Name the role that you sign in with, not the managing role, a role of PostgreSQL or a role that the provider gives every user |
| `✗ overlap: … covers …` | A listed range also holds the nodes, the pods or the services of the cluster | List only the subnets of the database |
| `needs.database: billing, bound in production, is a database outside the installation that EHOS has not found fit` | EHOS refuses a deployment while the check of its database does not pass | Fix what `ehosctl resources check billing` says, then deploy again |
| A deployment waits at `ResourceNotChecked` or `ResourceNotFit` | The check of its database has not run, or does not pass | `ehosctl resources check <database>`, then fix what it says. The deployment goes on by itself |
| A deployment waits at `DatabaseUnreachable`, `CertificateNotVerified` or `ManagingRoleRefused` | The provisioning Job found what the check finds | The rows of `reachable`, `certificate`, `channelBinding` and `signIn` above |
| A deployment waits at `RoleTaken`, `SchemaTaken`, `SchemaLeft` or `DataKept` | The database has a role or a schema with the names of the deployment that EHOS did not make for it | The administrator of the database moves or drops it, as the reason says. EHOS tries again within 5 minutes |
| A deployment, or the removal of an ephemeral environment, waits at `ResourceMoved` and names two places | An upgrade that skipped the check before it, such as one from `helm template`, Argo CD or `--no-hooks`, moved an entry that a resource binding names. The operator acts only where EHOS made the data | Put the entry back as it was, and upgrade again. The deployments go on by themselves |
| A deployment, or the removal of an ephemeral environment, waits at `ResourceMoved` and says it was decided before EHOS recorded where | The deployment was decided by an earlier version of EHOS, on a database outside the installation | Deploy the application again. For a removal, write the entry's place into the deployment's object, with the `host`, `port` and `database` of the entry in your values: `kubectl -n ehos-system patch ehosdeployment <application>-<environment> --type merge -p '{"spec":{"data":{"location":{"provider":"external","host":"<host>","port":<port>,"database":"<database>"}}}}'`. The removal then goes on by itself |
| A deployment waits at `DataGone` | An earlier deployment had its data, which is not on the database now | If you dropped it on purpose, start the application again without data ([Remove the data of a deployment](#remove-the-data-of-a-deployment)). If not, put the entry or the data back |
| The removal of an ephemeral environment waits at `DatabaseUnreachable` | Its database outside the installation does not answer. EHOS keeps the name of the schema while its data can still be there | Make the database answer again. If it is gone for good, mark it gone ([Take away a database that is gone for good](#take-away-a-database-that-is-gone-for-good)) |
| The removal of an ephemeral environment waits at `WaitingForGone` | EHOS marks the database gone, and the operator has not reported it gone yet | Wait. The operator reports it within a minute, and the removal goes on within 5 minutes |
| `The chart marks billing gone, which resource bindings of environments that are not removed name` from an upgrade | An environment that is not removed is bound to the database | Remove that environment, or its resource binding, then mark the database gone again |
| The pods of an application on a database outside do not become ready after you dropped its data | EHOS sees data dropped while its environment lives only at the next deployment, which then waits at `DataGone` | Start the application again without data ([Remove the data of a deployment](#remove-the-data-of-a-deployment)) |

## What it does not do yet

Each is an issue, and none of it is needed for a trial:

- **A move from public certificates to another host**, or back to sslip.io: `install` moves an
  installation only from its own CA ([Move an installation to public
  certificates](#move-an-installation-to-public-certificates)).
- **Backups** of the applications' databases that EHOS runs on its server (#249), and of OpenBao's
  snapshots, which are taken by hand above. For EHOS's own database, a person makes
  [an encrypted copy](#copy-the-database-of-ehos) with `ehosctl server backup`. Nothing makes that
  copy on a schedule, and no command restores it yet. A [database outside the
  installation](#use-a-database-outside-the-installation) gets its backups from its provider, as
  you set them.
- **Shared state**: only the workstation that ran `up` can change the server (#251).
- **`ehosctl` on Windows**: it has no Windows build.
- **Staying up on Oracle's free tier**: an idle instance can be reclaimed (#252).
- **Two installations on one account, proven**: the options are there (step 1), the run against a
  real account is not (#253).
- **A server made on AWS or OVHcloud**, which no account has done yet (#273), and the managed
  services of AWS, GCP and OVHcloud (#254 to #258).
- **A cluster other than the k3s `ehosctl server` installs.** Its controllers must act under their own
  service accounts (`--use-service-account-credentials`), as k3s, kubeadm, EKS and GKE run them: the
  admission rule that keeps an application's pod labels lets only `replicaset-controller`,
  `job-controller` and `deployment-controller` set them, and refuses every pod of an application on
  a cluster whose controllers share one account (#463).
