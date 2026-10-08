# Installing EHOS on a server

How to take an empty cloud account to EHOS serving an application on one server, and how to look
after it. It is the path Stage 10 walked on 8 October 2026
([evidence](evidence/stage-10.md)): about 23 minutes from nothing, 8 of them the machine's. Every
command runs on your workstation, from this repository; nothing is installed on the server by hand.

The server is in Oracle Cloud's Always Free tier, which Stage 10 walked, or on AWS or GCP
([D-83](adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)).
Everything from "Install EHOS" on is the same on any provider
([D-79](adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).

> **AWS and GCP have not made a server yet.** Their modules are validated, but no account has run
> them; the first run on each is #273. Until it passes, expect to find something only a real cloud
> shows, and keep an eye on the provider's console for resources left behind.

**Not for a client's data yet.** An installation made this way answers at a trial address, keeps
its databases only on the server's disk, and sends no mail; see [What it does not do yet](#what-it-does-not-do-yet).

## What you need

| What | Why | How |
| --- | --- | --- |
| This repository and its tools | Every step is a `mix` task | `asdf install` in the repository (Erlang, Elixir, OpenTofu, kubectl, helm, as `.tool-versions` pins them), then `mix deps.get` |
| **On Oracle:** an account | The server | Sign up at cloud.oracle.com; an Always Free account is enough for a trial, a Pay As You Go one is not reclaimed when idle (#252) |
| **On Oracle:** an API key | `mix ehos.server` acts as you | In Oracle's console: your profile, *API keys*, *Add API key*; paste the configuration it shows into `~/.oci/config` and leave the key file where it says |
| **On AWS:** an account and a profile | The server, about 60 USD a month while it runs | A profile in `~/.aws`, SSO included (`aws configure sso`); its name is given as `--aws-profile` or `AWS_PROFILE` |
| **On GCP:** a project and your sign-in | The server, about 60–70 USD a month while it runs | A project with billing and the Compute Engine API on; `gcloud auth application-default login`; its id is given as `--gcp-project` |
| An SSH key | Logging in to the server and the tunnel to its Kubernetes API | `ssh-keygen -t ed25519 -f ~/.ssh/ehos_oci` |
| A state passphrase | Encrypts what OpenTofu records about the server; without it the installation cannot be changed or removed with these commands | At least 16 characters, kept with your passwords, given as `EHOS_STATE_PASSPHRASE` |
| A GitHub token with `read:packages` | EHOS's image and the application's are private packages on `ghcr.io` | A classic token, `read:packages` only, 90 days, from an account that sees EmpoweredHouse's packages (#219), given as `GHCR_TOKEN` |

On macOS the secrets can live in the keychain and reach a command without being typed or shown:

```bash
security add-generic-password -s ehos-state-trial -a "$USER" -w   # asks for the passphrase
security add-generic-password -s ehos-ghcr-token -a "$USER" -w    # asks for the token
```

and later `EHOS_STATE_PASSPHRASE="$(security find-generic-password -s ehos-state-trial -w)"`.

## 1 · Make the server

```bash
mix ehos.server up                                                # Oracle
mix ehos.server up --provider aws --aws-profile <profile>         # AWS, eu-central-1
mix ehos.server up --provider gcp --gcp-project <project>         # GCP, europe-west3
```

About four minutes. It makes a network of the installation's own, one server and k3s on its first
boot, and admits SSH only from your public address:

| Provider | Server | Where to compare the host key it prints |
| --- | --- | --- |
| Oracle | `VM.Standard.A1.Flex`, 2 OCPUs, 12 GB, ARM | the instance's console history in Oracle's console |
| AWS | EC2 `t4g.large`, 2 vCPUs, 8 GB, ARM, with an Elastic IP | the instance's system log (*Actions*, *Monitor and troubleshoot*) |
| GCP | `e2-standard-2`, 2 vCPUs, 8 GB, x86, with a static address | the instance's serial port output |

`--region` chooses another region on AWS and GCP; on Oracle it is the profile's. `up` records
where it made the server, the provider, the account and the region, and refuses another on every
later command: another would make a second server and leave the first running unseen. On AWS the
account is pinned by its ID, whatever a profile names later. Choose another `--name` for a
server elsewhere.

- **"Out of host capacity"** (Oracle), **`InsufficientInstanceCapacity`** (AWS) or
  **`ZONE_RESOURCE_POOL_EXHAUSTED`** (GCP). No machine of that shape is free in that zone right
  now. Run it again later, or with `--availability-domain 1` or `2`; `up` keeps the one that worked.
- **GCP: `up` waits for SSH that never comes.** An organisation policy that requires OS Login
  (`constraints/compute.requireOsLogin`) overrides the instance's own setting, and the key `up`
  put in its metadata is ignored. Use a project outside that policy.
- **SSH times out.** Your public address changed, or your network has two connections to the
  internet and sends requests from either. Run `curl -4 https://checkip.amazonaws.com` a few
  times and `curl -4 https://ifconfig.me`, then `mix ehos.server up --ssh-from <address>` once
  for each address you saw (an address alone is that address, `/32`), on every later `up` too:
  each run replaces the admitted addresses.
- **`status: error` after the first boot.** cloud-init failed, usually a download; the reason is in
  `/var/log/cloud-init-output.log` on the server. `mix ehos.server down` and `up` make it again.

Its files are in `~/.ehos/trial` (`--name` chooses another installation). Run one
`mix ehos.server` command at a time.

**The server's size** ([D-84](adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md))
is given to `up` in the provider's terms: `--ocpus` and `--memory-gb` on Oracle (2 and
12 unless given, 1 to 64 GB per OCPU), `--instance-type` on AWS (an arm64 type, `t4g.large` unless
given) and on GCP (an E2, N1, N2, N2D, T2D, C2, C2D, C3 or C3D machine type, `e2-standard-2`
unless given). `up` keeps a size it was given until it is given another, as it keeps the
availability domain. Another size on a server that exists is changed in place: the server restarts, so its applications are down for a few
minutes, and its disk and address stay. A size that would replace the server instead is refused
without `--replace`. A resize the provider refuses after stopping the server, such as a type the
zone does not offer, can leave it stopped: start it in the provider's console, or run `up` again
with the size it had.

**A second installation in the same account** takes another `--name`: its server, network, key
pair and files are its own, and its tunnel takes the first port from 16443 that no other
installation's open tunnel holds. Oracle's Always Free tier covers 2 OCPUs and 12 GB across the
whole tenancy, so two free installations take `--ocpus 1 --memory-gb 6` each; on a Pay As You
Go account, what is beyond that is billed. Two installations in one account have not been run
yet (#253).

## 2 · Open the tunnel

```bash
mix ehos.server tunnel
```

The server's Kubernetes API is never open to the internet. The tunnel brings it to
`127.0.0.1:16443` (or, while another installation's tunnel holds that, the next port; `--port`
chooses one) and writes `~/.ehos/trial/kubeconfig` with the context `ehos-trial`. It closes
when the server restarts, your address changes or the workstation sleeps: run it again. Check it
with `KUBECONFIG=~/.ehos/trial/kubeconfig kubectl --context ehos-trial get nodes`.

## 3 · Install EHOS

Take the image's digest from the summary of the latest *Publish index* job of CI on `main`
(`Published ghcr.io/empoweredhouse/ehos@sha256:…`), then:

```bash
GHCR_TOKEN=… mix ehos.install --digest sha256:…
```

About three minutes. It installs CloudNativePG, cert-manager and trust-manager, the installation's
own certificate authority, and EHOS from that published image, never one built on your machine.
The console then answers at `https://ehos.<a-b-c-d>.sslip.io`, your server's address with dashes.

- Its certificate comes from the installation's CA, in `~/.ehos/trial/ca.crt`: trust it in your
  system, or click through the browser's warning. A made-again server has a new CA.
- Running it again with the same digest changes nothing; with another digest it upgrades EHOS.
- `--host` gives the console another name, if you have a DNS record for the server; its
  certificate still comes from the installation's CA (#248).

## 4 · Invite the first person

```bash
KUBECONFIG=~/.ehos/trial/kubeconfig kubectl --context ehos-trial -n ehos-system exec deployment/ehos-governance -c governance -- bin/ehos eval 'Ehos.Release.invite("you@example.com")'
```

It prints a link that signs that person in once, for 15 minutes. The link is a password: open it
yourself, do not paste it anywhere. The first person invited is the platform's administrator.
Everyone after is invited the same way, since the installation sends no mail yet (#250).

## 5 · Prepare an environment

In the console:

1. **Environments**: create `production`, of type *production*.
2. **Resources**: the PostgreSQL instance `shared` is there; set **Serves** to *production*. A
   resource serves production environments or the others, never both, and one not set serves none.
3. **Environments → production**, section *Resources*: choose `shared` as the default for
   postgres and **Bind**.

Skip step 3 and every deployment that needs a database is refused with
`needs.database: production has no resource bound for a postgres database`.

## 6 · Deploy an application

An application made from EHOS's template publishes, from its own CI on `main`, one image index for
both architectures and the manifest EHOS reads, as the artifact `ehos-deployment`
(`image` and `ehos.manifest.json`). A pull request's CI builds the image but publishes nothing.

```bash
gh run download <run> -R EmpoweredHouse/<application> -n ehos-deployment -D ~/.ehos/trial/<application>
```

In the console, **Deploy**: the environment, the image as `ghcr.io/empoweredhouse/<application>@sha256:…`
from `image`, and the manifest file. **Preview** shows what EHOS would do and why it would refuse;
nothing changes until you confirm. Then EHOS makes the application's database schema and roles,
grants them, runs its migrations and starts it, in about a minute and a half. It answers at
`https://<application>.<environment>.ehos.<a-b-c-d>.sslip.io`.

A later index of the same application is deployed the same way, over the first; its data is kept.

## 7 · Let people in

Nobody may use an application until a role of it is bound to them, the platform's administrator
included. In **Bindings**: the person, the application's role (`<application>.<role>`, offered as
you type) and the scope, then **Bind**. Without it, signing in to the application says *No role
bound to you there grants anything*.

People sign in at the application's address; it sends them to EHOS and back.

## Looking after it

- **A restart** (`sudo reboot` on the server, or Oracle restarting it) needs nothing: k3s, the
  databases, EHOS and the applications come back in under two minutes, with their data. Reopen
  the tunnel. Do not *stop* the instance in Oracle's console: starting it again needs free capacity,
  as making it does.
- **EHOS down**: if the console is unreachable, applications keep serving the people already signed
  in; nobody new can sign in, and nothing can be deployed until it is back.
- **Upgrades**: EHOS with `mix ehos.install --digest <newer>`; an application from the console, as
  in step 6.
- **The token** expires after 90 days; run `mix ehos.install` with the new one and the same digest.
- **Removing everything**: `mix ehos.server down` removes the server, its network and its disk, with
  every database on it. There are no backups yet (#249): this cannot be undone.
- **Making it again**: `down`, then steps 1 to 7. The address changes, and with it every URL and
  the CA.

## The server check in CI

Steps 1 to 6, a restart, EHOS down and G-23, without a person: `mix ehos.server.check --digest
<digest>` makes the installation `check` from nothing, installs EHOS, deploys `ehos-ledger` through
the functions the console calls, runs Stage 10's checks, and prints each step's time beside Stage
10's 23.4 minutes; `mix ehos.server.check down` removes it, and succeeds when nothing was made. It
asks nothing and reads no keychain. CI's **Server check** workflow runs both, started by hand only
([D-85](adr/0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md),
issue #259), on Oracle for now.

Before the first run, in the repository's *Settings*, *Environments*, make the environment
`server-check`, with yourself as its required reviewer: until it is limited to `main`, which it
should be once a run has passed, anyone who may push a branch could run changed code with its
secrets, and the reviewer is what stops that. Give it these secrets:

| Secret | What |
| --- | --- |
| `EHOS_STATE_PASSPHRASE` | A passphrase of its own for the check's state, at least 16 characters; keep a copy, since it is what opens the state if `down` ever fails |
| `OCI_TENANCY_OCID`, `OCI_REGION` | The tenancy and its home region, as in `~/.oci/config` |
| `OCI_USER_OCID`, `OCI_FINGERPRINT`, `OCI_PRIVATE_KEY` | An API key of a user made for the check, in a group whose policy lets it manage the networks and instances `deploy/tofu/oci` makes in the tenancy and nothing else; the key's PEM, whole |

The images are pulled with the job's own token, so no registry token is stored; the
`ehos-ledger` package must grant this repository read access (*Manage Actions access*), as for the
Cluster job. Then *Actions*, *Server check*, *Run workflow*, with the digest from a Publish index
job's summary on `main`. The job's summary holds the steps and their times.

The check's server is Always Free's 2 OCPUs and 12 GB, which a tenancy has one of: run it with no
other ARM server up, your `trial` included, or the tenancy is billed for the second (on Pay As You
Go) or `up` fails for capacity. If `down` fails, the run keeps the encrypted state as the artifact
`server-check-state` for a week: download it into `~/.ehos/check/`, then run `mix
ehos.server.check down` with the passphrase; a run cut off in the middle of `tofu apply` may have
left the state locked (`tofu force-unlock`) or missing what it was making, which the console then
shows. If even that is lost, every resource it made is tagged
`ehos-installation: check` in Oracle's console.

## Troubleshooting

| You see | Why | What to do |
| --- | --- | --- |
| `Out of host capacity` from `up` | Oracle has no free ARM machine there now | Again later, or `--availability-domain` |
| `ssh: connect … Operation timed out` | The firewall does not admit your current address | `up` again, with every address as `--ssh-from <address>` (step 1) |
| `The cluster does not answer through the tunnel` | The tunnel closed | `mix ehos.server tunnel` |
| The console answers 503, a page saying EHOS is unavailable | EHOS's console is restarting, or stopped | Wait a minute; `kubectl -n ehos-system get pods` |
| `production has no resource bound for a postgres database` | Step 5 not finished | Classify `shared` and bind it |
| A deployment waits at `Granting` or `EnvironmentNotReady` | Its pods cannot pull yet, or the environment lacks the pull credential | `kubectl -n ehos-system get ehosdeploy -o yaml` names the reason |
| *You cannot sign in to this application* | No role of the application is bound to you | Step 7 |

## What it does not do yet

Each is an issue, and none of it is needed for a trial:

- **A client's domain and public certificates** instead of sslip.io and the installation's CA (#248).
- **Backups** of the databases to object storage (#249).
- **Mail**, so the console invites people itself (#250).
- **Shared state**: only the workstation that ran `up` can change the server (#251).
- **Staying up on Oracle's free tier**: an idle instance can be reclaimed (#252).
- **Two installations on one account, proven**: the options are there (step 1), the run against a
  real account is not (#253).
- **A server made on AWS or GCP**, which no account has done yet (#273), and their managed services
  (#254 to #258).
