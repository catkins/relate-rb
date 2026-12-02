# Agent Working Agreement

Before committing or pushing changes, always run project lint and doc checks and address any issues:

- `cargo clippy --all-targets --all-features -- -D warnings`
- `bundle exec rubocop`
- `bundle exec yard doc --fail-on-warning`

Use `mise` for the project toolchain (Ruby 4.0+ and Rust 1.99.1) and common commands:

- `mise install`
- `mise run test`
- `mise run lint`

Release pipeline notes:

- Keep the release pipeline private.
- Release builds run from git tags (`vX.Y.Z`) matching `Relate::VERSION` in `lib/relate/version.rb` (`release:verify-tag` enforces this).
- Cut a release with `mise run release:cut X.Y.Z` (or `--no-push` to stop before pushing).
- Always publish the generic `ruby` platform gem alongside the six native platform gems (for Ruby 4.0+).
- Replace `REPLACE_WITH_RUBYGEMS_OIDC_ROLE` in `.buildkite/release.pipeline.yml` once the RubyGems OIDC publisher role is configured.
