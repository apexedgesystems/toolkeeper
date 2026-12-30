#!/usr/bin/env bash
# Builds this example's build image and runs check.sh in it: the share of
# the tools image first, then the image that copies it.
# Usage: run.sh <toolkeeper executable> <image holding /toolkeeper>
# SHARE and IMAGE name the two images built (default: build-demo-share,
# build-demo).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
share=${SHARE:-build-demo-share}
image=${IMAGE:-build-demo}
"$1" image --manifest "$here/toolkeeper.toml"
docker build --target build --build-arg "TOOLKEEPER=$2" -t "$share" -f "$here/toolkeeper.Dockerfile" "$here"
docker build --build-arg "SHARE=$share" -t "$image" "$here"
docker run --rm -v "$here:/work:ro" "$image" sh /work/check.sh
