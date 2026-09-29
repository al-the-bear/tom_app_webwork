FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends g++ pkg-config libgtk-3-dev xvfb xclip xauth && rm -rf /var/lib/apt/lists/*
WORKDIR /tmp
