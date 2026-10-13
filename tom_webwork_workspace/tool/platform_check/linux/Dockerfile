# The Linux half of the Workspace browser's platform check: Flutter on Linux,
# the desktop toolchain the app's runner and plugins build with, an X server to
# run it in, and xdotool to answer the GTK folder picker.
# Debian testing: the app's Linux build needs WPE WebKit 2.50 or later for
# flutter_inappwebview_linux (`webkit_web_view_get_theme_color`), which no
# stable Debian ships yet, and a clang newer than bookworm's 14.
FROM debian:forky
ARG FLUTTER_VERSION
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip xz-utils zip \
      clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
      libsecret-1-dev libjsoncpp-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev \
      xvfb xauth xdotool libglib2.0-bin dbus-x11 \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "$FLUTTER_VERSION" \
      https://github.com/flutter/flutter.git /opt/flutter
ENV PATH=/opt/flutter/bin:$PATH
RUN git config --global --add safe.directory /opt/flutter \
    && flutter config --no-analytics --enable-linux-desktop >/dev/null \
    && flutter precache --linux
# flutter_inappwebview_linux renders through WPE WebKit.
RUN apt-get update && apt-get install -y --no-install-recommends \
      libwpewebkit-2.0-dev libwpebackend-fdo-1.0-dev libwpe-1.0-dev libepoxy-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /work
