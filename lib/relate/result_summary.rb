# frozen_string_literal: true

module Relate
  # Execution metadata for a single Cypher statement.
  #
  # Obtained from {Result#consume} (or {Result#summary}). Carries the 11
  # mutation counters, resolved namespace, plan-time query classification,
  # engine wall-clock and phase timings, query notifications, structured
  # `EXPLAIN`/`PROFILE` plan document, and auto-commit bookmark.
  class ResultSummary
    # @return [Hash{Symbol => Integer}] All 11 mutation counters (zero-padded):
    #   `:nodes_created`, `:nodes_deleted`, `:relationships_created`,
    #   `:relationships_deleted`, `:properties_set`, `:labels_added`,
    #   `:labels_removed`, `:indexes_added`, `:indexes_removed`,
    #   `:constraints_added`, and `:constraints_removed`.
    attr_reader :counters

    # @return [String] Statement's resolved namespace (`"neo4j"`, `"system"`, or `"system_ontologies"`).
    attr_reader :namespace

    # @return [String] Plan-time statement classification: `"r"` (read), `"w"` (write),
    #   `"rw"` (read-write), or `"s"` (schema).
    attr_reader :query_type

    # @return [Float] Engine-reported total statement elapsed time in milliseconds.
    attr_reader :elapsed_ms

    # @return [Float] Engine-reported PARSE phase duration in milliseconds.
    attr_reader :parse_ms

    # @return [Float] Engine-reported PLAN phase duration in milliseconds.
    attr_reader :plan_ms

    # @return [Float] Engine-reported EXECUTE phase duration in milliseconds.
    attr_reader :execute_ms

    # @return [Array<Hash{Symbol => Object}>] Query notifications populated by `EXPLAIN`/`PROFILE`.
    attr_reader :notifications

    # @return [Hash{Symbol => Object}, nil] Structured `relate.plan/v1` document for `EXPLAIN`/`PROFILE`,
    #   or `nil` for plain runs.
    attr_reader :plan

    # @return [String, nil] Auto-commit bookmark (e.g. `"relate:1"`), or `nil` when the statement
    #   committed nothing (read, `EXPLAIN`, or statement inside an explicit transaction).
    attr_reader :bookmark

    # Create a new ResultSummary.
    #
    # @param counters [Hash{Symbol => Integer}] Mutation counters.
    # @param namespace [String] Resolved namespace.
    # @param query_type [String] Query classification (`"r"`, `"w"`, `"rw"`, `"s"`).
    # @param elapsed_ms [Float] Total engine elapsed time in ms.
    # @param parse_ms [Float] Parse phase time in ms.
    # @param plan_ms [Float] Plan phase time in ms.
    # @param execute_ms [Float] Execute phase time in ms.
    # @param notifications [Array<Hash{Symbol => Object}>] Query notifications.
    # @param plan [Hash{Symbol => Object}, nil] Structured plan document.
    # @param bookmark [String, nil] Auto-commit bookmark.
    def initialize(
      counters:,
      namespace:,
      query_type:,
      elapsed_ms:,
      parse_ms:,
      plan_ms:,
      execute_ms:,
      notifications: [],
      plan: nil,
      bookmark: nil
    )
      @counters = counters.dup.freeze
      @namespace = namespace.freeze
      @query_type = query_type.freeze
      @elapsed_ms = elapsed_ms
      @parse_ms = parse_ms
      @plan_ms = plan_ms
      @execute_ms = execute_ms
      @notifications = notifications.map { |n| ValueCopy.deep_copy(n).freeze }.freeze
      @plan = plan ? ValueCopy.deep_copy(plan) : nil
      @bookmark = bookmark&.freeze
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      format(
        "#<Relate::ResultSummary query_type=%<query_type>p namespace=%<namespace>p elapsed_ms=%<elapsed_ms>.3f>",
        query_type: @query_type,
        namespace: @namespace,
        elapsed_ms: @elapsed_ms
      )
    end
  end
end
