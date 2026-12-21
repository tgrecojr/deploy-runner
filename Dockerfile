# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# The deploy runner: a GitHub Actions runner that executes exactly one job and
# exits. Everything in it is copied from an image pinned by digest; nothing is
# downloaded by URL, so there are no checksums to keep by hand and Renovate can
# propose every update.

FROM ghcr.io/actions/actions-runner:2.339.1@sha256:c42d2486c3e48af611257202bf1616cceaa916d5b56d5a1c84a5a138d206e84f AS runner
FROM ghcr.io/astral-sh/uv:0.14.0@sha256:63f073253f2826c7776cfd6072c08003422c4ada0ed87c7edc734ad2358f2c7f AS uv
FROM ghcr.io/sigstore/cosign/cosign:v3.1.7@sha256:14c59b6bf8c81a92558aef3628978860e0ca4997797cff8d1bb363d61266134d AS cosign

FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS assemble

# The runner as GitHub ships it. The root file system is read-only at run time,
# so everything the runner writes next to itself becomes a link into the tmpfs
# the container is given.
COPY --from=runner /home/runner /opt/actions-runner
WORKDIR /opt/actions-runner
RUN set -eux; \
    for name in _diag _work .runner .credentials .credentials_rsaparams; do \
      rm -rf "./$name"; \
      ln -s "/home/runner/state/$name" "./$name"; \
    done

COPY --from=uv /uv /uvx /usr/local/bin/
# The interpreter greco-home-builder asks for, so a job does not download one.
ENV UV_PYTHON_INSTALL_DIR=/opt/python
RUN uv python install 3.15

FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

# git, the SSH client and curl are what the deploy job uses; the libraries are
# what the runner (.NET) needs.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      ca-certificates curl git openssh-client \
      libicu76 libssl3t64 libkrb5-3 zlib1g liblttng-ust1t64; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --gid 1000 runner; \
    useradd --uid 1000 --gid 1000 --home-dir /home/runner --no-create-home --shell /usr/sbin/nologin runner; \
    mkdir -p /home/runner /credentials; \
    chown 1000:1000 /home/runner

# All root-owned: the runner user can execute these and change none of them.
COPY --from=assemble /opt/actions-runner /opt/actions-runner
COPY --from=assemble /opt/python /opt/python
COPY --from=uv /uv /uvx /usr/local/bin/
COPY --from=cosign /ko-app/cosign /usr/local/bin/cosign
COPY --chmod=0555 src/entrypoint.sh src/register.sh /opt/
COPY --chmod=0555 src/hooks/job-started.sh src/hooks/job-completed.sh /opt/hooks/

ENV HOME=/home/runner \
    UV_PYTHON_INSTALL_DIR=/opt/python \
    UV_PYTHON_DOWNLOADS=never

USER 1000:1000
WORKDIR /home/runner

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD ["/bin/sh", "-c", "kill -0 \"$(cat /home/runner/listener.pid)\""]

ENTRYPOINT ["/opt/entrypoint.sh"]
