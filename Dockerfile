# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# The deploy runner: a GitHub Actions runner that executes exactly one job and
# exits. Everything in it is copied from an image pinned by digest; nothing is
# downloaded by URL, so there are no checksums to keep by hand and Renovate can
# propose every update.

FROM ghcr.io/actions/actions-runner:2.338.2@sha256:6d0b2d80d80f143f77dcb676e50920100bbb547e39e883454d57f45ab8c31300 AS runner
FROM ghcr.io/astral-sh/uv:0.13.13@sha256:b22461f453ec935bce4a4c3f81f6a0b108868936a28d19ba268187a561bb27af AS uv
FROM ghcr.io/sigstore/cosign/cosign:v3.1.6@sha256:7d08ec40d6f6fd9ced81a498c367ee6d4dd90d73218f58a791f78661bdbef769 AS cosign

FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS assemble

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

FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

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
