<!--
Title: imperative, capitalized, no trailing period, at most 65 characters,
no type prefix. It becomes the commit subject on main. See CONTRIBUTING.md.
-->

## Summary

<!-- One to three bullets: what changes and why. -->

## Details

<!--
The problem, the resulting behavior, design decisions, limits and
compatibility. Delete this section for a small change.
-->

## Test plan

<!-- Tick what you ran and delete what does not apply to this change. -->

- [ ] `target/release/toolkeeper run --tier build` (clippy, tests, docs, edge cases)
- [ ] `target/release/toolkeeper image --check`, and the `format` tier in the tools image (CONTRIBUTING.md, section 3)
- [ ] For a change to `Cargo.lock`, `target/release/toolkeeper run --tier audit` (needs cargo-audit)
- [ ] For a change to a CMake function, a command one runs or the share, `target/release/toolkeeper run --tier share` (needs docker and an image `toolkeeper:dev`)
- [ ] For a change to behavior, a case in `examples/edge/check.sh` that fails without the change
- [ ] `README.md` updated with the code, and a `CHANGELOG.md` entry in the form CONTRIBUTING.md states, or a line here saying why there is none
