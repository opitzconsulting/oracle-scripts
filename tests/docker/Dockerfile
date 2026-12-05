# Test container for the ocenv test suite (see tests/README.md).
# Build context is the repository root:
#   docker build -f tests/docker/Dockerfile .
# With --build-arg OCENV_TEST_BASH=<x.y.z> (e.g. 3.2.51) ocenv is sourced by
# a Bash of that version built from the GNU sources (with the official patches
# up to patch level z). bats itself always runs in the Bash of the base image.
ARG BASE_IMAGE=oraclelinux:8

## Build stage for the Bash that sources ocenv in the tests. Without
## OCENV_TEST_BASH only the empty target directory is created.
FROM ${BASE_IMAGE} AS test-bash
ARG OCENV_TEST_BASH=""
RUN mkdir -p /opt/ocenv-test-bash/bin \
 && if [ -n "${OCENV_TEST_BASH}" ]; then \
      case "${OCENV_TEST_BASH}" in \
        [0-9]*.[0-9]*.[0-9]*) ;; \
        *) echo "OCENV_TEST_BASH must have the format x.y.z: ${OCENV_TEST_BASH}" >&2; exit 1 ;; \
      esac \
      && BASH_BASE_VERSION="${OCENV_TEST_BASH%.*}" \
      && BASH_PATCH_LEVEL="${OCENV_TEST_BASH##*.}" \
      && BASH_SHORT_VERSION="$(echo "${BASH_BASE_VERSION}" | tr -d .)" \
      && BASH_GNU_URL="https://ftp.gnu.org/gnu/bash" \
      && dnf -y install gcc make patch bison ncurses-devel curl tar gzip \
      && mkdir -p /usr/src/bash \
      && cd /usr/src/bash \
      && curl -fsSL "${BASH_GNU_URL}/bash-${BASH_BASE_VERSION}.tar.gz" \
         | tar -xzf - --strip-components=1 \
      && for PATCH_NUMBER in $(seq -f '%03g' 1 "${BASH_PATCH_LEVEL}"); do \
           curl -fsSL "${BASH_GNU_URL}/bash-${BASH_BASE_VERSION}-patches/bash${BASH_SHORT_VERSION}-${PATCH_NUMBER}" \
           | patch -s -p0 || exit 1; \
         done \
      && ./configure --quiet --without-bash-malloc --with-curses CFLAGS="-O2 -fcommon" \
      && make -s \
      && install -m 755 bash /opt/ocenv-test-bash/bin/bash \
      && /opt/ocenv-test-bash/bin/bash -c 'echo "Built Bash ${BASH_VERSION}"'; \
    fi

FROM ${BASE_IMAGE}
ARG OCENV_TEST_BASH=""

ARG BATS_CORE_VERSION=v1.11.0
ARG BATS_SUPPORT_VERSION=v0.3.0
ARG BATS_ASSERT_VERSION=v2.1.0

## Locales of the scenarios (GV_SCENARIO_LANG), they affect the sort order
RUN dnf -y install git gawk which findutils diffutils glibc-langpack-en \
      glibc-langpack-de tar gzip \
 && dnf clean all

## bats is used directly from its checkout, no install script is executed
RUN git clone --quiet --depth 1 --branch "${BATS_CORE_VERSION}" \
      https://github.com/bats-core/bats-core.git /opt/bats-core \
 && git clone --quiet --depth 1 --branch "${BATS_SUPPORT_VERSION}" \
      https://github.com/bats-core/bats-support.git /opt/bats-libs/bats-support \
 && git clone --quiet --depth 1 --branch "${BATS_ASSERT_VERSION}" \
      https://github.com/bats-core/bats-assert.git /opt/bats-libs/bats-assert

## Bash for sourcing ocenv (empty directory without OCENV_TEST_BASH)
COPY --from=test-bash /opt/ocenv-test-bash /opt/ocenv-test-bash

## /ocenv-test/current is re-pointed to the fixture root of the running test.
## Paths like /etc/oratab or /u01 are symlinked into it by the test helpers.
RUN mkdir -p /ocenv-test

## GC_OCENV_TEST_BASH: Bash used by ocenv_run (empty = "bash" from PATH),
## GC_OCENV_TEST_BASH_VERSION: its expected version (checked by a test)
ENV PATH="/opt/bats-core/bin:${PATH}" \
    BATS_LIB_PATH="/opt/bats-libs" \
    GC_OCENV_TEST_CONTAINER="TRUE" \
    GC_OCENV_TEST_BASH="${OCENV_TEST_BASH:+/opt/ocenv-test-bash/bin/bash}" \
    GC_OCENV_TEST_BASH_VERSION="${OCENV_TEST_BASH}"

COPY ocenv ocenv_changelog.md /src/
COPY tests /src/tests
WORKDIR /src

## Temporary test directories are not cleaned up by bats; the container is
## removed after the run (docker run --rm).
ENTRYPOINT ["bats", "--no-tempdir-cleanup", "--print-output-on-failure"]
CMD ["/src/tests"]
