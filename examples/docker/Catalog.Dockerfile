FROM ubuntu:24.04 AS toolchain
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl clang git binutils
RUN set -eu; case "$TARGETARCH" in \
    amd64) arch=x86_64; digest=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b ;; \
    arm64) arch=arm64; digest=657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce ;; \
    *) exit 1 ;; esac; \
    curl -fsSL "https://github.com/anomalyco/blood/releases/download/v0.0.28/blood-0.0.28-linux-$arch.tar.gz" -o /tmp/tool.tar.gz; \
    echo "$digest  /tmp/tool.tar.gz" | sha256sum -c -; mkdir /tool; tar xzf /tmp/tool.tar.gz -C /tool
FROM toolchain AS probe-build
WORKDIR /probe-src
COPY tools/qualify_http.blood ./qualify_http.blood
RUN printf 'Package { name: "qualifier", entry: "qualifier.main" }\n' > package.blood \
    && { printf 'namespace qualifier\n'; cat qualify_http.blood; } > main.blood \
    && rm qualify_http.blood \
    && /tool/blood build --release qualifier.main -o /probe && strip --strip-unneeded /probe

FROM cgr.dev/chainguard/glibc-dynamic:latest@sha256:0030f5220c09b0a47231272acc7ecf03420603cba76bc586228e2f15ea064551 AS runtime
ENV LC_ALL=C.UTF-8
USER 65532:65532

FROM runtime AS probe
COPY --from=probe-build --chmod=0555 /probe /probe
ENTRYPOINT ["/probe", "limits"]

FROM toolchain AS build
WORKDIR /src
COPY workspace.blood package.lock ./
COPY bloodline/package.blood bloodline/
COPY bloodline_core/package.blood bloodline_core/
COPY examples/sample/package.blood examples/sample/
COPY examples/plain/package.blood examples/plain/
RUN /tool/blood pkg fetch
COPY bloodline/ bloodline/
COPY bloodline_core/ bloodline_core/
COPY examples/sample/ examples/sample/
COPY examples/plain/ examples/plain/
RUN /tool/blood build --release sample.catalog.main -o /catalog && strip --strip-unneeded /catalog

FROM runtime
COPY --from=build --chmod=0555 /catalog /catalog
COPY --from=probe-build --chmod=0555 /probe /catalog-probe
HEALTHCHECK --interval=30s --timeout=2s --start-period=5s CMD ["/catalog-probe", "ready"]
ENTRYPOINT ["/catalog"]
