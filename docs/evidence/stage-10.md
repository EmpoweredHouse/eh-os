# Evidence · Stage 10 · The first installation outside the local cluster

The record that closes Stage 10, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, never a date alone.

**Status: closed** on the merge of this record. The stage changed how EHOS is built and installed,
not what it does, so it closes without a release tag. Each step's record of decisions and proof is
its issue under the [Stage 10 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/2), from
issue #208 to issue #233: #212, #218, #222 and #223 between them.

## Build identity

| Item | Value |
| --- | --- |
| EHOS on the server | `ghcr.io/empoweredhouse/ehos@sha256:dd15df76274a46648642a5854cafbe643e0de4bd32b64d4c00560f785496db72`, one index over `linux/amd64` and `linux/arm64` (arm64 manifest `sha256:78e87bcb…`), built on `fd10b04` (merge of PR #226) and published by `main`'s [run 37740194389](https://github.com/EmpoweredHouse/eh-os/actions/runs/37740194389) |
| The first published index | `sha256:48f4d9ed68419d117c67ba7e08ddfe8f9aa478b007a04b7c059df4414ffced24`, `da7f458` (merge of PR #209), [run 37686799681](https://github.com/EmpoweredHouse/eh-os/actions/runs/37686799681): the first server's install, step 4 |
| The application | [EmpoweredHouse/appunite-equipment](https://github.com/EmpoweredHouse/appunite-equipment) 0.2.0 at `96e4290`, `ghcr.io/empoweredhouse/appunite-equipment@sha256:2f870d7a8094020a91365607a3427200d1b8df72f7134fe49944102b0f68f412` (arm64 manifest `sha256:af00a2cc…`), published by its [run 37744986454](https://github.com/EmpoweredHouse/appunite-equipment/actions/runs/37744986454), on eh-os-contract `09632ec` |
| The server | `ehos-trial`, Oracle Cloud Always Free, `eu-frankfurt-1`, one `VM.Standard.A1.Flex` with 2 OCPUs and 12 GB, Ubuntu 24.04 for aarch64, k3s `v1.36.4+k3s1`, made by `deploy/tofu/oci` with OpenTofu 1.13.1 and provider `oracle/oci` 9.8.0 |
| The installer | `mix ehos.server` and `mix ehos.install` on `f5a7449` (merge of PR #241), with cert-manager v1.21.2, trust-manager v0.25.0 and CloudNativePG as `Ehos.Dev.Install` installs them |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 10, and the
roadmap's "done when" for [Stage 10](../ROADMAP.md#stage-10--the-first-installation-outside-the-local-cluster).

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| P-7 and FM-11 on the server | pass | EHOS `dd15df76…`, app `2f870d7a…` | `ehos-governance` at zero from 07:57:52 to 07:59:37 UTC on 8 October: the console and sign-in answered 503 from the fallback page. A person already signed in kept browsing and received a computer: event `appunite-equipment.computers.received` recorded at 07:59:26, credential verified locally. Nothing could be deployed, granted or created. #233 |
| The workload runs the recorded index digest on an arm64 node | pass | as above | On the recreated server the node is `aarch64`. The application's pod runs `appunite-equipment@sha256:2f870d7a…`, its `imageID` is that digest, and it equals the `EhosDeployment`'s spec and status. EHOS's pods run `ehos@sha256:dd15df76…`. containerd holds both as indexes over `linux/amd64,linux/arm64` |
| The server, EHOS and the application recreated from nothing by the documented commands, serving again | pass, after a fix | `f5a7449` (fix in PR #241) | `mix ehos.server down` removed everything in 82 s. `up` from nothing failed twice: the new network refused connections at first boot and k3s's download had no retry (#237, fixed). The timed run from 08:13:55 UTC: `up` 217 s, `tunnel` and `mix ehos.install` 156 s, a person's console steps about 15 min, and 95 s from the confirmed deployment to the application serving. **23.4 min from nothing, about 8 of them the machine's.** #233 |
| G-23 measured on the server's network policy controller | measured | EHOS `dd15df76…` on k3s `v1.36.4+k3s1`, arm64 | Three pods in `ehos-env-production` tried the governance pod directly. In each, the attempt made at once (1–3 ms) reached it, and every attempt from 207–212 ms on was refused. The window is under about 210 ms here, against under two seconds on k3d in Stage 5. The gap stays open ([ADR.md](../ADR.md#g-23)). #233 |
| D-77's confirmation | pass | | CI's Check job runs `tofu fmt -check` and `tofu validate` (`mix ehos.tofu.check`, since PR #216). The server was destroyed and made again from nothing, timed as above. Port 6443 refuses from outside: a connection to `92.5.148.138:6443` timed out while 443 answered, after the recreation, as on the first server (#212) |
| D-78's confirmation | pass | `da7f458`, [run 37686799681](https://github.com/EmpoweredHouse/eh-os/actions/runs/37686799681) | Publish index fails unless `imagetools inspect` lists exactly `linux/amd64` and `linux/arm64`. Both legs ran the role checks and the scan on their own runners (#208). The arm64 node runs the published index: digest and platform above |
| D-79's confirmation | pass | Cluster in [run 37695667622](https://github.com/EmpoweredHouse/eh-os/actions/runs/37695667622) (`d8d6c20`, PR #221) | The Cluster job passed after the split, with `mix ehos.cluster up` on the install half. On the server, `mix ehos.install` brought the console up at `https://ehos.<address>.sslip.io` with the published index. A second run with the same digest changed no EHOS pod, and a third left every pod as it was, after the CoreDNS fix `4755f9e`. Unit tests assert the calls name the given context and its kubeconfig (`test/ehos/dev/install_test.exs`, "names the context, and the kubeconfig when the target has one"). #218 |

## Other results on the server

All from #233, on EHOS `dd15df76…` and the application `2f870d7a…`:

- **A killed pod comes back:** the application in 7 s, the operator in 2 s and the governance plane
  in 7 s; the console answered 503 once while the Ingress moved, then 200.
- **A `kubectl` change is undone:** replicas in 2 s, a deleted Service in 3 s, the data NetworkPolicy
  in 2 s, `ehos-default-deny` in 16 s (the environment's periodic pass).
- **A restart:** `systemctl reboot`; the console answered in 96 s and the application in 101 s, every
  pod restarted once, and the data was kept.
- **A later index deployed over the first keeps the data:** 0.2.0 over `f673f36c…`, with the
  events, the Inventory (`lost`) and the waiting list (`open`) intact (#223).
- **Load:** 270m CPU (13%) and 2678 Mi memory (22%) with the application idle.

## Found by the stage and fixed in it

- The grants Job ran EHOS's private image without the pull credential, so no application with a
  database could be deployed on a cluster that pulls from GHCR (PR #226, #223).
- A deployment could start pods before its environment held the credential, and a first rollout
  stalled and was scaled to zero (#224, PR #226).
- A server made from nothing could come up without k3s (#237, PR #241).

## Left open

Under the milestone, each with why it waits: #210 and #211 (re-running old CI runs), #214 (the
SSH host key trusted on first contact), #215 (pods reach the instance metadata service), #219 (the
pull credential is a personal token), #220 (`mix ehos.install` upgrades its prerequisites every
run), #225 (the grants Job pulls with the applications' credential).

## Deviations

- **The application.** The roadmap's application is whichever one the stage deploys; it is
  AppUnite's equipment app, `appunite-equipment`, in place of `ehos-ledger`, by the user's choice
  (#222). Its image comes from its own CI, as D-78 asks of EHOS's.
- **A pull request's image.** Step 5 planned to test the application's pull request image before
  its merge. Its CI publishes nothing from a pull request, so the published index of `main` was
  deployed instead (#223).
- **Sign-in.** A person signed in through EHOS in a browser, as Stage 9's sign-in works on
  `main`. It needed a role bound in the application first: a platform administrator holds none
  there (#223).
- **The checks are by hand.** Each ran once on the server, from the workstation, and is recorded on
  #233 with what it did not verify. No CI job runs against a server.
- **The address.** `sslip.io` is for the trial only. Public certificates and a client's domain are
  "Not yet" in the roadmap.
