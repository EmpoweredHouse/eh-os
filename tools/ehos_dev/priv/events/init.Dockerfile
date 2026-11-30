# syntax=docker/dockerfile:1
# Makes one application with `ehosctl init`, for eh-os's closing test of events between
# applications (Ehos.Dev.EventsApps, #2016). `ehosctl init` resolves the newest Phoenix project and
# its dependencies from Hex, with no lock, and runs their code: here, inside the build, which
# reaches neither the machine that runs it nor its tokens. The project leaves it as files, through
# `--output type=local`, without its dependencies and build.

FROM docker.io/hexpm/elixir:1.20.4-erlang-28.5.0.7-debian-trixie-20261005-slim@sha256:4211b6eb689221e737e4065769b1e43dde01c80ad29ac29beedac4b4f3782c7a AS made

RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential ca-certificates curl git \
  && rm -rf /var/lib/apt/lists/*

# mise, which `ehosctl init` installs the project's toolchain with, checked against the SHA-256 of
# its release's binary, as CI's mise-action pins it.
ARG TARGETARCH
ARG MISE_VERSION=2026.9.12
RUN case "$TARGETARCH" in \
      amd64) asset=x64; sum=e79ae57945034903aee8aa2ea66b4c7ca9cd4f4edd5a8a78a589cbae6d0f428a ;; \
      arm64) asset=arm64; sum=f344c6961190ed2f68e595ed7cb4f03c36c17812bd608886bec799a3082180ff ;; \
      *) echo "no mise for $TARGETARCH" >&2; exit 1 ;; \
    esac \
  && curl -fsSL --retry 3 --retry-all-errors -o /usr/local/bin/mise \
    "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/mise-v${MISE_VERSION}-linux-${asset}" \
  && echo "${sum}  /usr/local/bin/mise" | sha256sum -c - \
  && chmod +x /usr/local/bin/mise

# The image's Erlang and Elixir, linked into mise under the versions the template pins, which are
# eh-os's: `ehosctl init` then installs nothing. A template that parts from them gets its own.
ARG ERLANG
ARG ELIXIR
ENV MISE_YES=1 MISE_TRUSTED_CONFIG_PATHS=/work
RUN mise link "erlang@${ERLANG}" /usr/local/lib/erlang \
  && mise link "elixir@${ELIXIR}" /usr/local \
  && git config --global user.name "eh-os closing test" \
  && git config --global user.email "events@ehos.test" \
  && git config --global init.defaultBranch main

# The release eh-os pins, checked against its SHA-256 by Ehos.Dev.Ehosctl before it is given here.
COPY ehosctl /usr/local/bin/ehosctl

ARG OTP
WORKDIR /work
RUN EHOSCTL_NO_UPDATE_NOTICE=1 ehosctl init "${OTP}" \
  && rm -rf "/work/${OTP}/deps" "/work/${OTP}/_build"

FROM scratch
ARG OTP
COPY --from=made /work/${OTP} /
