# Changelog

All notable changes to this project will be documented in this file.

## [0.1.0] - Unreleased

- Initial Ruby 4+ bindings for RelateDB (`relate` 1.5.0) built with Magnus and `rb_sys`.
- Idiomatic `Relate::Database`, `Relate::Connection`, `Relate::Result`, `Relate::Record`, `Relate::ResultSummary`, and `Relate::ResultGraph` APIs consistent with Relate's Python and Node.js libraries.
- Full lossless Cypher value types (`Node`, `Relationship`, `Path`, `Point`, `Duration`, `Temporal`, `Vector`, plus Ruby `Date` and nanosecond-precision `Time`).
- Structured exception hierarchy preserving Relate's engine error metadata (`kind`, `tck_class`, `code`, `gql_status`, `stage`, `retryable?`).
- Buildkite CI and cross-platform native gem release pipeline plumbing for Ruby 4.0+.
