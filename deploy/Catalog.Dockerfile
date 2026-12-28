FROM ubuntu:24.04 AS build
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl clang
RUN set -eu; case "$TARGETARCH" in \
    amd64) arch=x86_64; digest=0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84 ;; \
    arm64) arch=arm64; digest=68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249 ;; \
    *) exit 1 ;; esac; \
    curl -fsSL "https://github.com/anomalyco/blood/releases/download/v0.0.25/blood-0.0.25-linux-$arch.tar.gz" -o /tmp/tool.tar.gz; \
    echo "$digest  /tmp/tool.tar.gz" | sha256sum -c -; mkdir /tool; tar xzf /tmp/tool.tar.gz -C /tool
RUN apt-get install -y --no-install-recommends git
WORKDIR /src
COPY workspace.blood package.lock ./
COPY bloodline/ bloodline/
COPY sample/ sample/
COPY plain/ plain/
RUN /tool/blood pkg fetch && /tool/blood build --release sample.catalog.main -o /catalog

FROM ubuntu:24.04
COPY --from=build /catalog /catalog
USER 65532:65532
ENTRYPOINT ["/catalog"]
