# syntax=docker/dockerfile:1

FROM debian:13-slim

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# -------------------------------------------------------------------
# 1. Update + upgrade Debian, install SSH server, Python, basic tools
# -------------------------------------------------------------------
RUN apt-get update \
 && apt-get full-upgrade -y \
 && apt-get install -y --no-install-recommends \
      openssh-server \
      curl \
      ca-certificates \
      gnupg \
      jq \
      iproute2 \
      procps \
      less \
      nano \
      git \
      python3 \
      python3-pip \
      python3-venv \
      python-is-python3 \
 && rm -rf /var/lib/apt/lists/*

# -------------------------------------------------------------------
# 2. Node.js 24 LTS + npm (NodeSource bundles npm in nodejs package)
# -------------------------------------------------------------------
RUN curl -fsSL https://deb.nodesource.com/setup_24.x -o /tmp/nodesource_setup.sh \
 && bash /tmp/nodesource_setup.sh \
 && apt-get install -y --no-install-recommends nodejs \
 && rm -rf /var/lib/apt/lists/* /tmp/nodesource_setup.sh \
 && node --version \
 && npm --version

# -------------------------------------------------------------------
# 3. Tailscale (official Debian repository)
# -------------------------------------------------------------------
RUN curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg \
      -o /usr/share/keyrings/tailscale-archive-keyring.gpg \
 && curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.tailscale-keyring.list \
      -o /etc/apt/sources.list.d/tailscale.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends tailscale \
 && rm -rf /var/lib/apt/lists/*

# -------------------------------------------------------------------
# 4. Entrypoint
# -------------------------------------------------------------------
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh \
 && mkdir -p /var/lib/tailscale /var/run/tailscale /run/sshd

EXPOSE 22

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
