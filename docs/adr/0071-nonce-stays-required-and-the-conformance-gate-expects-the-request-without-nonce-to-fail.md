---
status: accepted
date: 2026-10-02
decision-makers: [Emil]
consulted: [D-64, D-66, Stage 9's spike (spike/attesto-gate, never merged), OpenID Connect Core 1.0, RFC 9700]
---

# D-71 · `nonce` stays required, and the conformance gate expects the suite's request without `nonce` to fail

Amends [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)'s
list of expected failures. D-66 and
[D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) stay in force for everything
else.

## Context and problem statement

D-64 requires `state` and `nonce` of every authorization request. D-66 makes the OpenID
Foundation's conformance suite a gate in CI: its Basic OP modules with `private_key_jwt`, and every
module must pass except those named in a list of expected failures, each with its reason.

One of those modules, `oidcc-ensure-request-without-nonce-succeeds`, sends an authorization
request without `nonce` and expects a code. OpenID Connect Core lets a client of the code flow
leave `nonce` out (§3.1.2.1), so the suite treats a refusal as a failure. Stage 9's spike passed
it only because the spike did not yet require `nonce`. EHOS, built as D-64 says, refuses the
request, so the module fails, and D-66's list does not name it. Under D-66's own rule, the gate
would fail on a check that EHOS fails on purpose.

## Decision drivers

1. No weaker rule for real clients to pass a test (D-66's first driver).
2. Expected failures are named, with their reason, and nothing else may fail (D-66's third).
3. The rule a client meets is the one the Plug in `eh_os_contract_auth` already follows: it sends
   `nonce` on every request (Stage 9's step 6).

## Considered options

1. **Keep `nonce` required, and name the module in D-66's list of expected failures.**
2. **Make `nonce` optional**, as OpenID Connect Core allows for the code flow, relying on PKCE,
   which every client must send (D-66), to bind the code to the request.
3. **Make `nonce` optional in a conformance build only**, as D-66 does for PKCE.

## Decision outcome

Chosen option: **"Keep `nonce` required, and name the module"**, by the user on 2 October 2026.
D-64's rule stays as it is, and the list gains one row:

| Module | Check | Why it may fail |
| --- | --- | --- |
| `oidcc-ensure-request-without-nonce-succeeds` | the authorization response is `invalid_request`, not a code | `nonce` is required of every request ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)) |

The job's expected-failures file names the module, and the check by the name the suite gives it,
which step 5 reads from the suite's result when the job first runs. Nothing else in the module may
fail.

### Consequences

- Good, because every client still sends `nonce`, and every ID token the code exchange returns
  carries the value its authorization request sent, which the relying party checks against its own
  session: an ID token from another request is refused there, whatever happened to the code. A
  renewal's ID token carries none, as OpenID Connect Core §12.2 allows (Stage 9's #133).
- Good, because D-66's rule holds: one more named failure, with its reason, and nothing tolerated.
- Bad, because a relying party outside the BEAM that leaves `nonce` out, as OpenID Connect allows,
  is refused. Every client EHOS has is a workload it deploys, and the Plug sends `nonce`.
- Neutral: EHOS still does not claim a certification profile (D-66).

### Confirmation

- EHOS's own test refuses an authorization request without `nonce` with `invalid_request`
  (`test/ehos_web/sign_in/authorize_test.exs`, "without a nonce").
- Step 5's job fails on any failure outside its list. It must also fail when a listed failure does
  not happen, so that `nonce` made optional by mistake, or the module changed upstream, is seen
  rather than passed over.

## Pros and cons of the options

### Keep `nonce` required, and name the module

- Good, because nothing about real clients changes, and the deviation is stated where the gate
  reads it.
- Bad, because the gate carries one more expected failure.

### Make `nonce` optional

- Good, because the module passes, and EHOS follows OpenID Connect Core to the letter.
- Bad, because it changes D-64 to suit a test suite, which D-66's first driver rules out, and
  `nonce` protects the ID token where PKCE protects the code.

### Make `nonce` optional in a conformance build only

- Good, because the module passes and production is unchanged.
- Bad, because the suite would then test a rule EHOS does not serve, for the one module whose
  whole point is that rule. D-66's exception for PKCE exists because the suite's own clients do
  not send it, which is not the case here.

## More information

- The suite runs the module as `oidcc-ensure-request-without-nonce-succeeds-for-code-flow`, and
  the check that fails is `CheckIfAuthorizationEndpointError`, in the block "Verify authorization
  endpoint response" (`conformance/expected-failures.json`, Stage 9's step 5).
- Revisit when a relying party that EHOS does not deploy becomes a client (D-64, *Deliberately
  later*).
