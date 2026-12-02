# frozen_string_literal: true

module Relate
  # A directed graph relationship returned from a Cypher query.
  #
  # Exposes its numeric {#id}, {#element_id}, relationship {#type}, start/end
  # node identifiers, and {#properties}. Properties can also be accessed with
  # `[]` using either a String or Symbol key.
  #
  # @example Inspect a returned relationship
  #   rel = conn.query("MATCH ()-[r:KNOWS]->() RETURN r").single[:r]
  #   rel.type         # => "KNOWS"
  #   rel[:since]      # => 2020
  #   rel.start_node   # => 0
  #   rel.end_node     # => 1
  class Relationship
    # @return [Integer] Numeric relationship identifier (as returned by Cypher `id()`).
    attr_reader :id

    # @return [String] Engine element identifier (as returned by Cypher `elementId()`).
    attr_reader :element_id

    # @return [String] Relationship type name (e.g. `"KNOWS"`).
    attr_reader :type

    # @return [Integer] Numeric id of the start node.
    attr_reader :start_node

    alias start start_node

    # @return [Integer] Numeric id of the end node.
    attr_reader :end_node

    alias end end_node

    # @return [String] Element id of the start node.
    attr_reader :start_node_element_id

    # @return [String] Element id of the end node.
    attr_reader :end_node_element_id

    # @return [Hash{String => Object}] Property map in engine key order.
    attr_reader :properties

    # Create a new Relationship value.
    #
    # @param id [Integer] Numeric relationship id.
    # @param element_id [String] Canonical element id string.
    # @param type [String] Relationship type name.
    # @param start_node [Integer] Start node numeric id.
    # @param end_node [Integer] End node numeric id.
    # @param start_node_element_id [String] Start node element id.
    # @param end_node_element_id [String] End node element id.
    # @param properties [Hash{String => Object}] Relationship properties.
    def initialize(
      id:,
      element_id:,
      type:,
      start_node:,
      end_node:,
      start_node_element_id:,
      end_node_element_id:,
      properties:
    )
      @id = id
      @element_id = element_id.freeze
      @type = type.freeze
      @start_node = start_node
      @end_node = end_node
      @start_node_element_id = start_node_element_id.freeze
      @end_node_element_id = end_node_element_id.freeze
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

    # Return whether this relationship has the given property key.
    #
    # @param key [String, Symbol] Property name.
    # @return [Boolean]
    def key?(key)
      @properties.key?(key.to_s)
    end

    alias include? key?

    # Return the relationship's property keys.
    #
    # @return [Array<String>]
    def keys
      @properties.keys
    end

    # Return a deep copy of the relationship's properties as a plain Hash.
    #
    # @return [Hash{String => Object}]
    def data
      ValueCopy.deep_copy(@properties)
    end

    # Return a lossless, JSON-ready Hash containing all relationship metadata
    # and a copy of its properties.
    #
    # @return [Hash{Symbol => Object}]
    def to_h
      {
        id: @id,
        element_id: @element_id,
        type: @type,
        start_node: @start_node,
        end_node: @end_node,
        start_node_element_id: @start_node_element_id,
        end_node_element_id: @end_node_element_id,
        properties: data
      }
    end

    alias to_dict to_h

    # Compare relationships by their numeric {#id}.
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Relationship) && other.id == @id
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
      "#<Relate::Relationship id=#{@id} type=#{@type.inspect} " \
        "start_node=#{@start_node} end_node=#{@end_node} properties=#{@properties.inspect}>"
    end
  end
end
