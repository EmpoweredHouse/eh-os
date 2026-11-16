# A utility service for EHOS's cluster tests (D-175): Python's standard library and one file, so
# the image holds no Elixir and links no library of EHOS. It runs as nobody, from a read-only root,
# as EHOS runs every workload.
FROM python:3.13-alpine@sha256:9ef1a599f863231c3d91e941389bfdc4a2d6070557243d54df1a4e57015b960e

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY server.py /app/server.py
USER 65534
EXPOSE 8080 8081
ENTRYPOINT ["python3", "/app/server.py"]
