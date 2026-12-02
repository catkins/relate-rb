# frozen_string_literal: true

module Relate
  # A graph node returned from a Cypher query.
  #
  # Properties can be accessed via {#properties} or directly using `[]` with
  # either a String or Symbol key. Equality and hashing are based on {#id},
  # matching Relate's entity identity semantics.
  #
  # @example Inspect a returned node
  #   node = conn.query("MATCH (p:Person) RETURN p").single[:p]
  #   node.labels          # => ["Person"]
  #   node[:name]          # => "Alice"
  #   node.element_id      # => "4:rl-id:n0"
  class Node
    # @return [Integer] Numeric node identifier (as returned by Cypher `id()`).
    attr_reader :id

    # @return [String] Engine element identifier (as returned by Cypher `elementId()`).
    attr_reader :element_id

    # @return [Array<String>] Labels attached to this node.
    attr_reader :labels

    # @return [Hash{String => Object}] Property map in engine key order.
    attr_reader :properties

    # Create a new Node value.
    #
    # @param id [Integer] Numeric node id.
    # @param element_id [String] Canonical element id string.
    # @param labels [Array<String>] Node labels.
    # @param properties [Hash{String => Object}] Node properties.
    def initialize(id:, element_id:, labels:, properties:)
      @id = id
      @element_id = element_id.freeze
      @labels = labels.map(&:dup).map(&:freeze).freeze
      @properties = properties
    end

    # Look up a property by String or Symbol key.
    #
    # @param key [String, Symbol] Property name.
    # @return [Object, nil] Property value, or `nil` if absent.
    def [](key)
      @properties[key.to_s]
    end

    # Look up a property by String or Symbol key, raising `KeyError` if absent
    # unless a default or block is given.
    #
    # @param key [String, Symbol] Property name.
    # @yield [key] Optional fallback block when key is missing.
    # @return [Object] Property value or fallback.
    def fetch(key, *, &)
      @properties.fetch(key.to_s, *, &)
    end

    # Return whether this node has the given property key.
    #
    # @param key [String, Symbol] Property name.
    # @return [Boolean]
    def key?(key)
      @properties.key?(key.to_s)
    end

    alias include? key?

    # Return the node's property keys.
    #
    # @return [Array<String>]
    def keys
      @properties.keys
    end

    # Return a deep copy of the node's properties as a plain Hash (without id
    # or labels), matching the Neo4j driver's `data()` convention.
    #
    # @return [Hash{String => Object}]
    def data
      ValueCopy.deep_copy(@properties)
    end

    # Return a lossless, JSON-ready Hash containing `:id`, `:element_id`,
    # `:labels`, and `:properties`.
    #
    # @return [Hash{Symbol => Object}]
    def to_h
      {
        id: @id,
        element_id: @element_id,
        labels: @labels.dup,
        properties: data
      }
    end

    alias to_dict to_h

    # Compare nodes by their numeric {#id}.
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Node) && other.id == @id
    end

    alias eql? ==

    # Hash code consistent with {#==}.
    #
    # @return [Integer]
    def hash
      [self.class, @id].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::Node id=#{@id} labels=#{@labels.inspect} properties=#{@properties.inspect}>"
    end
  end

  # @api private
  module ValueCopy
    module_function

    def deep_copy(value)
      case value
      when Array
        value.map { |item| deep_copy(item) }
      when Hash
        value.transform_values { |v| deep_copy(v) }
      else
        value
      end
    end

    def to_data(value)
      case value
      when Node, Relationship, Path
        value.data
      when Array
        value.map { |item| to_data(item) }
      when Hash
        value.transform_values { |v| to_data(v) }
      else
        value
      end
    end

    def to_dict(value)
      case value
      when Node, Relationship, Path
        value.to_h
      when Array
        value.map { |item| to_dict(item) }
      when Hash
        value.transform_values { |v| to_dict(v) }
      else
        value
      end
    end
  end
end
