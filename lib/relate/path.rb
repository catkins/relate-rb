# frozen_string_literal: true

module Relate
  # A graph path returned from a Cypher query.
  #
  # A path consists of `n + 1` {Node} instances connected by `n` {Relationship}
  # instances. {#length} returns the number of relationships (hops) in the path.
  class Path
    # @return [Array<Node>] Ordered nodes along the path (length `relationships.length + 1`).
    attr_reader :nodes

    # @return [Array<Relationship>] Ordered relationships along the path.
    attr_reader :relationships

    # Create a new Path value.
    #
    # @param nodes [Array<Node>] Path nodes.
    # @param relationships [Array<Relationship>] Path relationships.
    # @raise [ArgumentError] If `nodes.length != relationships.length + 1`.
    def initialize(nodes:, relationships:)
      if nodes.length != relationships.length + 1
        raise ArgumentError, "malformed path: #{nodes.length} nodes, #{relationships.length} relationships"
      end

      @nodes = nodes.dup.freeze
      @relationships = relationships.dup.freeze
    end

    # Return the number of relationships (hops) in the path.
    #
    # @return [Integer]
    def length
      @relationships.length
    end

    alias size length

    # Render the path in the Neo4j driver's `data()` shape: an Array alternating
    # each node's property Hash and each relationship's type String.
    #
    # @return [Array<Hash, String>]
    def data
      out = [@nodes.first.data]
      @relationships.each_with_index do |rel, idx|
        out << rel.type
        out << @nodes[idx + 1].data
      end
      out
    end

    # Return a lossless, JSON-ready Hash with `:nodes` and `:relationships`.
    #
    # @return [Hash{Symbol => Array<Hash>}]
    def to_h
      {
        nodes: @nodes.map(&:to_h),
        relationships: @relationships.map(&:to_h)
      }
    end

    alias to_dict to_h

    # Compare two paths by their nodes and relationships.
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Path) && other.nodes == @nodes && other.relationships == @relationships
    end

    alias eql? ==

    # Hash code consistent with {#==}.
    #
    # @return [Integer]
    def hash
      [self.class, @nodes, @relationships].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::Path nodes=#{@nodes.length} relationships=#{@relationships.length}>"
    end
  end
end
