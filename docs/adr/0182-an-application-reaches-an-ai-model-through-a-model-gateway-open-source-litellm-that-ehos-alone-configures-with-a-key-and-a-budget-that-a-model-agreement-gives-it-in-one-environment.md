---
status: proposed
date: 2026-11-16
decision-makers: []
consulted: [D-19, D-51, D-52, D-55, D-56, D-60, D-81, D-99, D-125, D-135, D-136, D-140, D-149, D-175, G-1, "#1557"]
---

# D-182 · An application reaches an AI model through a model gateway, open-source LiteLLM that EHOS alone configures, with a key and a budget that a model agreement gives it in one environment

*Proposed. Five questions under "Open before this is accepted" are not answered, and nothing was
tested against a real provider. If accepted, it amends
[D-51](0051-ehos-yaml-is-defined-by-ehos.md) and
[D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md) (a new key under `needs`),
[D-56](0056-what-a-workload-is-given-at-start.md) (two more variables at start),
[D-55](0055-operator-realises-environments-and-deployments.md) and
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)
(one more peer an environment's pods may reach),
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)
(one more destination the governance plane names, LiteLLM's admin API), and narrows
[G-1](../ADR.md#g-1). It keeps two new kinds of value where
[D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
keeps the secrets people supply. Whether it amends D-99 further, or D-55 further, depends on open
question 5.*

## Context and problem statement

The vision names a model gateway among the shared platform services
([VISION.md](../VISION.md), "Platform capabilities"), and [REQ-09](../REQUIREMENTS.md#req-09) asks
that applications use one under the company's access and usage policies. Nothing is built: the
gateway for models has no code, and had no record before this one
([replaceable seams](../architecture/cross-cutting/replaceable-seams.md), [G-1](../ADR.md#g-1)).

An application that uses an AI model today does it on its own. It names the provider's host in
`needs.egress` of its `ehos.yaml`
([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md))
and keeps the provider's API key as a secret of its own
([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
Three things follow:

- The providers' keys are spread over the applications. Each one is a key to the company's whole
  account at that provider.
- Nobody can say which application, in which environment, spent what.
- Nothing stops the spending. A loop in one application, or a pull request preview, spends until
  the provider's own limit.

The decision is how an application reaches a model so that these three stop being true, with the
least that has to be built. The user set two limits on 12 November 2026: the first version is
small, and EHOS does not take on each provider's API, with its streaming, images, audio and
WebSocket variants, by hand. The first providers are Anthropic and OpenAI, and possibly Groq.

An experiment tested open-source LiteLLM against these needs
([#1557](https://github.com/EmpoweredHouse/eh-os/pull/1557), whose
[README](https://github.com/EmpoweredHouse/eh-os/blob/709c001e76a2dd18d96b4f20aa7a3615c6880c83/experiments/litellm-gateway/README.md)
holds the evidence; it is called "the experiment" below). It ran in Docker, in front of a fake
provider, with no key of a real provider.

## Decision drivers

- **A provider's key is held in one place, and no application needs to hold one.**
- **Spending is attributed and bounded.** Each call is counted against one application in one
  environment, and a budget that a person set refuses a call that would pass it, as closely as
  a count made before the call can.
- **Asking is not having** ([P-6](../TESTING.md#a1-the-nine-properties)): an application that asks
  for models gets none until someone answerable agrees, for one environment, and a withdrawn
  agreement stops the next call ([FM-20](../TESTING.md#authority)).
- **EHOS configures the path and is not on it** ([P-7](../TESTING.md#a1-the-nine-properties)): an
  application that was given models keeps calling them while the governance plane is down.
- **An application's code does not change with the gateway.** It uses the provider's own client
  library, with another address and another key.
- **Small.** EHOS writes no code that reads or translates a model call.
- **The part that is not EHOS's can be replaced.** What an application sees is an address and a
  key, and what a person sees is EHOS.

## Considered options

1. Open-source LiteLLM as the model gateway, which EHOS alone configures
2. A model gateway of EHOS's own, written in Elixir, that passes each provider's API through
3. LiteLLM as a utility service
   ([D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md))
4. Another gateway that exists: Bifrost, agentgateway or `llm_proxy`
5. Nothing: an application keeps naming the provider's host and holding its key

## Decision outcome

Chosen option: **"1. Open-source LiteLLM as the model gateway, which EHOS alone configures"**,
because it is the only one that meets the drivers without EHOS reading a model call, and the
experiment showed each mechanism it rests on working in the open-source version. It meets the
driver on spending only as far as LiteLLM's estimate of a call's cost goes: "Consequences" says
by how much a budget can be passed.

**The model gateway is a part of the installation, and it is off until the installation turns it
on.**

- The chart runs LiteLLM in a namespace of its own, one replica, with a PostgreSQL database for
  LiteLLM's own records. An installation that does not turn the model gateway on runs none of it
  and pays nothing for it.
- The chart names LiteLLM's image by version and digest at its publisher's registry. EHOS's
  release does not copy the image: the official image contains code under a licence that does not
  allow distribution (the experiment, "What could make this design a bad idea").
- The installation's values list the models it offers and the provider's host of each.
- LiteLLM leaves the installation only through a proxy of its own that admits those hosts and no
  other, as an application's proxy does (D-135). Its download of a price list and its telemetry
  are turned off. With a model of Groq it also asks `huggingface.co` for a tokenizer; the
  experiment found no switch for that, the proxy refused it, and the call still worked.
- Signing in to LiteLLM with its master key is turned off (`disable_env_credential_login`).
  LiteLLM still serves the sign-in page, which the filter below keeps from applications. No
  person is meant to sign in to LiteLLM, and nothing is meant to configure it but EHOS.
- The master key is in LiteLLM's pod and in the governance plane's, as a Secret of the cluster
  for each, and nowhere else that EHOS puts it. Whoever reads the cluster's Secrets reads it: the
  installation administrator, and the controllers that read every Secret
  ([the governance plane's trust boundary](../architecture/cross-cutting/governance-plane-trust.md)).
- A filter in front of LiteLLM lets an application's pod reach a named list of paths and no
  other: those the experiment showed counted against a budget (messages, chat completions,
  responses, image generation, and the same for Anthropic through LiteLLM's pass-through), each
  by its method and full path and not by a prefix. LiteLLM serves its
  admin routes on the same port, and the switch that separates them is not in the open-source
  version. Audio and realtime are not admitted until they are tested.

**A provider's key is given to EHOS, and no application sees it.**

- A person who holds a new capability, `ehos.models.manage`, at the whole platform, gives each
  provider's key through EHOS. No interface of EHOS shows it back
  ([FM-24](../TESTING.md#environments-and-promotion)). Where EHOS keeps it, and how it reaches
  LiteLLM, is open question 5.

**An application asks in `ehos.yaml`, and a person agrees for one environment.**

- A new version of `ehos.yaml` adds `needs.models`, a list of the models the application calls,
  by the names the installation offers. It is runtime, as `needs.people` and `needs.mail` are
  ([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md),
  [D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)):
  a deployment that asks is decided as any other, and only the calling waits.
- A person who holds `ehos.models.manage` gives a **model agreement**: that one application, in
  one environment, may call the models it names, up to a budget in US dollars. It lasts across
  deployments until it is withdrawn, and gives only the models that the deployment in force still
  asks for: when a deployment asks for fewer, EHOS takes the others from the key. Giving it, changing its budget or its models, and withdrawing it are each
  recorded in the audit record.
- An ephemeral environment gets no model agreement on its own. One given in advance on an
  environment template is not designed here.

**EHOS makes one key for each model agreement, and the workload is given it at start.**

- When a model agreement is given, EHOS makes a virtual key in LiteLLM through LiteLLM's admin
  API, with the agreement's models and budget, under an alias EHOS chooses that no other key
  has: LiteLLM refuses a second key with the same alias. The governance plane passes the new
  key through once, from LiteLLM's answer to where EHOS keeps a secret's value (D-99), and does
  not keep it itself.
- The workload is given the gateway's address and its key at start, as two environment variables
  (D-56). It needs the governance plane for neither afterwards. A workload that is already
  running when the model agreement is given has neither, so giving one decides a new deployment
  from the last one's spec, as the rotation of a secret does (D-99, D-135). The application
  there restarts.
- The operator writes a network rule that lets the pods of that application in that environment
  reach the filter's pods on its port, and nothing else in the gateway's namespace, and only
  while the model agreement holds, as it does for a service agreement (D-175).
- A change to the agreement's budget or models changes the key in LiteLLM. Withdrawing the
  agreement deletes the key and the rule. The rule is removed whether or not LiteLLM answers.
  EHOS shows the withdrawal as done only once LiteLLM confirmed the deletion, and until then as
  not finished, and it tries the deletion again until LiteLLM confirms it or answers that the
  key is not there; that answer was not tested. The same holds when a deployment asks for fewer
  models. In the experiment, with one replica, the next call with a
  deleted key or past a lowered budget was refused; a change of a key's models was not tested.
- The open-source version cannot give a key a new value: the route that does is in the paid
  version, which was read in LiteLLM's code, not run. EHOS replaces a key by making a new one,
  deploying with it, and deleting the old one. LiteLLM counts spend and budget for each key, so
  what a replacement does to them is an open question below.

**LiteLLM decides each call, and EHOS reads what was spent.**

- LiteLLM refuses a call for a model that the key does not name, and a call once the budget is
  reached. These are LiteLLM's answers, with its own status codes (403 and 422), not refusals of
  EHOS, and [refusals.md](../refusals.md) does not list them.
- EHOS reads each key's spend and budget from LiteLLM's API. The console and `ehosctl` show, for
  each application and environment, the models, the budget and the spend, to whoever may see the
  application there. The spend that LiteLLM reports can be up to 10 seconds behind; the count
  that refuses a call is not. The read has a time limit, and the page says so when LiteLLM does
  not answer.
- LiteLLM keeps one row for each call: the model, the tokens, the cost and the time. It keeps no
  prompt and no answer. EHOS's audit record holds the agreements, not the calls.

**The caller's contract still names it.** An application that calls a model declares what the
model does for it as an `external` dependency in its contract, named after the business fact and
not the vendor ([D-19](../ADR.md#d-19)), so a run that waits
for the gateway is suspended, not in breach ([FM-14](../TESTING.md#outages)).

**Not designed.**

- The cost of one run of a process, through a correlation identifier. LiteLLM keeps a tag that a
  call sends in a header, so this needs no gateway of EHOS's own.
- Names that the company maps to models, and a fallback from one model to another.
- A warning before a budget is reached, and a forecast.
- A person's own tools, such as a coding agent, through the gateway.
- A model that runs in the cluster, and a model agreement that limits the providers.
- A model agreement on an environment template.
- More than one replica. LiteLLM then needs Redis to count a budget across replicas.
- A limit on how often a key may call, and what removes LiteLLM's old rows.
- Replacing LiteLLM's master key.
- What compares LiteLLM's keys with EHOS's model agreements, for example after LiteLLM's
  database is restored from a backup.
- Refusing a provider's host in `needs.egress` when the gateway is on.
- A utility service (D-175) that asks for models. Its `ehos.yaml` may not give `needs.models`.

### Open before this is accepted

1. **A real provider.** The experiment's questions 1 to 3 (the budget, unchanged client
   libraries, the spend records) are repeated with real keys of Anthropic and OpenAI. Until then
   the stream formats, the token counts and the prices are the vendor's claim.
2. **Where LiteLLM's database is.** The experiment gave it a PostgreSQL instance of its own. A
   database of its own in an instance that exists saves memory but opens a path from the
   gateway's namespace to that instance, and EHOS's own database is apart and confined
   ([D-60](0060-ehos-database-apart-and-confined.md)). This record assumes an instance of its
   own until the other is shown to work with a role that can make no database and read no other.
3. **What the filter in front of LiteLLM is**, whether the network can also keep everything
   but the governance plane from the admin routes, and whether the filter and LiteLLM serve TLS
   under a certificate authority their callers verify. An application's key crosses the pod
   network on each call, the master key on each call of the governance plane, and, by one answer
   to question 5, a provider's key. One call to a
   route that names no model, such as a list of files or batches, shows whether one application
   can read what another stored at the provider: every application calls with the same
   provider's key.
4. **How much the server needs.** One worker took about 800 MiB and, at 1 vCPU, about 90 to 120
   calls a second against a fake provider that answered in 1 second, with the load generator on
   the same machine. Answers that take 10 to 60 seconds keep more connections open at the same
   rate, which was not tested. The vendor recommends 4 GiB. The gateway is four pods, LiteLLM, its
   database, the filter and its proxy, and only LiteLLM was measured.
   The servers that `ehosctl` makes have 2 to 4 vCPUs and 8 to 12 GB
   ([INSTALLING.md](../INSTALLING.md)). What the chart asks for, and what a server with the
   gateway on must have, is measured on a cluster.

5. **How the providers' keys reach LiteLLM.** Through its admin API, the governance plane sends
   the value when the person gives it, since D-99 lets it write a value and not read one back,
   and LiteLLM's database then holds the key. As its pod's environment, the operator must write a
   Secret in a namespace that is not an environment's (D-55). Either moves a boundary that an
   accepted record draws. Whether LiteLLM's admin API gives a provider's key back to the holder
   of the master key was not tested.

Two smaller ones:

- Over what period a budget counts, which the experiment did not test.
- What replacing a key does to the spend and the budget: a new key starts at no spend, so EHOS
  either carries the old key's spend into the new key's budget or the replacement resets it.
  While the new deployment rolls out, the old key and the new one both take calls, so carrying
  the spend over does not hold the two to one budget. How they share what is left is part of
  the question.

### Consequences

- Good, because no application needs to hold a provider's key, and a key that leaks from a
  workload is worth one application's budget in one environment, and what the admitted paths let
  it read at the provider, until it is deleted.
- Good, because what each application spent in each environment is one number that EHOS shows,
  and a budget stops it.
- Good, because EHOS reads no model call: streaming, images, the Responses API and each
  provider's own API passed through LiteLLM with the official client libraries unchanged.
- Good, because an application is given models as it is given mail or the people: it asks, a
  person agrees, and the agreement is withdrawn in one place.
- Good, because calls keep working while the governance plane is down
  ([FM-11](../TESTING.md#outages)).
- Good, because an application sees an address and a key, so another gateway behind them changes
  no application.
- Bad, because the key is a secret that can be copied. Whoever holds it calls models as that
  application until the key is deleted. A workload's own credential
  ([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md))
  would bound what a call carries to ten minutes, though the client key that takes it can be
  copied too, and the open-source version does not check one.
- Bad, because a budget can be passed. LiteLLM reserves a call's cost from `max_tokens` and an
  estimate of the input, so spend passed the budget by about one call in the experiment, and a
  call that sends no `max_tokens` can pass it by more. When the fake provider sent more tokens
  than `max_tokens`, spend reached 10 times the budget; the providers document `max_tokens` as a
  maximum, which was not checked against one. Only the paid version can require `max_tokens`
  (read in LiteLLM's code, not run).
- Bad, because LiteLLM holds every provider's key, and its master key controls all of it. In
  March 2026 two of its releases on PyPI stole credentials. The digest, the proxy that admits
  only the providers' hosts, and the filter are the mitigations; they do not stop a release that
  sends a key to a provider's own host, in the names it asks the cluster's DNS for
  ([G-1](../ADR.md#g-1)), or in a new pod's first moment ([G-23](../ADR.md#g-23)).
- Bad, because a governance plane that is taken over holds the master key: it makes a key with
  no budget, and changes or deletes any key, and EHOS's audit record does not show it
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- Bad, because the installation gains a second runtime, about 800 MiB of memory, an image of
  1.7 GB, and a database of 102 tables that LiteLLM migrates at start. LiteLLM released four
  times on the day of the experiment, so following it is work.
- Bad, because the chart names an image at its publisher's registry, so an installation with no
  way out to that registry cannot turn the gateway on.
- Bad, because one pod is a single point of failure for every application's model calls, and
  one application that calls in a loop can take it from all the others, in every environment: a
  key has no limit on how often it calls.
- Bad, because LiteLLM writes a row for every call that succeeds and for a call refused for its
  model, at no cost to the caller's budget, and nothing removes old rows. A loop can fill the
  database's volume. A call refused for the budget was not checked.
- Bad, because a restore of LiteLLM's database brings back a key that no model agreement has,
  and nothing finds it. A key whose deletion LiteLLM has not confirmed yet still works for a
  caller that the network admits, until a later try succeeds.
- Bad, because giving a model agreement, or replacing its key, restarts the application in that
  environment, production included, by a person who may not deploy there. Giving the key only at
  the next deployment would avoid it, and would make a second person finish every agreement.
- Bad, because a refused call carries LiteLLM's words and status codes, which EHOS does not
  control and which can change with a release.
- Bad, because nothing stops an application from naming a provider's host in `needs.egress` and
  holding a key of its own. A person who registers its authority sees the host.
- Bad, because the cost is LiteLLM's calculation from a price list in its image. It can differ
  from the provider's invoice, and nothing reconciles them.
- Bad, because an environment's pods reach one more peer of the platform, the filter's pods, and
  admission must hold that peer as it holds the others (D-136). Admission holds the peers a pod
  may reach and not which pods a rule admits, so only the operator's code keeps the rule to the
  applications that hold a model agreement, as for a utility service (D-175). The node, a pod on
  the node's network and a new pod's first moment are held by no rule.
- Neutral: the spend of one call is in LiteLLM's database, not in EHOS's. EHOS reads it and keeps
  no copy.

### Confirmation

None of these tests exists; each must be written, and [TESTING.md](../TESTING.md) gives them their
identifiers.

- An application that asks for models and has no model agreement is given no key and no address,
  and a cluster test shows its pod cannot open a connection to the gateway (P-6).
- A cluster test: with a model agreement, the provider's unchanged client library gets an answer
  through the gateway, and a call for a model the agreement does not name is refused.
- A cluster test: a call past the budget is refused, and after the budget is raised the next
  call passes.
- A cluster test: once the model agreement is withdrawn, the next call is refused (FM-20), and
  the audit record holds the giving and the withdrawal.
- A cluster test: an application's pod is refused on LiteLLM's admin routes and its sign-in
  page, with the application's key and with none, and cannot open a connection to LiteLLM's own
  port, its database or its proxy.
- A cluster test: LiteLLM reaches a provider's host it was given and no other host outside the
  installation.
- A cluster test: with the governance plane stopped, an application that holds a key gets an
  answer (FM-11).
- No API route, console page or `ehosctl` command returns a provider's key or an application's
  key (FM-24).
- The spend that EHOS shows for an application in an environment equals the sum of LiteLLM's rows
  for its keys, once LiteLLM has written them (within 10 seconds in the experiment).

## Pros and cons of the options

### 1. Open-source LiteLLM, which EHOS alone configures

- Good, because the experiment showed budgets, lists of models, unchanged client libraries, spend
  through the API, a proxy that admits only named hosts, and a deleted key refused at once, all
  in the open-source version.
- Good, because EHOS builds an agreement, a key and a page, and no proxy.
- Bad, because of the copyable key, the budget that trusts the caller, the size, and the trust
  placed in one vendor's releases, as "Consequences" says.

### 2. A model gateway of EHOS's own, in Elixir

Nothing of this option was written or run. It is described from EHOS's code and from the
providers' documentation.

**What it would be.** One more role of EHOS's image, on the path of every model call, as the data
gateway is on the path of a database session
([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)).
It passes each provider's own API through and translates nothing, so an application still uses
the provider's client library. For each call it would:

1. Check the workload's own credential, the ten-minute one that a workload which asks for the
   people or for mail already takes (D-81, D-140, [D-33](0033-credential-format-and-keys.md)),
   against EHOS's keys. A workload that asks for models would be let take one too.
2. Find the model agreement, and refuse a model it does not name or a call past its budget, as a
   refusal of EHOS, in EHOS's words.
3. Put the provider's key in place of the credential, and send the call on, unchanged, through
   its proxy.
4. Read what the call used from the provider's answer, price it from a list EHOS keeps, and add
   it to the count of that agreement.

**What EHOS already has.** The libraries are in its lock file: Bandit serves, Req and Finch call
and stream, and `mint_web_socket` carries a WebSocket. The workload's credential, the agreement
per environment and its audit rows follow D-81 and D-140. The data gateway is the pattern for a
role that is on a data path and apart from the governance plane.

**What it would have to write.**

- **A reader of usage for each kind of call it admits.** This is the part that grows. Anthropic's
  stream gives the input tokens in its first event and a cumulative count in a later one, and its
  documentation says that new kinds of event may come
  ([streaming messages](https://platform.claude.com/docs/en/build-with-claude/streaming)).
  OpenAI's Responses API has events of its own and a WebSocket mode beside HTTP
  ([streaming responses](https://developers.openai.com/api/docs/guides/streaming-responses)).
  Images, audio and realtime each say what they used in another way. A kind of call with no
  reader is either not admitted or not counted.
- **A count that reserves before the call.** A count that adds only after the answer lets calls
  made together all pass: `llm_proxy`, tested that way, spent nine times its budget.
- **A price list**, for each model, kept current by EHOS's releases.
- **A store of its own** for the model agreements, the counts and the rows, so that counting
  does not need the governance plane, with a way for the governance plane to write the
  agreements there and read the counts. That is one more destination for it (D-125).
- **The handling of long answers**: streams that last minutes, a limit on a call's size and time,
  and what is counted when a stream breaks before its last event.

**Pros and cons.**

- Good, because what a call carries lasts ten minutes, so a credential that leaks from a log or
  from the network expires. The client key that the workload takes it with
  ([D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)) lasts,
  is a file in the pod, and can be copied, as LiteLLM's key can.
- Good, because there is no vendor's master key, admin API or sign-in page to keep from
  applications, and no second database that a vendor migrates. The governance plane still needs
  a way to write to the gateway's store.
- Good, because it adds no runtime, no vendor's releases to follow, no licence to read, and no
  image from another registry. An installation with no way out to a registry can turn it on.
- Good, because a refusal is EHOS's own, and the budget's rule is EHOS's to choose: it can require
  `max_tokens`, count by the month, or count by a run of a process.
- Good, because a first version can admit two kinds of call, Anthropic's messages and one of
  OpenAI's, and need two readers.
- Bad, because calls stop within ten minutes of the governance plane stopping: it alone issues
  the workload's credential, and D-81 records that as a deviation from P-7. Option 1 does not
  have this. A gateway that accepted something longer-lived would accept something that can be
  copied.
- Bad, because a refused call is recorded as other refusals are
  ([FM-21](../TESTING.md#authority)) only up to a bound
  ([D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)),
  and only once it reaches the audit record, which the gateway does not write itself.
- Bad, because how the providers' keys reach the role is open as in option 1: a second reader of
  OpenBao, in a role that opens a port (D-99), or a Secret outside an environment (D-55), which
  the cluster's Secret readers read.
- Bad, because a gateway that is taken over is handed, on each call, a credential that EHOS's API
  accepts for ten minutes, unless the gateway gets an audience of its own (a change to D-33).
- Bad, because the count trusts what the caller lets it see. A stream that is closed early, or
  one that does not ask for its usage, is charged at its reservation or not at all, and a
  reservation needs an estimate of the input for each provider.
- Bad, because every other kind of call is a reader EHOS writes, tests against recorded answers
  and keeps current: images, audio, realtime, the next API a provider adds. Until a reader
  exists, an application that needs that kind of call names the provider's host and holds a key
  of its own, as today.
- Bad, because a provider that changes an answer breaks the count, or the call, until EHOS
  releases. LiteLLM's four releases on one day are this work, done by someone else.
- Bad, because code that EHOS wrote then holds every provider's key and reads every call. A
  defect there is EHOS's, and it is a new boundary for the threat model
  ([D-164](0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md)).
- Bad, because the cost EHOS shows is then EHOS's own calculation, from a price list it must
  keep.
- Bad, because its size is not known. Its memory and its speed were not measured, where
  LiteLLM's were, and the work to build it was not estimated.

**Why it is not chosen, and what would change that.** The user's two limits decide it: a small
first version, and no provider's API handled by hand. Option 2 installs less and writes more;
option 1 installs more and writes less. Option 2 becomes the better one if the first
applications need only the two kinds of call above, and what LiteLLM adds to a server, or a key
that every call carries for as long as its agreement lasts, is not acceptable. A middle way stays
open too: this gateway in front of LiteLLM, checking the credential and the agreement while
LiteLLM translates and counts. It replaces the key that a call carries with one that lasts ten
minutes, keeps LiteLLM's size, stops with the governance plane as option 2 does, and holds every
agreement's LiteLLM key itself.

### 3. LiteLLM as a utility service (D-175)

- Good, because nothing new is built: a utility service is deployed, promoted and agreed to
  already.
- Bad, because a utility service keeps no data and cannot tell its callers apart, and a budget
  needs both.
- Bad, because whoever may deploy the service would give the agreement, not whoever answers for
  the company's spending, and nothing in EHOS would hold a budget or show a spend.
- Bad, because each production environment would run a copy that holds every provider's key.

### 4. Another gateway that exists

- Good, because Bifrost (Go) and agentgateway (Rust) are each under one licence, Apache-2.0.
- Bad, because neither was tested, so nothing is known of their budgets, their spend records or
  their behaviour behind the proxy.
- Bad, because `llm_proxy` (Elixir) was tested and failed: its migrations failed on PostgreSQL,
  its streaming failed, it did not use the proxy, and 30 calls at once spent nine times the
  budget (the experiment, "Other gateways that were looked at").

### 5. Nothing

- Good, because it works today and costs nothing to build.
- Bad, because each of the three problems in the context stays.

## More information

No issue. The discussion was with the user on 12 and 16 November 2026, and the evidence is the
experiment in [#1557](https://github.com/EmpoweredHouse/eh-os/pull/1557), a parked pull request
that is not merged.

A change that gives the console something a person does gives it to `ehosctl` too: the model
agreement and the providers' keys need their commands in
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools) when they are built.

Revisit this decision when a key that every call carries for as long as its agreement lasts is
not acceptable, when the cost of a
run of a process is needed and a tag is not enough, when LiteLLM's licence or its releases stop
being acceptable, or when one replica no longer carries the load.
