FROM --platform=linux/amd64 debian:bookworm-slim
RUN dpkg --add-architecture i386 && apt-get update && apt-get install -y --no-install-recommends g++-mingw-w64-x86-64 wine wine64 xvfb xclip xauth ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /tmp
