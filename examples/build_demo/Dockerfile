# The image this example is built in: a compiler with the runtime its
# coverage instrumentation links, CMake with Ninja, make, and the share of the
# tools image, which holds toolkeeper, its CMake package and the tools the
# build calls. run.sh builds the share first and names it here.
ARG SHARE=build-demo-share
FROM ${SHARE} AS share
FROM ubuntu:24.04
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      clang=1:18* \
      cmake=3.28* \
      libc6-dev=2.39* \
      libclang-rt-18-dev=1:18* \
      make=4.3* \
      ninja-build=1.11* \
 && rm -rf /var/lib/apt/lists/*
COPY --from=share /opt/toolkeeper /opt/toolkeeper
RUN sh /opt/toolkeeper/apt.sh
ENV PATH="/opt/toolkeeper/bin:${PATH}"
USER 1000:1000
