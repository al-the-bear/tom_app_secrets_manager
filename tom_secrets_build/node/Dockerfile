# The node service's image, ghcr.io/al-the-bear/tom-secrets-node (K-A,
# protocol.md 6.29): the secrets service and tsm, compiled with
# `dart build cli`, on Debian slim (the entrypoint and the chart's probes
# are shell; the executables and tom_pqc's native library need the C
# library). The chart's DaemonSet runs it as root with the host's PID
# namespace.
#
# The context is a folder holding tom_secrets_service/ with its path
# dependencies tom_secrets_core/ and tom_secrets_age/, tsm/ and node/ (the
# packages' tracked files; tom_secrets_build's :node-image stage assembles
# it), so the image is built from the checked-out source
# and its pubspec.lock:
#
#   docker buildx build --platform linux/amd64 -f node/Dockerfile \
#     -t tom-secrets-node:<version> <context>
#
# Nothing secret is in the image: the enrollment bundle and the token come
# from the pod (TSM_ENROLL_BUNDLE_FILE, the projected token), the state
# lives on the node (TSM_STATE_DIR).

FROM dart:3.14 AS build
# tom_pqc's build hook compiles its vendored C code.
RUN apt-get update \
 && apt-get install -y --no-install-recommends clang \
 && rm -rf /var/lib/apt/lists/*
COPY tom_secrets_age/ /src/tom_secrets_age/
COPY tom_secrets_core/ /src/tom_secrets_core/
WORKDIR /src/tom_secrets_service
COPY tom_secrets_service/pubspec.yaml tom_secrets_service/pubspec.lock ./
RUN dart pub get --enforce-lockfile
COPY tom_secrets_service/ ./
RUN dart build cli -t bin/tom_secrets_service.dart -o /out/service
WORKDIR /src/tsm
COPY tsm/pubspec.yaml tsm/pubspec.lock ./
RUN dart pub get --enforce-lockfile
COPY tsm/ ./
RUN dart build cli -t bin/tsm.dart -o /out/tsm
# One folder: tsm finds the service beside itself, and the service admits
# the tsm beside it as its admin.
RUN mkdir -p /app/bin /app/lib \
 && cp -a /out/service/bundle/bin/. /out/tsm/bundle/bin/. /app/bin/ \
 && if [ -d /out/service/bundle/lib ]; then cp -a /out/service/bundle/lib/. /app/lib/; fi \
 && if [ -d /out/tsm/bundle/lib ]; then cp -a /out/tsm/bundle/lib/. /app/lib/; fi
COPY node/entrypoint.sh /app/entrypoint.sh
RUN chmod 0755 /app/entrypoint.sh

FROM debian:bookworm-slim
COPY --from=build /app /app
RUN ln -s /app/bin/tsm /usr/local/bin/tsm
# The read-only root file system: all state below TSM_STATE_DIR (the data
# directory, and tsm's pins in its config/, so a restarted pod still knows
# its service's identity key) on the node's volume, the runtime folder and
# HOME in memory (protocol.md 6.31).
ENV TSM_SERVICE=/app/bin/tom_secrets_service \
    TSM_STATE_DIR=/var/lib/tsm \
    TSM_RUNTIME_DIR=/run/tsm-service \
    HOME=/tmp
ENTRYPOINT ["/app/entrypoint.sh"]
