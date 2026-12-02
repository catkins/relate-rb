# frozen_string_literal: true

require_relative "lib/relate/version"

Gem::Specification.new do |spec|
  spec.name = "relatedb"
  spec.version = Relate::VERSION
  spec.authors = ["Relate Ruby Contributors"]
  spec.email = []

  spec.summary = "Ruby bindings for RelateDB"
  spec.description = "Idiomatic Ruby bindings for Relate, an embedded OpenCypher graph database written in Rust"
  spec.homepage = "https://github.com/catkins/relate-rb"
  spec.license = "Apache-2.0"
  spec.required_ruby_version = ">= 4.0.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/catkins/relate-rb"
  spec.metadata["changelog_uri"] = "https://github.com/catkins/relate-rb/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir[
    "lib/**/*.rb",
    "ext/**/*.{rb,rs,toml}",
    "Cargo.toml",
    "Cargo.lock",
    "LICENSE",
    "CHANGELOG.md",
    "README.md"
  ]

  spec.bindir = "bin"
  spec.require_paths = ["lib"]
  spec.extensions = ["ext/relate/extconf.rb"]

  spec.add_dependency "rb_sys", "~> 0.9.130"

  spec.add_development_dependency "rake", "~> 13.4"
  spec.add_development_dependency "rake-compiler", "~> 1.3"
  spec.add_development_dependency "rspec", "~> 3.13"
  spec.add_development_dependency "rubocop", "~> 1.93"
  spec.add_development_dependency "yard", "~> 0.9.46"
end
