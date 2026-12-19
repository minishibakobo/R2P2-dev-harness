# Gowin EDA (Linux x86_64) を走らせる土台。Gowin そのものは入れない (volume gowin の /opt/gowin に入れる)。
# Mac:   container build --arch amd64 -t r2p2-gowin tools/chromatic/container   (Rosetta 2 で走る)
# Linux: docker build --platform linux/amd64 -t r2p2-gowin tools/chromatic/container
# rake chromatic:image が OS に合わせて呼ぶ。
FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      locales ca-certificates libglib2.0-0 libfontconfig1 libfreetype6 libx11-6 libx11-xcb1 libxext6 \
      libxrender1 libxi6 libsm6 libice6 libdbus-1-3 libgl1 libxkbcommon0 libxkbcommon-x11-0 libnss3 \
      libtinfo5 libncurses5 libasound2 libxcomposite1 libxdamage1 libxrandr2 libxtst6 \
    && locale-gen en_US.UTF-8 && rm -rf /var/lib/apt/lists/*
ENV LANG=en_US.UTF-8 QT_QPA_PLATFORM=offscreen
COPY gowin-run /usr/local/bin/gowin-run
