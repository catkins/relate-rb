# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Gem packaging" do
  let(:spec) do
    Dir.chdir(File.expand_path("..", __dir__)) do
      Gem::Specification.load("relatedb.gemspec")
    end
  end

  it "uses the relatedb gem name and requires Ruby 4.0 or newer" do
    expect(spec.name).to eq("relatedb")
    expect(spec.required_ruby_version).to eq(Gem::Requirement.new(">= 4.0.0"))
  end

  it "includes the checked-in Cargo lockfile" do
    expect(spec.files).to include("Cargo.lock")
  end

  it "includes Ruby sources, Rust extension sources, and documentation files" do
    expect(spec.files).to include(
      "lib/relatedb.rb",
      "lib/relate.rb",
      "ext/relate/Cargo.toml",
      "ext/relate/extconf.rb",
      "ext/relate/src/lib.rs",
      "Cargo.toml",
      "LICENSE",
      "README.md",
      "CHANGELOG.md"
    )
  end
end
