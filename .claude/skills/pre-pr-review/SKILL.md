---
name: pre-pr-review
description: Review your own EHOS change with two reviews run in parallel — /code-review for correctness and engineering:code-review for security and performance — fix what they find and record the review, before opening a pull request or pushing new commits to one. Use whenever you are about to run `gh pr create`, when a hook refuses `gh pr create` because HEAD has not been reviewed, and when the user asks to review a change before it is sent. Not for reviewing someone else's pull request.
---

# Reviewing a change before its pull request

Every EHOS pull request is reviewed by its author before it is opened: run two reviews in
parallel, fix what they find, prove it, record it. A Claude Code hook (`.claude/settings.json`) enforces the last
step: `gh pr create` is refused until `mix ehos.review record` has marked `HEAD` as reviewed, and
any new commit, amend or rebase clears the mark.

Skip the review only for a change to documentation alone, and say so in the pull request. The
hook still asks for the mark: record it once you have checked the change is documentation only.

## Steps

1. **Commit everything.** The review reads committed history, and the mark covers one commit.
2. **Rebase onto the current `origin/main`** (`git fetch && git rebase origin/main`), so the
   review covers only this change.
3. **Review the exact range with two reviews, in parallel.** They look for different things, and
   on step 8a of Stage 4 (27 September 2026) neither found what the other did: `/code-review`
   found that `up` reported a cluster from before D-45 as serving HTTPS and that a kubectl warning
   broke the CA's base64; the security-and-performance pass found plain HTTP still served with a
   session cookie not marked `Secure`, and a CA that could vouch for any name. Start both as
   subagents in one message (the Agent tool, two calls), each told to report findings and change
   nothing:
   - **correctness**: invoke the `code-review` skill with `high origin/main..HEAD`: bugs, removed
     guards, callers, reuse, simplification, altitude, `CLAUDE.md` conventions;
   - **security and performance**: invoke the `engineering:code-review` skill on the same range,
     naming "security and performance" as the focus: authentication and authorization, injection,
     secrets and keys, trust in fetched data and certificates (TLS, redirects, sizes, name
     constraints), what is served over plain HTTP and which cookies, personal data at rest,
     unbounded work or growth, work repeated per request, missing indexes. Without that plugin,
     the subagent reviews against this list itself.

   Pool what both return, drop duplicates, and settle the pool. A fix is a change like any other:
   review the commits that fix findings the same way, with both reviews, before the pull request
   is opened. On step 8a the second round found that the first fix for plain HTTP made every
   request loop behind a proxy that ends TLS in front of the Ingress. Two rounds are the most:
   what the second finds beyond a defect in those fixes is filed as a follow-up
   (`CONTRIBUTING.md`, "Commits and pull requests").
4. **Settle every finding** as one of:
   - **fixed**: a real problem. Fix it in its own commit, with a message stating the failure
     scenario, and add a test that fails on the old code. Check that it does, for example by
     reverting the fix and running the test.
   - **no change needed**: the finding is wrong. Write down why in one sentence.
   - **skipped**: real but out of scope, or of low weight. File it as a GitHub issue from the
     "Follow-up" template, labelled `follow-up`, under the current stage's milestone, rather than a
     branch of its own, and say so in the pull request, with why.

   Then report the outcomes with ReportFindings (`fixed` / `no_change_needed` / `skipped`).
5. **Pass `mix precommit`**, checking its own exit code:
   `out=$(mix precommit 2>&1); rc=$?; echo "$out" | tail -30; echo $rc`. Raise the coverage floor
   in `mix.exs` to the new measured value, rounded down. Never lower it.
6. **Verify for real** anything the unit tests cannot see: build the image, run the command,
   render the chart, bring up the cluster. Note what you ran and what you saw.
7. **Record the review:** `mix ehos.review record`. It refuses while changes are uncommitted.
8. **Open the pull request.** Its first line names the issue: `Closes #N` on the pull request that
   finishes it, `Part of #N` on one before, `No issue: <why>` when there is none (a check fails it
   otherwise). Its "How it was tested" section says what you ran. Its "Review" section lists what
   each of the two reviews found and what happened to each finding; for a step, the same list goes
   on its issue as a comment, with the follow-ups filed (`ehos-dev:stage-issue`).
   CI's Cluster job, about twenty-five minutes, skips a draft (D-74): while more pushes are
   expected, open it with `gh pr create --draft`, and run `gh pr ready` once they are done. Wait
   for Cluster before merging: the push to `main` does not run it again, only a run started by hand
   (`gh workflow run CI --ref main`).

After review comments or a failed CI run, fix, commit, and go through steps 3–7 again, both
reviews included, for the new commits before pushing them. The hook guards only `gh pr create`, not later pushes: this part is
yours to keep.

## What reviews of this repository keep finding

Look for these on purpose; each one has already happened here.

**TLS and the console's address**

- TLS on the Ingress does not close plain HTTP: Traefik serves an Ingress on port 80 as well.
  A redirect to HTTPS is safe only where TLS ends at EHOS's own Ingress; behind a proxy that ends
  TLS in front of it, the Ingress sees HTTP and the redirect loops (`EhosWeb.Plugs.ForceSSL`).
- A redirect goes to the console's configured host, never the `Host` a request names.
- A session cookie on an HTTPS address is `Secure`, and sockets, which Phoenix dispatches before
  any plug, are protected by an exact `check_origin`.
- A CA a developer may trust is namespaced and name-constrained (D-45).

**Elixir and OTP**

- Behaviours have a real `@callback`, `@impl true` on implementations, and Mox mocks built `for:`
  the behaviour. Choose the implementation one way per concern (an option or app env) and keep
  it consistent.
- No I/O hidden in `init/1` where tests cannot reach it. Extract a pure function (like
  `Ehos.Application.children/1` or `Ehos.Operator.children/1`) and test it, error paths included.
- Anything that binds a port follows the endpoint's switch (`Phoenix.Endpoint.server?/2`), so
  `mix run` and `iex -S mix` never take ports.
- Every call to an external system (database, Kubernetes API) has an explicit timeout, sized
  against whoever waits for it: probes, init containers.
- Release tasks (`Ehos.Release`) run only in the governance role, and wait for what they need
  with a bounded retry rather than crash-looping.
- A constant that has a function is not repeated: the namespace is `Ehos.Cluster.namespace/0`.
- Documentation says what the code does. A moduledoc that claims to follow something must match
  its semantics.
- credo and sobelow are not silenced without a comment saying why the finding is a false
  positive.
- Data that arrives already decoded skips the bounds a reader keeps on a file. A manifest's
  `ehos.yaml` keys reached JSV past the YAML reader's limits, and a reason about a list entry is
  found by its index: 256k wrong entries took eight minutes. Bound lists, mappings and depth
  before a validator sees them, and time the worst document the size limit lets through.

**bonny and Kubernetes**

- Status writes survive an object deleted mid-reconcile (`ApplyStatus` with `safe_mode: true`).
- Conditions keep their place in the list: unchanged input gives an unchanged status.

**Image and chart**

- Files in the image belong to root; the runtime user (65534) writes only under `/tmp`.
- Probes state their `timeoutSeconds`, longer than the application's own timeout.
- A pod behind the Ingress pauses in `preStop` (the kubelet's `sleep` action) before SIGTERM, and
  `terminationGracePeriodSeconds` covers that pause plus the endpoint's drain timeout; without
  the pause, requests reach the old pod after it has stopped, and a rollout answers 502.
- Values that must stay stable (the signing key) do not rely on `lookup` alone: its branch is
  tested with helm-unittest's `kubernetesProvider`, and the chart says what GitOps renderers need.
- Database connections use TLS, verified against a CA (`DATABASE_CA_CERT_FILE`). From
  CloudNativePG's `<cluster>-ca` secret, mount only `ca.crt`, never the private key beside it.
- A required value is checked in one helper, not in several templates.
- Objects that hold data (a database `Cluster`, its namespace) carry
  `helm.sh/resource-policy: keep`: removing an entry from a list, or `helm uninstall`, must not
  delete what bindings name.
- A number from values is a float64 in a values file and an int64 with `--set`: accept both, and
  refuse in the chart what the application would refuse at start.
- CloudNativePG's `<cluster>-ca` is the server CA and the client CA: its key signs a
  `streaming_replica` certificate, which its own `pg_hba` admits. Nothing but CloudNativePG reads
  it.
- A label another policy or network rule trusts (`managed-by: ehos-operator`) is set, changed and
  removed by one principal only, and the admission policy that says so matches the subresources:
  a namespace's labels written through `namespaces/status` are kept. A common key such as
  `app.kubernetes.io/managed-by` is guarded by its value only.
- A policy on cert-manager's `Certificate` leaves `CertificateRequest` and Kubernetes'
  `CertificateSigningRequest`, which cert-manager signs too.

**Tests against a cluster**

- A test that expects a refusal matches the refusal's own cause (`User "…" cannot create
  resource`), not a word other failures share: an admission rejection also says "is forbidden".
- A claim about every X checks every X: every EHOS kind, init containers as well as containers,
  UDP as well as TCP. Prove it with a mutation on the live cluster that only the new check sees.
- `rollout status` returns once the new pod is ready, while the old one can still be terminating
  and still answer a port forward or `kubectl logs`. A test that must reach the new pod waits
  until the old one is gone.
- kubectl merges its warnings into the output a test reads: parse the value, not the whole
  output (the last line, or the lines that are JSON).
- A failure message can reach CI's log: never put a credential or a sign-in link in it.

**CI and tooling**

- Everything CI runs is pinned: actions by SHA, asdf plugins by commit (`asdf plugin add <name>
  <url>`, then `asdf plugin update <name> <sha>`), never a bare `asdf plugin add <name>`.
- `mix check` fails only when the code is wrong, never because of the network or the machine:
  cache what it downloads (kubeconform's schemas live in `_build/kubeconform-cache`).
- `Ehos.Dev.*` never ignores a command's result: every failure is reported with the tool's
  output.
- `Regex.replace/3` with a string replacement reads `\1` followed by digits as a larger group
  number: when the inserted text can start with a digit, replace with a function.
- Req's `connect_options` given by a caller replace the library's whole, its `timeout` included.
- A token minted for a CI step is readable by every `mix.exs` that step evaluates, dependencies'
  included.

**`ehosctl`** ([docs/ehosctl.md](../../../docs/ehosctl.md))

- A new or changed route of `/api/v1` has its row in `docs/ehosctl.md`, naming the `ehosctl` command
  that calls it or the ehos-tools issue that will add one, opened in this session. A new action in
  the console, a new name in `Ehos.Audit.actions/0`, has its row in the same page's table of the
  console's actions: its route, why it has none, or the issue that adds one. The pull request names
  the ehos-tools pull request or issue.

**Changelog and versions** (D-91, [docs/releases.md](../../../docs/releases.md))

- A change a user of EHOS can see has its line under `## [Unreleased]` in `CHANGELOG.md`, in
  this pull request: a route, a field or a refusal of the API, a page, a chart value, a Mix task an
  operator runs. #336 changed the API's refusals and #352 added the Installation page, and neither
  had one. A change that breaks what the last release offered starts its line with
  `**Breaking:**`. A pull request with no line says why: `No changelog: <why>`.
- The version in `mix.exs` and the chart changes only in a release's pull request and the one after
  its tag, never in a feature's.
- A change to what EHOS accepts (`ehos.yaml`, the manifest) or produces (the credential) shows in
  `Ehos.Version`; one that an older consumer would read wrongly raises that interface's version.

Add to this list when a review finds a new kind of problem.
