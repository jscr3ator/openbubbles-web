FROM ubuntu:24.04 AS build
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip && rm -rf /var/lib/apt/lists/*
WORKDIR /build
COPY build.sh pubspec.yaml pubspec.lock ./
COPY host/ host/
COPY server/ server/
RUN bash build.sh

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl libsqlite3-0 libheif-examples libheif-plugin-libde265 ffmpeg && \
    rm -rf /var/lib/apt/lists/* && \
    (command -v heif-dec || ln -s "$(command -v heif-convert)" /usr/local/bin/heif-dec) && \
    install -d -m 700 -o 1000 -g 1000 /data
# Dart opens the unversioned name. Ubuntu's runtime package ships only .so.0.
RUN cd /usr/lib/x86_64-linux-gnu && test -f libsqlite3.so.0 && ln -s libsqlite3.so.0 libsqlite3.so
WORKDIR /app
COPY --from=build --chown=1000:1000 /build/.runtime/obweb /build/.runtime/librust_lib_bluebubbles.so /build/.runtime/OPENBUBBLES-LICENSE .runtime/
COPY --chown=1000:1000 web/ web/
ENV OBWEB_STATE=/data
USER 1000:1000
HEALTHCHECK --interval=10s --start-period=30s --timeout=3s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8741/ -o /dev/null || exit 1
ENTRYPOINT ["/bin/sh", "-c", "umask 077 && exec /app/.runtime/obweb --container"]
