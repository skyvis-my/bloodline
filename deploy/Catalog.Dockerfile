FROM ubuntu:24.04 AS toolchain
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl clang git binutils
RUN set -eu; case "$TARGETARCH" in \
    amd64) arch=x86_64; digest=0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84 ;; \
    arm64) arch=arm64; digest=68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249 ;; \
    *) exit 1 ;; esac; \
    curl -fsSL "https://github.com/anomalyco/blood/releases/download/v0.0.25/blood-0.0.25-linux-$arch.tar.gz" -o /tmp/tool.tar.gz; \
    echo "$digest  /tmp/tool.tar.gz" | sha256sum -c -; mkdir /tool; tar xzf /tmp/tool.tar.gz -C /tool
FROM toolchain AS probe-build
WORKDIR /probe-src
COPY tools/qualify_http.blood ./qualify_http.blood
RUN printf 'Package { name: "qualifier", entry: "qualifier.main" }\n' > package.blood \
    && { printf 'namespace qualifier\n'; cat qualify_http.blood; } > main.blood \
    && rm qualify_http.blood \
    && /tool/blood build --release qualifier.main -o /probe && strip --strip-unneeded /probe

FROM gcr.io/distroless/base-nossl-debian13:nonroot@sha256:a6d287ece9070d33e24682f426e24c95f3ee30ca5a5ffc0826d6be87aba0441b AS probe
COPY --from=probe-build --chmod=0555 /probe /probe
USER 65532:65532
ENTRYPOINT ["/probe", "limits"]

FROM toolchain AS build
WORKDIR /src
COPY workspace.blood package.lock ./
COPY bloodline/package.blood bloodline/
COPY sample/package.blood sample/
COPY plain/package.blood plain/
RUN /tool/blood pkg fetch
COPY bloodline/ bloodline/
COPY sample/ sample/
COPY plain/ plain/
RUN /tool/blood build --release sample.catalog.main -o /catalog && strip --strip-unneeded /catalog

FROM gcr.io/distroless/base-nossl-debian13:nonroot@sha256:a6d287ece9070d33e24682f426e24c95f3ee30ca5a5ffc0826d6be87aba0441b
COPY --from=build --chmod=0555 /catalog /catalog
USER 65532:65532
ENTRYPOINT ["/catalog"]
