---
status: accepted
date: 2026-10-02
decision-makers: [Emil]
consulted: [D-51, D-55, D-64, D-66, D-68, the review of Stage 9's step 2a (PR #144)]
---

# D-69 · An application signs people in only when its `ehos.yaml/v2` declares `sign_in`, which needs its entry `web` public

Amends [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) (which workloads are
clients), [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)
(what `ehos.yaml/v1` means for sign-in) and
[D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)
(which workload "serves pages"). They stay in force for everything else.

## Context and problem statement

D-64 makes "every workload EHOS deploys that serves pages" a client of sign-in, and D-68 puts its
callback and post-logout addresses on the host of its entry `web`. Neither says how EHOS knows that
a workload serves pages. Stage 9's step 2a ([PR #144](https://github.com/EmpoweredHouse/eh-os/pull/144))
inferred it: a workload whose entry `web` is public got a client key. That is a guess. An
application can serve a public `web` entry that is an API, a webhook receiver or a static site,
which then holds a key and is a client it never asked to be. Another can serve pages and not want
EHOS to sign anyone in.

D-66 named `sign_in.applications` in `ehos.yaml/v2` for the other applications a workload's pages
call. It said that `ehos.yaml/v1` "means only the workload's own application", which assumed every
v1 workload with pages is a client. No release has served a client yet: until step 2 the
governance plane knows none (`Ehos.SignIn.Clients.None`). So the rule can change now without
breaking anyone.

## Decision drivers

1. Being a client of sign-in is a decision of the application's developer, stated in the file EHOS
   validates ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)), not inferred from a port's name.
2. A client gets a key and a redirect URI. Nothing that did not ask gets either.
3. One rule, which the console checks before anything is deployed.
4. `ehos.yaml`'s versions stay frozen (D-51): the rule rides on the version that defines
   `sign_in`, and changes nothing a v1 file says.

## Considered options

For the declaration:

1. **The presence of `sign_in`** in `ehos.yaml/v2`: a mapping, empty or with `applications`.
2. **A flag**, `sign_in.enabled: true`.
3. **Inferred**, as step 2a did: a public entry `web`.

For `ehos.yaml/v1`:

1. **v1 signs nobody in.**
2. **v1 with a public `web` signs people in**, and v2 declares it.

## Decision outcome

Chosen options, both by the user on 2 October 2026: **"The presence of `sign_in`"** and **"v1
signs nobody in"**. One key already means sign-in (D-66), so its presence is the declaration and
needs no flag. A single rule for every version is simpler than two.

**The declaration.** An application is a client of sign-in in an environment when the manifest of
its deployment there declares the top-level key `sign_in` in `ehos.yaml/v2`, a mapping:

```yaml
schema: ehos.yaml/v2
serves:
  - name: web
    port: 4000
    public: true
sign_in: {}                 # signs people in, for its own application only
# or
sign_in:
  applications: [ledger]    # also gets credentials for ledger, once ledger's side agrees (D-64)
```

- `sign_in: {}` means its own application only.
- `sign_in.applications` is D-66's list of other application names.
- A file without `sign_in` makes no client. Neither does any `ehos.yaml/v1` file.

**What it needs.** `sign_in` without an entry named `web` with `public: true` is refused with the
other checks beside the schema (D-51): its callback and post-logout addresses are on that entry's
host (D-68). A deployment into an environment that does not expose the entry is refused and
recorded, as any deployment whose entry cannot be served there is (D-55). Every Stage 5 environment
exposes it.

**Who acts on it.** The governance plane copies the declaration into the `EhosDeployment`'s spec as
`signIn`, an object holding `applications`, the declared names (`[]` for `sign_in: {}`), and
writes `signIn` only for a manifest that declares `sign_in`. The operator gives a client key,
`EHOS_CLIENT_ID`, `EHOS_CLIENT_KEY_FILE` and, from step 3, `EHOS_SIGN_IN_APPLICATIONS` (D-68) to the
workload of a deployment whose spec has `signIn`, and to no other. It refuses, as `InvalidSpec`, a
spec with `signIn` and no public `web`. The governance plane derives a client only from a deployment
in force whose spec has `signIn`, so "serves pages" in D-64 and D-68 means "declares `sign_in`".

### Consequences

- Good, because a client exists only where its developer asked for one, in the file the console
  checks, and a public `web` that is no page never holds a key.
- Good, because the operator acts on a field the governance plane wrote, as it does for everything
  else (D-55), rather than reading meaning into `serves`.
- Bad, because an application must move to `ehos.yaml/v2` to sign people in. The template in
  `ehos-tools` (step 7) writes v2, and v1 files convert to v2 unchanged (D-51), with no `sign_in`.
- Bad, because `ehos.yaml/v2` must exist before any client can: it is now step 2's prerequisite as
  well as step 3's, so the schema, its conversion from v1 and its checks come first.
- Neutral: the operator's key, mount and variables (step 2a) stay as built, keyed by `spec.signIn`
  instead of by the entry `web`.

### Confirmation

- **`ehos.yaml/v2`'s tests:**
  - `sign_in: {}` and `sign_in.applications` are accepted with a public `web`;
  - `sign_in` without a public `web` is refused, with its reason;
  - a v1 file converts to v2 with no `sign_in`.
- **The governance plane's tests:**
  - a deployment of a manifest declaring `sign_in` writes `spec.signIn` with its `applications`;
  - one without `sign_in` writes none;
  - a client is derived only from a deployment in force with `spec.signIn`.
- **The operator's tests:**
  - a workload whose spec has `signIn` gets the key, the variables and `status.clientKey`;
  - a workload with a public `web` and no `signIn` gets none of them;
  - a spec with `signIn` and no public `web` is `InvalidSpec`.

## Pros and cons of the options

### The presence of `sign_in`

- Good, because the key D-66 already defines is the declaration, and `sign_in: {}` reads as what
  it means.
- Bad, because an empty mapping means something, which a reader of YAML may not expect.

### A flag

- Good, because nothing follows from a key's mere presence.
- Bad, because it is a second key for one decision, and `applications` without the flag needs a
  rule of its own.

### Inferred from a public `web`

- Good, because the developer writes nothing.
- Bad, because it guesses. An API on `web` holds a key it never asked for, and pages that do not
  want sign-in get it anyway.

### v1 signs nobody in

- Good, because there is one rule for every version.
- Bad, because a v1 application must convert to sign people in. None does yet.

### v1 with a public `web` signs people in

- Good, because v1 files would need no change.
- Bad, because it keeps the guess for v1, and two rules where one does.

## More information

- Stage 9's plan moves `ehos.yaml/v2`, with `sign_in` and its checks, ahead of step 2b. Step 2a
  (PR #144) is reworked to key the client on `spec.signIn`.
- Revisit when a workload that is no application's serves pages (D-64's `own: nil`), or when a
  client needs a redirect host other than its entry `web`.
