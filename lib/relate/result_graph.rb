# frozen_string_literal: true

module Relate
  # Unique graph entities extracted from a {Result}.
  #
  # Collects every {Node}, {Relationship}, and {Path} (flattened into its nodes
  # and relationships) anywhere in the result's rows — including nested Arrays
  # and Hashes — deduplicated by numeric entity id and sorted by id.
  #
  # @example Extract nodes and relationships from a query result
  #   graph = conn.query("MATCH (a:Person)-[r:KNOWS]->(b:Person) RETURN a, r, b").graph
  #   graph.nodes         # => [#<Relate::Node ...>, ...]
  #   graph.relationships # => [#<Relate::Relationship ...>]
  #   graph.size          # => 3
  class ResultGraph
    # @return [Array<Node>] Unique nodes sorted by numeric id.
    attr_reader :nodes

    # @return [Array<Relationship>] Unique relationships sorted by numeric id.
    attr_reader :relationships

    # Create a new ResultGraph from id-keyed hashes or arrays.
    #
    # @param nodes [Array<Node>] Unique nodes (sorted by id).
    # @param relationships [Array<Relationship>] Unique relationships (sorted by id).
    def initialize(nodes:, relationships:)
      @nodes = nodes.sort_by(&:id).freeze
      @relationships = relationships.sort_by(&:id).freeze
    end

    # Walk result rows and build a deduplicated {ResultGraph}.
    #
    # @param rows [Array<Record, Hash>] Materialized result rows.
    # @return [ResultGraph]
    def self.from_rows(rows)
      nodes = {}
      relationships = {}

      rows.each do |row|
        collect(row.values, nodes, relationships)
      end

      new(nodes: nodes.values, relationships: relationships.values)
    end

    # Return total number of unique nodes plus relationships.
    #
    # @return [Integer]
    def size
      @nodes.length + @relationships.length
    end

    alias length size

    # Return whether this result graph contains no entities.
    #
    # @return [Boolean]
    def empty?
      @nodes.empty? && @relationships.empty?
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::ResultGraph nodes=#{@nodes.length} relationships=#{@relationships.length}>"
    end

    class << self
      private

      def collect(value, nodes, relationships)
        case value
        when Node
          nodes[value.id] ||= value
        when Relationship
          relationships[value.id] ||= value
        when Path
          collect_path(value, nodes, relationships)
        when Array
          value.each { |item| collect(item, nodes, relationships) }
        when Hash
          value.each_value { |v| collect(v, nodes, relationships) }
        end
      end

      def collect_path(path, nodes, relationships)
        path.nodes.each { |n| nodes[n.id] ||= n }
        path.relationships.each { |r| relationships[r.id] ||= r }
      end
    end
  end
end
