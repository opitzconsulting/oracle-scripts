# Test container for the ocenv test suite (see tests/README.md).
# Build context is the repository root:
#   docker build -f tests/docker/Dockerfile .
ARG BASE_IMAGE=oraclelinux:8
FROM ${BASE_IMAGE}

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

## /ocenv-test/current is re-pointed to the fixture root of the running test.
## Paths like /etc/oratab or /u01 are symlinked into it by the test helpers.
RUN mkdir -p /ocenv-test

ENV PATH="/opt/bats-core/bin:${PATH}" \
    BATS_LIB_PATH="/opt/bats-libs" \
    GC_OCENV_TEST_CONTAINER="TRUE"

COPY ocenv ocenv_changelog.md /src/
COPY tests /src/tests
WORKDIR /src

## Temporary test directories are not cleaned up by bats; the container is
## removed after the run (docker run --rm).
ENTRYPOINT ["bats", "--no-tempdir-cleanup", "--print-output-on-failure"]
CMD ["/src/tests"]
