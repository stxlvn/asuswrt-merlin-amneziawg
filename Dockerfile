# syntax=docker/dockerfile:1
# =============================================================
# Builds every router binary for AmneziaWG on Asuswrt-Merlin:
#   amneziawg-go  (userspace daemon, pure Go)   -> aarch64, armv7 (GOARM=7), armv5 (GOARM=5)
#   awg           (amneziawg-tools CLI, C)      -> aarch64, arm (static musl, soft-float)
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
ARG ALPINE_VERSION=3.20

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

FROM --platform=linux/amd64 alpine:${ALPINE_VERSION} AS awg-build
ARG AWG_TOOLS_REF=v3.1.20260812
ARG AWG_TOOLS_COMMIT=ee0f0a9aa34ff0a0da4b3433b9512781cfe02843
RUN apk add --no-cache curl git make file
# musl.cc cross toolchains, pinned by the SHA-512 musl.cc publishes
WORKDIR /opt
RUN curl -fsSLO https://musl.cc/aarch64-linux-musl-cross.tgz && \
    curl -fsSLO https://musl.cc/arm-linux-musleabi-cross.tgz && \
    printf '%s  %s\n' \
      8695ff86979cdf30fbbcd33061711f5b1ebc3c48a87822b9ca56cde6d3a22abd4dab30fdcd1789ac27c6febbaeb9e5bde59d79d66552fae53d54cc1377a19272 aarch64-linux-musl-cross.tgz \
      000e9e49a24ad581c2096c52dc28942688c422b8beed8c6b7c46f82029bbebae8e513118a44da36827907e215c6eca543b5d87da762ed6e37ead0a739ef403b7 arm-linux-musleabi-cross.tgz \
      | sha512sum -c - && \
    tar xzf aarch64-linux-musl-cross.tgz && tar xzf arm-linux-musleabi-cross.tgz && rm -f ./*.tgz
WORKDIR /src
RUN git clone --depth 1 --branch "$AWG_TOOLS_REF" https://github.com/amnezia-vpn/amneziawg-tools.git . && \
    test "$(git rev-parse HEAD)" = "$AWG_TOOLS_COMMIT"
RUN mkdir /out && cd src && \
    for t in aarch64:aarch64-linux-musl arm:arm-linux-musleabi; do \
        arch=${t%%:*}; tc=${t#*:}; \
        make clean >/dev/null && \
        make CC=/opt/$tc-cross/bin/$tc-gcc LDFLAGS=-static PLATFORM_CFLAGS= wg && \
        /opt/$tc-cross/bin/$tc-strip -o /out/awg-$arch wg || exit 1; \
    done && \
    file /out/*

FROM scratch AS export
COPY --from=go-build /out/ /
COPY --from=awg-build /out/ /
