# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rb_sys/extensiontask"

RSpec::Core::RakeTask.new(:spec)

GEMSPEC = Gem::Specification.load("relatedb.gemspec")

RbSys::ExtensionTask.new("relate_rb", GEMSPEC) do |ext|
  ext.lib_dir = "lib/relate"
  ext.ext_dir = "ext/relate"
end

task default: %i[compile spec]
task test: :spec
