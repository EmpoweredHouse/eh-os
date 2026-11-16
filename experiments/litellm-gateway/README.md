# Can open-source LiteLLM be the model gateway of EHOS?

> **Parked experiment. Do not merge.** This directory keeps the evidence of a throwaway experiment
> until someone writes a decision record about a model gateway. Nothing here is decided, and EHOS
> does not use any of it.

This page records what open-source LiteLLM did when it was tested against the needs of a first model
gateway for EHOS. It is for the person who writes the decision record and for the reviewers of that
record. The [glossary of eh-os](../../docs/architecture/glossary.md) defines the words of EHOS on this
page.

## Where the design stands

### The problem

Today, an application that uses an AI model names the host of the provider in `needs.egress` of its
`ehos.yaml`. It also keeps the API key of the provider as its own secret. This has three results:

- The keys of the providers are in many applications.
- Nobody knows which application, in which environment, spent which amount.
- Nothing stops the spending.

### The core of the design (part 1, small)

A *model gateway* is a service that all model traffic of the applications goes through. In this
design, LiteLLM is the model gateway:

1. LiteLLM runs in a namespace of its own. Its admin UI is off. Only EHOS knows its master key.
2. EHOS does not touch the model traffic. EHOS configures LiteLLM through the admin API of LiteLLM.
3. An application declares `needs.models` in its `ehos.yaml`.
4. A person agrees to the models of the application for one environment, with a budget and a list of
   models. This page calls that agreement a *model agreement*. It follows the pattern of the mail
   agreement.
5. EHOS makes one virtual key of LiteLLM for each application in each environment. The workload gets
   the key and the address of the gateway when it starts.
6. An environment can reach only the gateway. LiteLLM reaches the providers only through the egress
   proxy, which admits only named hosts.
7. The console and `ehosctl` show the spend and the budget.
8. When a person withdraws the model agreement, EHOS deletes the key.

The first providers are Anthropic and OpenAI, and possibly Groq.

### Later (part 2, ideas only)

- The cost of one run of a process, through a correlation identifier.
- Model aliases that the company maps to models, and an explicit fallback.
- Alerts and a forecast of the spend.
- Tools of people, such as Claude Code, through the gateway.
- Models that run in the cluster, and a limit on the providers for each model agreement.
- A gateway of EHOS in front of LiteLLM, if a key that a workload can copy becomes a problem.

### What is next

Nothing is decided. When the work starts again:

1. Repeat questions 1 to 3 below with real keys of the providers.
2. Run LiteLLM in a database of its own, in a PostgreSQL instance that already exists. Show that the migrations at start, the spend records and the budgets still
   work. Measure the memory that this saves.
3. Give the database role of LiteLLM no right to create databases and no access to another database.
   Show that LiteLLM still starts and migrates. Show that the role cannot read another database.
4. Write the decision record.

## What was tested

The experiment answered five questions:

1. Does a virtual key stop the spending at its budget, also with concurrent and streaming requests?
2. Do the unchanged SDKs of Anthropic and OpenAI work when only the base URL and the key change?
3. Can EHOS read the spend of a key, and of each request, through the API?
4. Does LiteLLM work behind an egress proxy that admits only the hosts of the providers?
5. Can a person disable the admin UI, and does a blocked or deleted key stop the next request?

The test also measured the memory, the start-up time, the added latency, and the throughput at
1 vCPU and 2 GiB.

### The set-up

- LiteLLM ran in Docker, not in the local cluster: the local cluster did not exist on the machine.
- LiteLLM, PostgreSQL, a fake provider and the clients were on a Docker network with no route out.
  Only Squid was also on a network with access to the internet. LiteLLM had `HTTPS_PROXY` set to Squid.
- A packet capture in the network namespace of LiteLLM recorded each new outbound connection.
  "How to run the experiment again" gives the command.
- No key of a real provider was available. A fake provider (`fake_provider.py`) answered in the
  formats of Anthropic and OpenAI, with fixed token counts. For question 4, LiteLLM called the real
  hosts with keys that are not valid.

| Image | Version and digest |
| --- | --- |
| LiteLLM | `ghcr.io/berriai/litellm-database:v1.108.5@sha256:5e5f6cddbbf15e44538081caec703dc56501c91ad2f574cb1ad4fc68714bcce7` |
| PostgreSQL | `postgres:17.6-alpine@sha256:ef257d85f76e48da1c64832459b59fcaba1a4dac97bf5d7450c77753542eee94` |
| Squid | `ubuntu/squid:6.10-24.10_beta@sha256:c9f5212b147a766529c7b026e2bebed37b998d33d0066b658596af5eba7cc65c` |
| netshoot, for the packet capture | `nicolaka/netshoot:v0.14@sha256:7f08c4aff13ff61a35d30e30c5c1ea8396eac6ab4ce19fd02d5a4b3b5d0d09a2` |

Version 1.108.5 is on the long-term support line of LiteLLM.

## The answers

### 1. Does a virtual key stop the spending at its budget?

Yes. This holds for open-source LiteLLM.

- `POST /key/generate` with `max_budget`, `models` and `metadata: {application, environment}` makes
  a key. Each `key_alias` must be unique: a second key with the same alias gets 400.
- The fake provider reported 1000 input and 1000 output tokens (`FAKE_IN_TOK=1000`). Each request
  cost $0.018. After 3 requests, the fourth request got 422:
  `{"type":"budget_exceeded","message":"Budget has been exceeded! … Current cost: 0.054, Max budget: 0.05"}`.
  The status is not 429 or 402.
- A request for a model that is not in the list of the key gets `403 key_model_access_denied`. This
  is also true for `/v1/messages` and for the `/anthropic` pass-through.

LiteLLM reserves the maximum cost of a request before it sends the request. The reservation is the
cost of the input estimate plus `max_tokens` output tokens. LiteLLM admits a request while the
reserved total is below the budget. Thus the spend can go over the budget by about one request.

For the next table, the fake provider reported 10 input and 1000 output tokens (`FAKE_IN_TOK=10`).
The prompt is short, so the input is small. Each request cost $0.015.

| Test (budget $0.05, `max_tokens` 1000) | Result |
| --- | --- |
| 30 concurrent requests | 4 succeed, 26 get 422, the spend is $0.060 |
| 30 concurrent streaming requests | 4 succeed, 26 get 422, the spend is $0.060 |
| 100 concurrent requests | 4 succeed, 96 get 422, the spend is $0.060 |

- If a request has no `max_tokens`, LiteLLM reserves 16,384 output tokens. For Claude Sonnet, that
  is about $0.25. A small budget thus refuses such a request early.
- The reservation trusts `max_tokens` and the input estimate. In an earlier run, the fake provider
  sent more tokens than `max_tokens`, and the spend was 10 times the budget. The providers document
  `max_tokens` as a maximum. The experiment did not verify this with a real provider.
- A request with no `max_tokens` can produce more than the 16,384 tokens that LiteLLM reserves. Then
  the spend can go over the budget by more than one request.
- With more than one replica of LiteLLM, the counters of the reservation need Redis. Without Redis,
  each replica counts alone. This was not tested.

The source code limits some functions to the paid Enterprise version. These functions were read in
the code, not run:

- `enforced_params`, which could make `max_tokens` mandatory.
- Tags on a key.
- `/key/regenerate`.
- `/spend/report`.

Budgets, lists of models, the metadata of a key, the reservation, and blocking and deleting a key are
in the open-source version.

### 2. Do the unchanged SDKs work?

Yes. This holds for open-source LiteLLM. The official Python SDKs (anthropic 0.84, openai 2.33) worked
when only `base_url` and `api_key` changed. Each of these calls returned 200 and recorded a cost:

- Anthropic `/v1/messages`, with and without streaming.
- The `/anthropic` pass-through, with and without streaming. The virtual key goes in `x-api-key`.
- OpenAI chat completions, with and without streaming.
- The OpenAI Responses API, with and without streaming.
- OpenAI image generation (`gpt-image-1`, cost $0.167 from its usage).

The pass-through checks the list of models of the key. It replaces the virtual key with the key of
the provider. It sends the other headers of the client to the provider, also the correlation headers.

The realtime WebSocket `/v1/realtime` went through LiteLLM and Squid to `api.openai.com`, which
refused the key that is not valid. LiteLLM also has `/v1/audio/speech` and
`/v1/audio/transcriptions`. The audio endpoints were not tested.

### 3. Can EHOS read the spend through the API?

Yes. This holds for open-source LiteLLM.

| Endpoint | What it gives |
| --- | --- |
| `GET /key/info?key=…` | The spend, the budget, the models, the metadata and the blocked state of one key |
| `GET /spend/logs?api_key=…` | One row for each request of a key |
| `GET /spend/logs/v2` | The same rows, in pages |
| `GET /spend/tags` | The total spend for each tag |
| `GET /user/daily/activity` | The daily totals for each key |

A row of `/spend/logs` contains:

- The call type, the model and the model group.
- The input tokens, the output tokens and the cost.
- The request tags and the request ID.
- The start time, the end time and the status.
- The hash of the key and the alias of the key.

The row does not contain the metadata of the key. EHOS must join the rows on the alias or on the
hash of the key.

- `GET /key/info` can lag the spend by up to 10 seconds (`PROXY_BATCH_WRITE_AT`). The counter that
  enforces the budget does not lag.
- The header `x-litellm-tags: corr:<id>` puts the tag in `request_tags`, also for the pass-through.
- The header `x-litellm-spend-logs-metadata` puts its JSON in `metadata.spend_logs_metadata`, but not
  for the pass-through.
- For chat completions without streaming, the response header `x-litellm-call-id` is equal to the
  `request_id` of the row.
- LiteLLM stores no prompts and no responses by default.
- A request that LiteLLM refuses for its model writes a row with a cost of $0.

### 4. Does LiteLLM work behind an egress proxy?

Yes. LiteLLM reached the three hosts only through Squid:

- `api.anthropic.com`, `api.openai.com` and `api.groq.com` each answered 401 for the key that is not
  valid. Squid logged `TCP_TUNNEL 200` for each host.
- Squid refused Gemini, which is not on its list, with `TCP_DENIED 403`.
- The capture started about 1 second after LiteLLM. From then on, it showed no connection from LiteLLM to any address except Squid, PostgreSQL and
  the fake provider.

LiteLLM tried to reach other hosts:

| Host | When | Why | How to stop it |
| --- | --- | --- | --- |
| `raw.githubusercontent.com` | At start, 3 times | It downloads the price list. When it cannot, it uses the copy in the image. | `LITELLM_LOCAL_MODEL_COST_MAP=True` |
| `huggingface.co` | At run time | It downloads a tokenizer for Llama models on Groq. The request still worked when Squid refused it. | Not found |

- Telemetry goes out only when `LITELLM_TELEMETRY_ENDPOINT` is set. `LITELLM_TELEMETRY_DISABLED=True`
  turns it off.
- The licence check runs only when `LITELLM_LICENSE` is set.

### 5. Can a person disable the admin UI, and does a blocked key stop at once?

Partly. This holds for open-source LiteLLM.

- With `DISABLE_ADMIN_UI=True`, LiteLLM still serves `/ui/` (200).
- `POST /login` with the user `admin` and the master key as the password succeeded (303). After
  `disable_env_credential_login: true` in `general_settings`, the same login got 401.
- The admin API and the model API use one port. The switches that separate them
  (`DISABLE_ADMIN_ENDPOINTS`, `DISABLE_LLM_API_ENDPOINTS`) are in the Enterprise version only.
  Without them, a path filter in front of LiteLLM must keep the admin routes away from the
  applications.
- `/openapi.json` is public (721 paths). `/metrics` gets 401.

| Action through the admin API | The next request of the key |
| --- | --- |
| `POST /key/block` | 401 "Key is blocked" |
| `POST /key/unblock` | 200 |
| `POST /key/delete` | 401 `token_not_found_in_db` |
| `POST /key/update` with a lower `max_budget` | 422 |

These results are for one replica.

- A virtual key cannot use `/key/generate`, `/spend/logs` or `/key/list` (401 or 403).
  `/v1/models` shows only the models of the key.
- `/model/new` with a virtual key gets 500, not 403.
- The master key gives access to all of LiteLLM: the keys, the spend, the models and the UI login.
- LiteLLM keeps its data in PostgreSQL: 102 tables, from 220 Prisma migrations that run at start.
  LiteLLM stores a hash of each key. One replica does not need Redis.

#### Where can the database of LiteLLM be? (not tested)

In this experiment, LiteLLM had a PostgreSQL instance of its own. To use less memory, LiteLLM could
use a database or a schema in an instance that already exists. Prisma takes a schema in the
database URL (`?schema=`). The experiment did not test this.

A schema in the database of EHOS is not advised, for three reasons:

- A process that holds the keys of the providers would connect to the database that holds the
  authority, the agreements and the audit of EHOS.
- The 220 migrations of LiteLLM would run in a database that EHOS migrates.
- The spend rows, one for each request, would grow in that database.

A database of its own, with a role of its own, in an instance that already exists, saves the same
memory. Nobody checked which instance holds the database of EHOS today, or if a second database can
go in it. The two databases still share the connections and the disk of the instance. LiteLLM also
needs a network path from its namespace to that instance. The decision record must name that path.

## How much does LiteLLM need?

### Without a limit

| Measure | Result |
| --- | --- |
| Time to ready, after the container starts | 5.6 to 6.5 seconds; the first start runs the migrations |
| Memory of one worker | about 800 to 820 MiB, after the tests of questions 1 to 5 (Python 791 MiB, Prisma engine 43 MiB) |
| Size of the image | 1.72 GB |
| Added latency, median of 300 small requests | chat +11.5 ms, `/v1/messages` +13.9 ms, pass-through +13.7 ms |

The added latency is the time through LiteLLM minus the time straight to the fake provider, one
request after the other, with `FAKE_DELAY_MS=0`. The direct time was 44 ms, mostly in the Python
HTTP server of the fake provider.

### At 1 vCPU and 2 GiB

LiteLLM ran with `cpus: 1.0` and `mem_limit: 2g` (`compose.load.yaml`), with one worker. All requests
used one virtual key with a budget, so the reservation and the spend writes ran. The fake provider
answered after 1 second (`FAKE_DELAY_MS=1000`) and reported 200 input and 1000 output tokens
(`FAKE_IN_TOK=200`). `litellm-load.env` also turns off the price download and the telemetry, and
logs errors only. A load generator (`loadtest.py`) kept a fixed number of clients busy for
30 seconds at each level.

With 10 concurrent clients and a delay of 1 second, the fake provider alone took 1 second plus
about 60 ms. The overhead in this table includes those 60 ms.

| Mode | Concurrent clients | Requests per second | Errors | Overhead p50 / p95 |
| --- | --- | --- | --- | --- |
| Chat completions | 10 | 9.2 | 0 | 76 / 97 ms |
| Chat completions | 50 | 45.2 | 0 | 88 / 166 ms |
| Chat completions | 100 | 89.5 | 0 | 75 / 205 ms |
| Chat completions | 200 | 96.0 | 6 | 145 / 5,429 ms |
| Chat completions | 400 | 74.4 | 11 | 4,427 / 7,116 ms |
| Chat, streaming | 10 | 9.2 | 0 | 91 / 113 ms |
| Chat, streaming | 50 | 43.3 | 0 | 127 / 392 ms |
| Chat, streaming | 100 | 83.8 | 0 | 137 / 430 ms |
| Chat, streaming | 150 | 120.0 | 0 | 156 / 491 ms |
| `/v1/messages`, streaming | 50 | 45.6 | 0 | 74 / 225 ms |
| `/v1/messages`, streaming | 100 | 88.4 | 0 | 67 / 361 ms |

- The CPU reached 100 % of the vCPU at about 90 to 120 requests per second. Above that, the latency
  went up to some seconds and some connections closed.
- The memory was 595 MiB after the start, before the first request. The peak under load was
  812 MiB, close to the 800 to 820 MiB measured after questions 1 to 5. The kernel did not stop the
  container, and the container did not restart.
- All 22,217 requests that succeeded have a row in `LiteLLM_SpendLogs`. The spend of the keys is equal
  to the sum of the rows ($346.59).
- The start on an empty database took 9.0 seconds at 1 vCPU.
- The vendor recommends 1 vCPU and 4 GiB for each pod with one worker
  ([production guide](https://docs.litellm.ai/docs/proxy/prod)).

`stats-plain.log` and `stats-stream.log` hold the CPU and memory samples, about one each
2 seconds. Each sample is one call of
`docker stats --no-stream --format '{{.CPUPerc}} {{.MemUsage}}' litellm-exp-litellm-1`, with the time
in front.

## What was not verified

- Answers of the real providers: the formats of the streams, the token counts and the prices. No key
  was available.
- The audio endpoints, and realtime after its first message.
- More than one replica, and Redis.
- LiteLLM in a schema or a database of an instance of PostgreSQL that already exists.
- LiteLLM in the k3d cluster, with network policies of Kubernetes.
- The download from `huggingface.co` was refused, not turned off.
- Responses that take 10 to 60 seconds. They keep more connections open at the same request rate.
- The load generator ran on the same machine as LiteLLM.

## What could make this design a bad idea

- **The master key gives full control.** The admin API and the UI login use the same port as the
  traffic of the applications. Safety depends on the settings and on a path filter in front of
  LiteLLM.
- **LiteLLM is large and changes often.** It uses about 800 MiB and 102 tables. On the day of the
  test, LiteLLM published 4 releases.
- **The supply chain of LiteLLM failed one time.** In March 2026, versions 1.82.7 and 1.82.8 on PyPI
  stole credentials. Pin the image by digest and keep the egress proxy.
- **The budget trusts the client.** The reservation depends on `max_tokens` and on the input
  estimate. Only the Enterprise version can make `max_tokens` mandatory.
- **Some status codes are unusual.** A budget refusal is 422. `/model/new` with a virtual key gets
  500, not 403.
- **The licence has two parts.** The code outside `enterprise/` is MIT. The licence of `enterprise/`
  does not allow copies or distribution. The official image contains `/app/enterprise`. If EHOS
  copies the image into its own registry or bundle, EHOS distributes that code. Instead, refer to the
  image on ghcr.io, or build an image from the MIT part.

## Other gateways that were looked at

- **Bifrost** (Go, Apache-2.0) and **agentgateway** (Rust, Apache-2.0) are possible alternatives.
  They were read about, not tested.
- **llm_proxy** (Elixir, MIT, version 0.3.1) was tested with the same questions, in library mode on
  PostgreSQL. Its migrations failed on PostgreSQL. Its streaming through the built-in providers
  failed. It did not use `HTTPS_PROXY`. Its budget had no reservation: 30 concurrent requests spent
  9 times the budget. These defects are reported to its author.
- If the configuration of keys, budgets and spend stays behind one interface in EHOS, a later change
  of the gateway does not change the applications. The applications see only an address and a key.

## How to run the experiment again

Prerequisites: Docker and the images above. Run each command in this directory.

1. Make a file `.env` with `LITELLM_MASTER_KEY=sk-master-<random hex>` and
   `PG_PASSWORD=<random hex>`. Git ignores this file.
2. Start the services with the fake provider:
   `FAKE_IN_TOK=1000 docker compose up -d --wait postgres squid fake client litellm`.
   The `--wait` option returns when LiteLLM answers its readiness route. It fails after 90 failed
   checks.
   Use `--wait` again each time that you start or recreate `litellm`.
3. Run a script in the client container, for example
   `docker compose exec client python /exp/budget.py seq`.

The scripts need these settings of the fake provider. Recreate the `fake` and `client` services after a change.

| Script | Settings |
| --- | --- |
| `budget.py seq` | `FAKE_IN_TOK=1000` |
| `budget.py burst`, `clients.py` | `FAKE_IN_TOK=10` |
| `latency.py` | `FAKE_DELAY_MS=0 FAKE_IN_TOK=10` |
| `loadtest.py` | `FAKE_DELAY_MS=1000 FAKE_IN_TOK=200` |

To run question 4 against the real hosts, recreate `litellm` with
`LITELLM_ENV=./litellm-real.env LITELLM_CONFIG=./config-real.yaml LITELLM_KEYS=./litellm-real-dummy-keys.env`.
Then run `docker compose exec client python /exp/egress.py`.

Put real keys of the providers only in `.env.real`, never in a tracked file. Git ignores
`.env.real`. To use it, set `LITELLM_KEYS=./.env.real` instead of the dummy keys.

To record the outbound connections, start the capture as soon as `litellm` starts. The capture
misses what LiteLLM does before the capture starts.

`docker run -d --name litellm-exp-tcpdump --net container:litellm-exp-litellm-1 nicolaka/netshoot:v0.14@sha256:7f08c4aff13ff61a35d30e30c5c1ea8396eac6ab4ce19fd02d5a4b3b5d0d09a2 tcpdump -i any -nn -l 'tcp[tcpflags] & tcp-syn != 0 and tcp[tcpflags] & tcp-ack == 0'`

Read the capture with `docker logs litellm-exp-tcpdump`. Remove it with
`docker rm -f litellm-exp-tcpdump`.

To run the load test at 1 vCPU and 2 GiB:

1. `FAKE_DELAY_MS=1000 FAKE_IN_TOK=200 LITELLM_ENV=./litellm-load.env docker compose -f compose.yaml -f compose.load.yaml up -d --wait postgres squid fake client litellm`
2. `docker compose exec client python /exp/loadtest.py plain 10,50,100,200,400 30`
3. `docker compose exec client python /exp/loadtest.py stream 10,50,100,150 30`
4. `docker compose exec client python /exp/loadtest.py messages-stream 50,100 30`

| File | Use |
| --- | --- |
| `compose.yaml` | The services and the two networks |
| `config.yaml`, `litellm.env` | LiteLLM in front of the fake provider |
| `config-real.yaml`, `litellm-real.env` | LiteLLM in front of the real hosts (question 4) |
| `litellm-real-dummy-keys.env` | Keys that are not valid, for question 4 |
| `litellm-no-keys.env` | The default of `LITELLM_KEYS`: no keys |
| `compose.load.yaml`, `litellm-load.env` | The limits of 1 vCPU and 2 GiB, for the load test |
| `fake_provider.py` | The fake provider |
| `budget.py` | Question 1 |
| `clients.py` | Questions 2 and 3 |
| `egress.py` | Question 4 |
| `latency.py`, `loadtest.py` | The latency and the load test |
| `squid.conf` | The allow-list of the egress proxy |

## Next steps

- Repeat questions 1 to 3 with real keys of the providers. Use `config-real.yaml`, `litellm-real.env`
  and `LITELLM_KEYS=./.env.real`.
- Run LiteLLM in a database of its own, in a PostgreSQL instance that already exists. Limit its
  role as "What is next" says.
- Write the decision record about the model gateway with the `ehos-dev:write-adr` skill.
- Read the [mail agreement](../../docs/architecture/glossary.md) in the glossary: the model agreement
  follows its pattern.
