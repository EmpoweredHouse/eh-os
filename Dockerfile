# This file is based on these images:
#
#   - https://hub.docker.com/r/hexpm/elixir/tags - for the builder image
#     E.g.: docker.io/hexpm/elixir:1.20.4-erlang-28.5.0.7-debian-trixie-20260918-slim
#   - https://hub.docker.com/_/debian/tags?name=trixie-20260918-slim - for the runner image
#     E.g.: docker.io/debian:trixie-20260918-slim
#
# Find builder and runner images on Docker Hub or on Hex's Build Server (Bob).
# We recommend using Bob's Web UI to find recent tags:
#
#   - https://bob.hex.pm/docker?repo=hexpm/elixir&os=debian&sort=elixir_version,erlang_version,os_version
#
# We suggest using the same Debian version for both the builder and runner images.
#
# We suggest Debian/Ubuntu instead of Alpine to avoid production compatibility issues
# (such as DNS resolution failures, and dynamically linked NIFs/precompiled binaries).
#
# For finding packages in Debian, search on https://packages.debian.org/.

ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=28.5.0.7
ARG DEBIAN_VERSION=trixie-20260918-slim

# Base images are pinned by digest as well as tag, so a rebuilt tag cannot change what the image
# starts from; Renovate proposes updates. The final stage then takes Debian's security fixes, so
# the image's packages also depend on when it is built. Versions match .tool-versions.
ARG BUILDER_IMAGE="docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}@sha256:054db070dfce54b30e6c97f8cf2a44b4885865d1129bfce9984d20c1dcfa6b4b"
ARG RUNNER_IMAGE="docker.io/debian:${DEBIAN_VERSION}@sha256:a99cfc517144bc59b1978475ec53b46ecabec7e43635402ee5b77cc54cd1b20a"

FROM ${BUILDER_IMAGE} AS builder

# install build dependencies
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential git curl ca-certificates \
  && rm -rf /var/lib/apt/lists/*

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force \
  && mix local.rebar --force

# set build ENV
ENV MIX_ENV="prod"

# install mix dependencies
COPY mix.exs mix.lock ./
# ehos_design (D-72) is read from ehos-tools, and eh_os_contract_graph (D-123) from eh-os-contract,
# which are private, with a GitHub token that reads both, passed as the build secret
# `github_token`, as ehos_app's Dockerfile reads it. It reaches this step alone and no
# layer of the image, and mix.lock keeps the plain URL:
#
#     docker build --secret id=github_token,env=GITHUB_TOKEN .
RUN --mount=type=secret,id=github_token,required=true \
  GIT_CONFIG_COUNT=2 \
  GIT_CONFIG_KEY_0="url.https://x-access-token:$(cat /run/secrets/github_token)@github.com/EmpoweredHouse/ehos-tools.insteadOf" \
  GIT_CONFIG_VALUE_0="https://github.com/EmpoweredHouse/ehos-tools" \
  GIT_CONFIG_KEY_1="url.https://x-access-token:$(cat /run/secrets/github_token)@github.com/EmpoweredHouse/eh-os-contract.insteadOf" \
  GIT_CONFIG_VALUE_1="https://github.com/EmpoweredHouse/eh-os-contract" \
  mix deps.get --only $MIX_ENV
RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY config/config.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

# #973: the tailwind package downloads its executable with Erlang's :httpc, whose 10 KiB limit on a
# response's headers GitHub's release redirect passes since 23 October 2026, so every build that did
# not have this layer cached failed. curl fetches it instead, for the architecture being built,
# checked against the release's own sha256sums.txt, into the path the package looks in; its
# `tailwind.install --if-missing` then finds it and downloads nothing. The version, the target and
# the path are the package's own. sha256sum fails on an empty check file, so a missing line refuses
# the build rather than passing it.
RUN version="$(mix run --no-start --no-compile -e 'IO.write(Tailwind.configured_version())')" \
  && target="$(mix run --no-start --no-compile -e 'IO.write(Tailwind.configured_target())')" \
  && bin="$(mix run --no-start --no-compile -e 'IO.write(Tailwind.bin_path())')" \
  && base="https://github.com/tailwindlabs/tailwindcss/releases/download/v${version}" \
  && mkdir -p "$(dirname "$bin")" \
  && curl -fsSL --retry 3 --retry-all-errors -o "$bin" "$base/tailwindcss-$target" \
  && curl -fsSL --retry 3 --retry-all-errors -o /tmp/tailwind.sums "$base/sha256sums.txt" \
  && sed -n "s# ./tailwindcss-$target\$# $bin#p" /tmp/tailwind.sums > /tmp/tailwind.check \
  && sha256sum -c /tmp/tailwind.check \
  && rm /tmp/tailwind.sums /tmp/tailwind.check \
  && chmod +x "$bin"

RUN mix assets.setup

COPY priv priv

COPY lib lib

# Compile the release
# Warnings fail the build: this is the only place the prod configuration is compiled.
RUN mix compile --warnings-as-errors

COPY assets assets

# compile assets
RUN mix assets.deploy

# Changes to config/runtime.exs don't require recompiling the code
COPY config/runtime.exs config/

COPY rel rel
RUN mix release

# D-135: Squid built with OpenSSL, from Debian's package, for the final stage to take only the binary
# and data it runs with. APT_REFRESH, as below, makes each CI run take Debian's latest build of it.
FROM ${RUNNER_IMAGE} AS squid
ARG APT_REFRESH=""
# Each package's dpkg record, for the final stage's /var/lib/dpkg/status.d, where a scanner finds
# packages whose files were copied in rather than installed: so CI's scan sees Squid's version.
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends squid-openssl \
  && rm -rf /var/lib/apt/lists/* \
  && mkdir /squid-status \
  && for package in squid-openssl squid-common squid-langpack; do \
    dpkg-query --status "$package" > "/squid-status/$package"; \
  done

# start a new build stage so that the final image will only contain
# the compiled release and other runtime necessities
FROM ${RUNNER_IMAGE} AS final

# Debian publishes security fixes between its image releases, and CI's scan fails on any it has a
# fix for, so the upgrade takes them at build time. A layer cache would keep the first upgrade it
# saw: CI sets APT_REFRESH to its run, so each run upgrades once, and the image it pushes is the one
# it scanned. A local build without it upgrades when its cache has no such layer.
ARG APT_REFRESH=""
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
  && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates \
  && rm -rf /var/lib/apt/lists/*

# D-26, D-135: the image's third role, the egress proxy, is Squid built with OpenSSL, which can read
# the server name in a tunnel's TLS client hello; the GnuTLS build cannot (#692). Debian's package
# depends on systemd, cron, logrotate and Perl, which a proxy started by its own command never runs,
# so the stage above installs it and this one takes its binary and data, and from apt the libraries
# the binary links against, which the upgrade above keeps current. It is a role of its own, started
# by the chart's or the operator's command, never by the governance plane or the operator.
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    libecap3 libgssapi-krb5-2 libltdl7 libnetfilter-conntrack3 \
  && rm -rf /var/lib/apt/lists/*
COPY --from=squid /usr/sbin/squid-openssl /usr/sbin/squid
COPY --from=squid /usr/lib/squid/unlinkd /usr/lib/squid/unlinkd
COPY --from=squid /usr/share/squid /usr/share/squid
COPY --from=squid /usr/share/squid-langpack /usr/share/squid-langpack
COPY --from=squid /etc/squid/errorpage.css /etc/squid/errorpage.css
# What Squid is, for CI's scan (Trivy reads status.d), and its licence, GPL-2, beside it.
COPY --from=squid /squid-status/ /var/lib/dpkg/status.d/
COPY --from=squid /usr/share/doc/squid-openssl/copyright /usr/share/doc/squid-openssl/copyright
COPY --from=squid /usr/share/doc/squid-common/copyright /usr/share/doc/squid-common/copyright
COPY --from=squid /usr/share/doc/squid-langpack/copyright /usr/share/doc/squid-langpack/copyright

# Set the locale
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
  && locale-gen

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

WORKDIR "/app"

# set runner ENV
ENV MIX_ENV="prod"

# Only copy the final release from the build stage. It stays owned by root, so the user that runs
# it can read its code but not change it; the release writes only under /tmp (rel/env.sh.eex).
COPY --from=builder /app/_build/${MIX_ENV}/rel/ehos ./

# D-123: the console's bundle carries eh_os_contract_graph's script, which carries dagre, d3-zoom and
# the d3 modules it imports; their licences ask that their notices travel with the code (#691).
COPY --from=builder \
  /app/deps/eh_os_contract_graph/packages/eh_os_contract_graph/NOTICE \
  /app/deps/eh_os_contract_graph/packages/eh_os_contract_graph/LICENSE \
  ./licenses/eh_os_contract_graph/

# D-91: the commit this image is built from, which EHOS says it runs (`Ehos.Version.commit/0`).
# After the release, so a new commit changes no layer before it.
ARG EHOS_COMMIT=""
ENV EHOS_COMMIT="${EHOS_COMMIT}"

# A numeric user (nobody), so Kubernetes can verify runAsNonRoot.
USER 65534:65534

# If using an environment that doesn't automatically reap zombie processes, it is
# advised to add an init process such as tini via `apt-get install`
# above and adding an entrypoint. See https://github.com/krallin/tini for details
# ENTRYPOINT ["/tini", "--"]

CMD ["/app/bin/server"]
