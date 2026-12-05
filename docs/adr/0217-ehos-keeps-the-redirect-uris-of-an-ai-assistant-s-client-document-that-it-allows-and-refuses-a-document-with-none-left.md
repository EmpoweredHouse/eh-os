---
status: accepted
date: 2026-12-04
decision-makers: [Emil]
consulted: [D-214, "RFC 8252", "RFC 9700", "draft-ietf-oauth-client-id-metadata-document"]
---

# D-217 · EHOS keeps the redirect URIs of an AI assistant's client document that it allows, and refuses a document with none left

*Accepted by Emil on 5 December 2026.*

Amends [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md),
which is not rewritten.

## Context and problem statement

D-214 lets an installation list the Client ID Metadata Documents of the AI assistants its people
sign in from. EHOS checks a document on every fetch, and D-214 says it "refuses the whole document
unless each redirect URI it lists is" `https`, or `http` on `127.0.0.1` or `[::1]` for a program on
the person's computer. A redirect over `http` on `localhost` is refused, as
[D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)
refuses it for `ehosctl` ([RFC 8252 §8.3](https://www.rfc-editor.org/rfc/rfc8252#section-8.3)).

Step 9 of [the plan](../plans/assistants-through-mcp.md) built the check
([#2159](https://github.com/EmpoweredHouse/eh-os/issues/2159)) and read the documents of the two
assistants the plan names. Claude Code's document lists `http://localhost/callback` beside
`http://127.0.0.1/callback`. Under D-214 as accepted, EHOS refuses that whole document, and no person
can sign in from Claude Code, the first program on a computer the step was built for. EHOS does not
write the document, and its author has no reason to drop `localhost` for one authorization server.

The review of the step found the same rule answered a server error for a document that lists no
redirect URI at all, which the draft accepts for a client whose grants need none.

## Decision drivers

- A person signs in from the assistants the plan names, with the documents their authors publish.
- No redirect that D-214 refuses ever receives a code: a `localhost` redirect stays refused.
- A refusal is said where a person or an administrator sees it, with its reason.
- The check stays one rule, applied on every fetch, before EHOS caches the document.

## Considered options

1. Refuse the whole document unless each redirect URI is allowed (D-214 as accepted)
2. Keep the redirect URIs EHOS allows, and refuse the document when none is left
3. Allow `http` on `localhost` for a program on the person's computer

## Decision outcome

Chosen option: **2, keep the allowed redirect URIs**, because it lets a person sign in from Claude
Code while no redirect D-214 refuses can receive a code.

- **What a fetch keeps.** EHOS checks each redirect URI a document lists against D-214's list:
  `https` on any host, or `http` on `127.0.0.1` or `[::1]` for a URL marked as a program on the
  person's computer. It keeps those that pass and drops the others. A sign-in's redirect URI must
  equal one it kept, by D-214's comparison.
- **Userinfo or a fragment still refuses the whole document.** The library that reads the
  document, Attesto's `ClientIdMetadata.validate_document/2`, refuses a document in which any
  redirect URI has userinfo or a fragment, before EHOS reads the list. EHOS keeps that refusal.
- **A document with none left is refused.** A document that lists no redirect URI, or none that
  passes, is refused as D-214 refuses a document: its new sign-ins and its refreshes are refused,
  and the refusal is cached as long as a document. A refused sign-in is recorded under the
  client's key, up to [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)'s
  bound; a refused refresh is answered `invalid_client` and is not recorded.
- **A dropped redirect is refused at the sign-in.** A sign-in that names a redirect URI EHOS
  dropped is refused on EHOS's page with `invalid_redirect_uri`, as one the document does not list.
  EHOS does not send the person back to that redirect.
- Everything else D-214 says of the client document holds: `client_id` equal to its URL, a public
  client, the fetch and its bounds, and the cache.

### Consequences

- Good, because a person signs in from Claude Code at `http://127.0.0.1:<port>/callback`, with the
  document Claude Code publishes.
- Good, because a `localhost` redirect, and every other one D-214 refuses, still receives no code.
- Good, because a document with no redirect URI is refused with a reason, not with a server error.
- Bad, because a document that lists one allowed redirect among refused ones is accepted, and an
  administrator does not see which redirects EHOS dropped. Mitigation: a sign-in to a dropped
  redirect is refused on EHOS's page with its reason; the console can show the kept redirects if
  administrators ask.
- Bad, because a program that sends its sign-in to `http://localhost:<port>/callback` is refused,
  whatever its document lists. If Claude Code does so, a person cannot sign in from it until it
  uses `127.0.0.1`. No test here can show which address Claude Code sends; a person who signs in
  from Claude Code against an installation shows it.
- Neutral: the threat model's row for listed AI assistant clients says that EHOS keeps only the
  allowed redirect URIs, in the pull request of step 9.

### Confirmation

Tests in `test/ehos_web/sign_in/listed_assistant_test.exs` and the doctests of
`Ehos.SignIn.AssistantClients.check/3`:

- A program on the person's computer whose document lists `http://localhost/callback` and
  `http://127.0.0.1/callback` signs in at `http://127.0.0.1:49152/callback`, and is refused with
  `invalid_redirect_uri` at `http://localhost:49152/callback`.
- A document whose only redirect URI is `http` on `localhost`, `127.0.0.2` or another host, over
  another scheme, or with userinfo or a fragment refuses the sign-in, and each refusal is recorded.
- The doctests of `check/3`: a document keeps `http://[::1]/cb` for a program on the computer, and
  a document with a redirect URI with userinfo or an empty fragment beside an allowed one is
  refused whole.
- A document with no redirect URI refuses the sign-in.
- A document changed to list only `http://localhost/callback` refuses the refresh.

No test checks that a refused document is cached: a test that counts the fetches across two
refused sign-ins must be written.

D-214's Confirmation line "a client document is refused … when it lists a redirect URI over `http`
on `localhost` …" holds with "when it lists only redirect URIs over …".

## Pros and cons of the options

### Refuse the whole document unless each redirect URI is allowed

- Good, because an administrator sees at once that a document lists a redirect EHOS refuses.
- Bad, because no person can sign in from Claude Code, whose document lists `localhost`.
- Bad, because the refusal depends on a redirect URI that the sign-in does not use.

### Keep the redirect URIs EHOS allows, and refuse the document when none is left

- Good, because Claude Code's document works as its author publishes it.
- Good, because each refused redirect stays refused, at the sign-in that names it.
- Bad, because EHOS accepts a document it would not accept whole, and says so only at a sign-in.

### Allow `http` on `localhost` for a program on the person's computer

- Good, because a program that sends `localhost` also signs in.
- Bad, because `localhost` can resolve to an address that is not the loopback interface, and the
  browser, not EHOS, resolves it (RFC 8252 §8.3,
  [RFC 9700 §2.6](https://www.rfc-editor.org/rfc/rfc9700#section-2.6)).
- Bad, because it undoes, for assistants, what D-89 refuses for `ehosctl`.

## More information

Decided under [#2159](https://github.com/EmpoweredHouse/eh-os/issues/2159). The user chose to
amend D-214 on 4 December 2026, after the step's second review found that the code departed from
it.

Revisit when a person signs in from Claude Code against an installation: if Claude Code sends
`http://localhost:<port>/callback`, decide again between option 3 and asking its author to send
`127.0.0.1`.
