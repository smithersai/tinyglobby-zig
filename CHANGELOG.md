# Changes

## Unreleased

- Use the same fdir revision as Glob at 6173057. A caller can now pass
  results from both scanners to a single function accepting `glob.Paths`.
  The selection rules and ownership contract are unchanged.
- Exercise that caller in a separate Zig build during the compatibility
  check. See [the upgrade and rollback notes](README.md#compatibility-tests-and-upgrades).
