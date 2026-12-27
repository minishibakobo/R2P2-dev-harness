FROM ruby:4.1.0-slim-bookworm
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl git xz-utils python3-pip python3-venv libpixman-1-0 libsdl2-2.0-0 libslirp0 \
    && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8 PIP_BREAK_SYSTEM_PACKAGES=1
