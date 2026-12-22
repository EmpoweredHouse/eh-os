# The closing test's application, built as EHOS's image is (the repository's Dockerfile): the same
# base images, pinned by the same digests, and a release that runs as nobody from a read-only root.

ARG ELIXIR_VERSION=1.20.5
ARG OTP_VERSION=28.5.0.11
ARG DEBIAN_VERSION=trixie-20261218-slim

ARG BUILDER_IMAGE="docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}@sha256:93c8c060022d62216a6b3956b959b8b5db5604d85716c45df7db1f373a9b2289"
ARG RUNNER_IMAGE="docker.io/debian:${DEBIAN_VERSION}@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979"

FROM ${BUILDER_IMAGE} AS builder

# git lets Mix fetch ehos_contract at the commit mix.lock pins.
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential git \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mix local.hex --force \
  && mix local.rebar --force

ENV MIX_ENV="prod"

COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV --check-locked
RUN mkdir config
COPY config/config.exs config/
RUN mix deps.compile

COPY priv priv
COPY lib lib
RUN mix compile --warnings-as-errors

COPY config/runtime.exs config/
COPY rel rel
RUN mix release

FROM ${RUNNER_IMAGE} AS final

# Debian's security fixes, taken at build time as EHOS's image takes them.
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
  && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates \
  && rm -rf /var/lib/apt/lists/*

RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
  && locale-gen

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

WORKDIR "/app"

ENV MIX_ENV="prod"

COPY --from=builder /app/_build/${MIX_ENV}/rel/ledger ./

# A numeric user (nobody), so Kubernetes can verify runAsNonRoot.
USER 65534:65534

CMD ["/app/bin/ledger", "start"]
