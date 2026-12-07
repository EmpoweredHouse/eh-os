---
status: accepted
date: 2026-12-07
decision-makers: [Emil]
consulted: [D-64, D-125, D-214, D-215, D-217, "draft-ietf-oauth-client-id-metadata-document", "RFC 7523", "RFC 9207", "OpenAI's Apps SDK authentication guide", "Claude's connector authentication documentation"]
---

# D-219 · EHOS knows claude.ai, Claude Code and ChatGPT, whose hosts the chart names by default, and an assistant's client may prove itself with a key its document names

*Accepted by Emil on 7 December 2026: each of the two decisions below was chosen by Emil in the
session that planned steps 13 to 15 of [the plan](../plans/assistants-through-mcp.md).*

Amends [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)
and [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md), which are not
rewritten.

## Context and problem statement

D-214 lets an installation list the Client ID Metadata Documents of the AI assistants its people may
sign in from. The list is the installation's decision, because what an application returns to an
assistant reaches the assistant's provider. To list one, an administrator today needs two things
from outside EHOS: the URL of the assistant's document, from the assistant's own documentation, and
an upgrade of the chart that names the URL's host in `governance.assistants.clientHosts`, since the
governance plane fetches the document through its egress proxy, which admits only the hosts the
chart names ([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)).
On the installation demo-kestrow, the user found both hard to discover.

D-214 also accepts only a public client: a document whose `token_endpoint_auth_method` is not
`none` is refused (`Ehos.SignIn.AssistantClients.check/3`). On 7 December 2026, the documents of
the three assistants people ask for were:

| Assistant | Document | Under D-214 |
| --- | --- | --- |
| claude.ai | `https://claude.ai/oauth/mcp-oauth-client-metadata` | accepted: public, redirect `https://claude.ai/api/mcp/auth_callback` |
| Claude Code | `https://claude.ai/oauth/claude-code-client-metadata` | accepted as a program on the person's computer, `http://127.0.0.1/callback` kept ([D-217](0217-ehos-keeps-the-redirect-uris-of-an-ai-assistant-s-client-document-that-it-allows-and-refuses-a-document-with-none-left.md)) |
| ChatGPT | `https://chatgpt.com/oauth/client.json` | refused: `token_endpoint_auth_method` is `private_key_jwt`, with `jwks_uri` `https://chatgpt.com/oauth/jwks.json`, whose key is RSA for `RS256` |

OpenAI's guide says ChatGPT chooses its method at the token endpoint from the methods both sides
support, and prefers `private_key_jwt`. EHOS advertises `private_key_jwt` and `none`, because
workloads authenticate with `private_key_jwt` (D-64), and its metadata is one for every client. So
ChatGPT would authenticate with a key, signed with `RS256`, which EHOS does not accept: D-64 accepts assertions signed with Ed25519 only.

## Decision drivers

- An administrator allows a well-known assistant with one action, and any other by its URL.
- The installation still decides which assistants its people may use; nothing is allowed by
  default.
- What the governance plane reaches on the internet stays what the chart names: the console cannot
  widen it (D-125).
- A person can sign in from ChatGPT, as from claude.ai.
- No client proves less than today, and workloads keep D-64's keys.

## Considered options

For the hosts of well-known assistants:

1. The chart names the hosts of the assistants EHOS knows by default, and the console allows each
   known assistant with one action
2. The egress proxy admits a known assistant's host only once an administrator allows it, through
   the operator
3. The chart names no host by default; the console only shows the URL and the value to add

For ChatGPT:

1. An assistant's client may authenticate with `private_key_jwt`, with the keys at the `jwks_uri`
   its document names
2. EHOS treats ChatGPT as a public client

## Decision outcome

Chosen options: **the chart names the known hosts by default** (the first for hosts), because it
gives one action for a known assistant while the egress proxy's list stays a value of the chart;
and **the client proves itself with its key** (the first for ChatGPT), because it is what ChatGPT does, it proves more than a public client,
and it leaves workloads as they are.

- **The assistants EHOS knows.** EHOS carries one catalogue, in code: for each known assistant, its
  name, the URL of its document, the URL's host, and whether it is a program on the person's
  computer. It starts with `claude` (claude.ai), `claude-code` (Claude Code, a program on the
  person's computer) and `chatgpt` (ChatGPT). A new entry is a change of EHOS, checked as these
  were: its document is fetched and passes `check/3` before it is added.
- **The chart's default.** `governance.assistants.clientHosts` is `[claude.ai, chatgpt.com]` by
  default, the hosts of the catalogue. A test holds the default to the catalogue. An installation
  that sets the value replaces the default, as with any value of the chart; an empty list allows
  no assistant, as before.
- **Allowing is still listing.** A known assistant is allowed by listing its URL, as D-214 lists any
  URL: the console shows each known assistant with one action, enabled only while the chart names
  its host, and otherwise says which value to add; EHOS's API takes `{"known": "<name>"}` as well
  as `{"url": ...}`; `ehosctl assistant-clients add <name>` takes a name as well as a URL. Nothing
  is listed by default, and removing a known assistant is removing its URL.
- **Any other assistant** is listed by its URL, on a host the chart names, as D-214 says.
- **A client that proves itself.** A listed client's document may name `private_key_jwt` as its
  `token_endpoint_auth_method`, with a `jwks_uri` on the same host as the document's URL. EHOS
  fetches the keys as it fetches the document: only for a listed URL, over HTTPS, through the
  egress proxy, with no redirect, a size and time limit, and a cache of at most one day. At the
  token endpoint, such a client authenticates with a client assertion
  ([RFC 7523](https://www.rfc-editor.org/rfc/rfc7523)), verified as a workload's is: issuer and
  subject equal to the client's URL, EHOS's issuer or token endpoint as audience, a short life, and
  its `jti` accepted once on every replica. A request from such a client that sends no assertion is
  refused.
- **Its algorithms.** For an assistant's client, EHOS accepts `RS256` with an RSA key of at least
  2048 bits, and Ed25519, the algorithm resolved from the key, never from the assertion's header.
  Workloads keep Ed25519 only. The metadata's `token_endpoint_auth_signing_alg_values_supported`
  names both.
- Everything else D-214 says holds: a listed URL only, the person's consent at each sign-in, read
  before change, and removing a URL ends its sign-ins.

### Consequences

- Good, because an administrator allows claude.ai, Claude Code or ChatGPT with one action, without
  a URL and without upgrading the chart.
- Good, because the egress proxy's list is still rendered from the chart, so nothing the console
  does widens what the governance plane reaches.
- Good, because a person can sign in from ChatGPT, and EHOS knows that the code is redeemed by
  ChatGPT's key, not only sent to its redirect.
- Bad, because the egress proxy admits `claude.ai` and `chatgpt.com` on an installation that lists
  no assistant. A compromised governance plane could send data to those two hosts over HTTPS.
  Mitigation: the governance plane fetches from them only for a listed URL; an installer who wants
  neither sets `clientHosts: []`; the threat model names the two hosts.
- Bad, because EHOS trusts one more key set per client, fetched from the internet. Mitigation: the
  same fetch, bounds and cache as the document, on the document's own host.
- Bad, because `RS256` is accepted beside Ed25519 for assistants' clients. Mitigation: only for a
  listed assistant's client, with at least 2048 bits, the algorithm taken from the key.
- Neutral: no test here signs in from ChatGPT itself. A test signs in with a document and a key
  shaped as ChatGPT's; the user's check after a release signs in from ChatGPT.

### Confirmation

Tests to write in steps 13 and 14 of [the plan](../plans/assistants-through-mcp.md):

- The chart's default `governance.assistants.clientHosts` equals the catalogue's hosts.
- An administrator lists a known assistant by name in the console and through the API; the action
  is refused, with the value to add, while the chart does not name its host.
- A listed client whose document names `private_key_jwt` and a `jwks_uri` gets a token with a valid
  `RS256` assertion, and is refused with no assertion, a replayed `jti`, a key under 2048 bits, an
  algorithm other than the key's, and a `jwks_uri` on another host.
- A workload's assertion signed with `RS256` is still refused.

## Pros and cons of the options

### The chart names the known hosts by default

- Good, because one action allows a known assistant.
- Good, because what the proxy admits stays declared at install time, as D-125 says.
- Bad, because two hosts are admitted before any assistant is listed.

### The proxy admits a host only once an assistant is allowed

- Good, because the proxy admits the least.
- Bad, because the console then widens the governance plane's egress through the operator, which
  D-125 forbids, and a person holding `ehos.assistant_client.manage` gains that power.
- Bad, because an allowed assistant works only after the proxy is reconfigured, and fails silently
  when the operator does not run.

### The chart names no host by default

- Good, because nothing changes in what the proxy admits.
- Bad, because the administrator still upgrades the chart before the first assistant, which is what
  the user found hard.

### The client proves itself with its key

- Good, because it is what ChatGPT does when the server advertises `private_key_jwt`.
- Good, because the client is authenticated, not only its redirect.
- Bad, because EHOS fetches and caches a key set and accepts `RS256` for these clients.

### EHOS treats ChatGPT as a public client

- Good, because nothing new is fetched or verified.
- Bad, because EHOS's metadata advertises `private_key_jwt` for workloads and is one for every
  client, so ChatGPT would still send an assertion; EHOS would have to accept an assertion it does
  not verify, or stop workloads from using it.

## More information

Decided in the session that planned steps 13 to 15 of
[the plan](../plans/assistants-through-mcp.md), on 7 December 2026; built under [#2193](https://github.com/EmpoweredHouse/eh-os/issues/2193)
(step 13) and [#2194](https://github.com/EmpoweredHouse/eh-os/issues/2194) (step 14).

OpenAI's guide: <https://developers.openai.com/apps-sdk/build/auth>. Revisit when an assistant
people ask for publishes a document no option here accepts, or when a known assistant moves its
document.
