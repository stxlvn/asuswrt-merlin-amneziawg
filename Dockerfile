# syntax=docker/dockerfile:1
# =============================================================
# Builds every router binary for AmneziaWG on Asuswrt-Merlin:
#   amneziawg-go  (userspace daemon, pure Go)   -> aarch64, armv7 (GOARM=7), armv5 (GOARM=5)
#   awg           (amneziawg-tools CLI, C)      -> aarch64, arm (static musl, soft-float;
#                 toolchains from github.com/cross-tools/musl-cross)
# No kernel sources, no router toolchain: awg does not need kernel headers,
# and static musl binaries run on every Merlin glibc/uClibc userland.
#
#   DOCKER_BUILDKIT=1 docker build --output type=local,dest=output .
#
# Version pins live here only. Bump AWG_GO_REF/AWG_GO_COMMIT and
# AWG_TOOLS_REF/AWG_TOOLS_COMMIT together: a new awg CLI sending a UAPI key
# an older daemon does not know fails setconf with "invalid UAPI device key".
# =============================================================
ARG GO_VERSION=1.25

FROM --platform=$BUILDPLATFORM golang:${GO_VERSION}-alpine AS go-build
ARG AWG_GO_REF=v3.1.20261116
ARG AWG_GO_COMMIT=08fe3d33bbb116be09a6183d02609311b8b0c9e8
RUN apk add --no-cache git
WORKDIR /src
RUN git clone --depth 1 --branch "$AWG_GO_REF" https://github.com/amnezia-vpn/amneziawg-go.git . && \
    test "$(git rev-parse HEAD)" = "$AWG_GO_COMMIT"
# Bound the buffer pools. Upstream ships 0 ("Disable and allow for infinite
# memory growth"); under sustained load on 32-bit ARM the Go heap then runs
# out of address space and the daemon dies with no kernel trace.
# Ported from advocdiaboly/asuswrt-merlin-amneziawg@ea58f06 (Dmitry Fomin).
RUN sed -i 's/PreallocatedBuffersPerPool = 0 /PreallocatedBuffersPerPool = 1024 /' device/queueconstants_default.go && \
    grep -q 'PreallocatedBuffersPerPool = 1024' device/queueconstants_default.go
RUN go mod download
ENV CGO_ENABLED=0 GOOS=linux GOFLAGS=-trimpath
RUN mkdir /out && \
    GOARCH=arm64          go build -ldflags="-s -w -buildid=" -o /out/amneziawg-go-aarch64 . && \
    GOARCH=arm   GOARM=7  go build -ldflags="-s -w -buildid=" -o /out/amneziawg-go-armv7 . && \
    GOARCH=arm   GOARM=5  go build -ldflags="-s -w -buildid=" -o /out/amneziawg-go-armv5 .

FROM --platform=linux/amd64 ubuntu:24.04 AS awg-build
ARG AWG_TOOLS_REF=v3.1.20260812
ARG AWG_TOOLS_COMMIT=ee0f0a9aa34ff0a0da4b3433b9512781cfe02843
# musl cross toolchains from github.com/cross-tools/musl-cross (GitHub-hosted,
# so CI runners can reach them; musl.cc refuses GitHub Actions), pinned by the
# SHA-256 GitHub publishes for each release asset.
ARG MUSL_CROSS_RELEASE=20261001
ARG MUSL_CROSS_SHA_AARCH64=7bf54ef24ecbca3f418e6b74ddc055e3a23b2cbf31ffc0b9a25775189df344ad
ARG MUSL_CROSS_SHA_ARM=c8df15a93d71a8080c9f5b10a6d63603413a10c873eb9ad0c4bd8599a0516d1c
RUN apt-get update -qq && \
    apt-get install -y -qq --no-install-recommends ca-certificates curl git make xz-utils file && \
    rm -rf /var/lib/apt/lists/*
WORKDIR /opt/x-tools
RUN set -e; \
    base="https://github.com/cross-tools/musl-cross/releases/download/$MUSL_CROSS_RELEASE"; \
    curl -fsSL --retry 3 -o aarch64.tar.xz "$base/aarch64-unknown-linux-musl.tar.xz"; \
    curl -fsSL --retry 3 -o arm.tar.xz "$base/arm-unknown-linux-musleabi.tar.xz"; \
    printf '%s  %s\n' "$MUSL_CROSS_SHA_AARCH64" aarch64.tar.xz "$MUSL_CROSS_SHA_ARM" arm.tar.xz | sha256sum -c -; \
    tar -xJf aarch64.tar.xz; tar -xJf arm.tar.xz; rm -f ./*.tar.xz
WORKDIR /src
RUN git clone --depth 1 --branch "$AWG_TOOLS_REF" https://github.com/amnezia-vpn/amneziawg-tools.git . && \
    test "$(git rev-parse HEAD)" = "$AWG_TOOLS_COMMIT"
# arm-*-musleabi is soft-float: runs on every ARM32 router, FPU or not
RUN set -e; mkdir /out; cd src; \
    for t in aarch64:aarch64-unknown-linux-musl arm:arm-unknown-linux-musleabi; do \
        arch=${t%%:*}; tc=${t#*:}; \
        cc=$(find /opt/x-tools -name "$tc-gcc" \( -type f -o -type l \) | head -n 1); \
        [ -n "$cc" ] || { echo "no $tc-gcc in /opt/x-tools"; exit 1; }; \
        make clean >/dev/null; \
        make CC="$cc" LDFLAGS=-static PLATFORM_CFLAGS= wg; \
        "${cc%-gcc}-strip" -o "/out/awg-$arch" wg; \
    done; \
    file /out/*

FROM scratch AS export
COPY --from=go-build /out/ /
COPY --from=awg-build /out/ /
