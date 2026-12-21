# An image holding a toolkeeper built already, for a generated Dockerfile's
# TOOLKEEPER build argument in place of its source stage. Build the release
# executable first: cargo build --release
FROM scratch
COPY target/release/toolkeeper /toolkeeper
