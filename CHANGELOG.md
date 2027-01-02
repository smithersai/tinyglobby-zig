# Changes

## Unreleased

- Follow picomatch 4.0.7 for ASCII named classes and the two short
  extension patterns `*.*` and `**/*.*`.
- Offer optional strict brace expansion for positive and negative
  selectors and ignores. Remove `strict_brace_limits` before rolling back
  to [f047a0c](https://github.com/smithersai/tinyglobby-zig/commit/f047a0c041d87c6fd7091296b9adc970d377b2c8).
- Use the same fdir revision as Glob at 6173057. A caller can now pass
  results from both scanners to a single function accepting `glob.Paths`.
  The caller still owns and frees both results separately.
- Exercise that caller in a separate Zig build during the compatibility
  check. See [the upgrade and rollback notes](README.md#compatibility-tests-and-upgrades).
