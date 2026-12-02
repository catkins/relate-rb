# frozen_string_literal: true

require "date"
require_relative "relate/version"
require_relative "relate/errors"

# Load the native Rust extension
begin
  RUBY_VERSION =~ /(\d+\.\d+)/
  require "relate/#{Regexp.last_match(1)}/relate_rb"
rescue LoadError
  require "relate/relate_rb"
end

require_relative "relate/node"
require_relative "relate/relationship"
require_relative "relate/path"
require_relative "relate/point"
require_relative "relate/duration"
require_relative "relate/temporal"
require_relative "relate/vector"
require_relative "relate/record"
require_relative "relate/result_summary"
require_relative "relate/result_graph"
require_relative "relate/result"
require_relative "relate/database"
require_relative "relate/connection"

# Ruby bindings for Relate, an embedded OpenCypher graph database written in Rust.
#
# Relate executes Cypher queries in-process with zero network overhead, supporting
# both in-memory (`":memory:"`) and persistent transactional filesystem stores.
#
# Two entry points are provided:
#
# - {Relate.connect}: opens a database and returns a {Connection} directly
#   (similar to Relate's Python `relate.connect()`). Closing the connection
#   checkpoints and closes the underlying database.
# - {Relate.open} / {Relate::Database.open}: opens a {Database} handle that can
#   spawn multiple concurrent {Connection} instances via {Database#connect}
#   (similar to Relate's Node.js and Rust APIs).
#
# @example Quick start with Relate.connect
#   Relate.connect do |conn|
#     conn.query("CREATE (:Person {name: $name})", name: "Alice")
#     row = conn.query("MATCH (p:Person) RETURN p.name AS name").single
#     puts row[:name] # => "Alice"
#   end
module Relate
  class << self
    # Open a {Database} handle. Convenience alias for {Database.open}.
    #
    # @param path [String] `":memory:"` (default), a directory path, or a `.rl` bundle path.
    # @yield [db] Yields the opened database when a block is given and closes it on exit.
    # @return [Database, Object] The opened database, or the block's return value.
    def open(path = ":memory:", **, &)
      Database.open(path, **, &)
    end

    # Open a Relate database and return a {Connection} directly.
    #
    # The returned connection owns the underlying database handle: calling
    # {Connection#close} rolls back any open transaction, checkpoints pending
    # writes on persistent stores, and closes the database.
    #
    # When called with a block, yields the connection and guarantees
    # {Connection#close} is called on exit.
    #
    # @param path [String] `":memory:"` (default), a directory path, or a `.rl` bundle path.
    # @param namespace [String, Symbol] Initial session namespace (`"neo4j"`, `"system"`,
    #   or `"system_ontologies"`).
    # @yield [conn] Yields the opened connection when a block is given.
    # @return [Connection, Object] The opened connection, or the block's return value.
    # @raise [OperationalError] If the database cannot be opened or `namespace` is invalid.
    def connect(path = ":memory:", namespace: "neo4j", **)
      opts = Database._normalize_open_options(**)
      conn = Database._open_and_connect(path.to_s, namespace.to_s, opts)
      return conn unless block_given?

      begin
        yield conn
      ensure
        begin
          conn.close
        rescue StandardError
          nil
        end
      end
    end
  end
end
