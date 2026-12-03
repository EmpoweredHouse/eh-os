# Writes the manifest of an application `init.Dockerfile` made and Ehos.Dev.EventsApps changed,
# with `mix ehos_contract.manifest`, and its assistant document (D-214), with
# `mix ehos_contract.assistant`, which compile the project and its dependencies: here, inside the
# build, for the reason init.Dockerfile gives. The two leave it through `--output type=local`.

FROM docker.io/hexpm/elixir:1.20.4-erlang-28.5.0.7-debian-trixie-20261005-slim@sha256:4211b6eb689221e737e4065769b1e43dde01c80ad29ac29beedac4b4f3782c7a AS manifest

RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential ca-certificates git \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY . .
RUN mix local.hex --force \
  && mix local.rebar --force \
  && mix deps.get \
  && mkdir /out \
  && mix ehos_contract.manifest --output /out/ehos.manifest.json \
  && mix ehos_contract.assistant --output /out/ehos.assistant.json

FROM scratch
COPY --from=manifest /out/ /
