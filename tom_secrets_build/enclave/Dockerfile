# The enclave image of a server whose keys live in a Nitro enclave
# (security.md, Measured key release): the secrets service compiled with
# `dart build cli`, started in its enclave mode. tom_secrets_build's
# :enclave stage builds it from the checked-out tom_secrets_service and
# turns it into an EIF with nitro-cli.
#
# Reproducible: the base images are pinned by digest, the service is
# built from its pubspec.lock, and every file of /app carries the time 0,
# so a rebuild of the same source has the same PCR0 to PCR2.
#
#   docker build --no-cache -f enclave/Dockerfile -t tom-secrets-enclave <context>
#
# Nothing secret is in the image: the enclave takes its state through
# KMS's attested release at its start.

FROM dart@sha256:c2fab5fa611722bc911f4efb2f9d10d2460cd9ce78c47d3a84039833ddd258ef AS build
# tom_pqc's build hook compiles its vendored C code.
RUN apt-get update \
 && apt-get install -y --no-install-recommends clang \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src/tom_secrets_service
COPY tom_secrets_service/pubspec.yaml tom_secrets_service/pubspec.lock ./
RUN dart pub get --enforce-lockfile
COPY tom_secrets_service/ ./
RUN dart build cli -t bin/tom_secrets_service.dart -o /out/service
# Under a root of its own, copied as a whole: /app itself carries the time
# 0 too (a COPY into /app would make the folder at the time of the build).
RUN mkdir -p /root-fs/app/bin /root-fs/app/lib \
 && cp -a /out/service/bundle/bin/. /root-fs/app/bin/ \
 && if [ -d /out/service/bundle/lib ]; then cp -a /out/service/bundle/lib/. /root-fs/app/lib/; fi \
 && find /root-fs/app -exec touch -h -d @0 {} +

FROM debian@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c
COPY --from=build /root-fs/ /
ENV TSM_ENCLAVE_SCRATCH=/tmp/tsm-enclave \
    TSM_ENCLAVE_CHANNEL=vsock:3:5005 \
    HOME=/tmp
ENTRYPOINT ["/app/bin/tom_secrets_service", "--enclave"]
