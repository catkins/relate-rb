# frozen_string_literal: true

module Relate
  # The materialized result of executing a Cypher statement.
  #
  # Includes `Enumerable`, yielding {Record} instances in order. All rows are
  # materialized at query execution time, so iterating, calling {#single},
  # {#graph}, or {#consume} can be done safely without extra engine round-trips.
  #
  # @example Iterate over query results
  #   result = conn.query("MATCH (p:Person) RETURN p.name AS name, p.age AS age ORDER BY p.age")
  #   result.each do |row|
  #     puts "#{row[:name]} (#{row[:age]})"
  #   end
  class Result
    include Enumerable

    # @return [Array<String>] Column names in `RETURN` order.
    attr_reader :columns

    alias keys columns

    # @return [Array<String>] Canonical engine column type names (one per column).
    attr_reader :column_types

    # @return [Array<Record>] Materialized result rows.
    attr_reader :rows

    # @api private
    def self._from_native(raw)
      columns = raw[:columns].map(&:freeze).freeze
      column_types = raw[:column_types].map(&:freeze).freeze
      records = raw[:rows].map { |row| Record.new(columns, row) }.freeze
      new(columns: columns, column_types: column_types, rows: records, summary: build_summary(raw))
    end

    # @api private
    def self.build_summary(raw)
      ResultSummary.new(
        counters: raw[:stats],
        namespace: raw[:namespace],
        query_type: raw[:query_type],
        elapsed_ms: raw[:elapsed_ms],
        parse_ms: raw[:parse_ms],
        plan_ms: raw[:plan_ms],
        execute_ms: raw[:execute_ms],
        notifications: raw[:notifications],
        plan: raw[:plan],
        bookmark: raw[:bookmark]
      )
    end
    private_class_method :build_summary

    # @api private
    def self._empty
      summary = ResultSummary.new(
        counters: {
          nodes_created: 0,
          nodes_deleted: 0,
          relationships_created: 0,
          relationships_deleted: 0,
          properties_set: 0,
          labels_added: 0,
          labels_removed: 0,
          indexes_added: 0,
          indexes_removed: 0,
          constraints_added: 0,
          constraints_removed: 0
        },
        namespace: "neo4j",
        query_type: "r",
        elapsed_ms: 0.0,
        parse_ms: 0.0,
        plan_ms: 0.0,
        execute_ms: 0.0
      )
      new(columns: [].freeze, column_types: [].freeze, rows: [].freeze, summary: summary)
    end

    # Create a new Result.
    #
    # @param columns [Array<String>] Column names.
    # @param column_types [Array<String>] Engine column type names.
    # @param rows [Array<Record>] Materialized records.
    # @param summary [ResultSummary] Statement summary metadata.
    def initialize(columns:, column_types:, rows:, summary:)
      @columns = columns
      @column_types = column_types
      @rows = rows
      @summary = summary
    end

    # Iterate over each {Record} in the result.
    #
    # @yield [record] Yields each {Record}.
    # @return [Enumerator, self]
    def each(&)
      return enum_for(:each) unless block_given?

      @rows.each(&)
      self
    end

    # Return the first {Record}, or `nil` if the result is empty.
    #
    # @return [Record, nil]
    def first
      @rows.first
    end

    # Return the single {Record} when the result contains exactly one row.
    #
    # @return [Record]
    # @raise [ResultNotSingleError] If the result has zero or more than one row.
    def single
      raise ResultNotSingleError, @rows.length unless @rows.length == 1

      @rows.first
    end

    # Return the number of rows in the result.
    #
    # @return [Integer]
    def size
      @rows.length
    end

    alias length size

    # Return whether the result contains zero rows.
    #
    # @return [Boolean]
    def empty?
      @rows.empty?
    end

    # Return the number of returned rows, or `-1` for statements with no `RETURN` columns.
    #
    # @return [Integer]
    def rowcount
      @columns.empty? ? -1 : @rows.length
    end

    # Return the 11 mutation counters for this statement.
    #
    # @return [Hash{Symbol => Integer}]
    def stats
      @summary.counters
    end

    # Return the plan-time statement classification (`"r"`, `"w"`, `"rw"`, `"s"`).
    #
    # @return [String]
    def query_type
      @summary.query_type
    end

    # Return the statement's resolved namespace (`"neo4j"`, `"system"`, `"system_ontologies"`).
    #
    # @return [String]
    def namespace
      @summary.namespace
    end

    # Return the statement's auto-commit bookmark (e.g. `"relate:1"`), or `nil`.
    #
    # @return [String, nil]
    def bookmark
      @summary.bookmark
    end

    # Return the query notifications populated by `EXPLAIN`/`PROFILE`.
    #
    # @return [Array<Hash{Symbol => Object}>]
    def notifications
      @summary.notifications
    end

    # Return the structured `relate.plan/v1` plan document for `EXPLAIN`/`PROFILE`, or `nil`.
    #
    # @return [Hash{Symbol => Object}, nil]
    def plan
      @summary.plan
    end

    # Return total engine wall-clock elapsed time in milliseconds.
    #
    # @return [Float]
    def elapsed_ms
      @summary.elapsed_ms
    end

    # Return engine PARSE phase duration in milliseconds.
    #
    # @return [Float]
    def parse_ms
      @summary.parse_ms
    end

    # Return engine PLAN phase duration in milliseconds.
    #
    # @return [Float]
    def plan_ms
      @summary.plan_ms
    end

    # Return engine EXECUTE phase duration in milliseconds.
    #
    # @return [Float]
    def execute_ms
      @summary.execute_ms
    end

    # Return the statement's {ResultSummary}. Idempotent.
    #
    # @return [ResultSummary]
    def consume
      @summary
    end

    alias summary consume

    # Extract all unique graph entities ({Node} and {Relationship}) present
    # anywhere in this result's rows.
    #
    # @return [ResultGraph]
    def graph
      @graph ||= ResultGraph.from_rows(@rows)
    end

    # Convert all rows to plain Hashes using {Record#data}.
    #
    # @return [Array<Hash{String => Object}>]
    def data
      @rows.map(&:data)
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::Result columns=#{@columns.inspect} rows=#{@rows.length} query_type=#{query_type.inspect}>"
    end
  end
end
