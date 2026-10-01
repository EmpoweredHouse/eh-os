# The closing test's application, built as EHOS's image is (the repository's Dockerfile): the same
# base images, pinned by the same digests, and a release that runs as nobody from a read-only root.

ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=28.5.0.7
ARG DEBIAN_VERSION=trixie-20260918-slim

ARG BUILDER_IMAGE="docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}@sha256:054db070dfce54b30e6c97f8cf2a44b4885865d1129bfce9984d20c1dcfa6b4b"
ARG RUNNER_IMAGE="docker.io/debian:${DEBIAN_VERSION}@sha256:a99cfc517144bc59b1978475ec53b46ecabec7e43635402ee5b77cc54cd1b20a"

FROM ${BUILDER_IMAGE} AS builder

# git lets Mix check the fetched ehos-contract against mix.lock.
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential git \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mix local.hex --force \
  && mix local.rebar --force

ENV MIX_ENV="prod"

# The dependencies come from the build context, fetched on the host at the commits mix.lock
# names: ehos-contract is a private repository this build has no credentials for. With them in
# place `deps.get` fetches nothing; with any other, it fails on GitHub rather than build them.
COPY mix.exs mix.lock ./
COPY deps deps
RUN mix deps.get --only $MIX_ENV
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
