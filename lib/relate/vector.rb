# frozen_string_literal: true

module Relate
  # A fixed-length, homogeneously-typed Cypher `VECTOR` value (CIP-200).
  #
  # Supported canonical coordinate types: `"FLOAT16"`, `"BFLOAT16"`,
  # `"FLOAT32"`, `"FLOAT"`, `"INTEGER8"`, `"INTEGER16"`, `"INTEGER32"`, and
  # `"INTEGER"`.
  #
  # @example Create and bind a FLOAT embedding vector
  #   vec = Relate::Vector.new("FLOAT", [0.1, 0.2, 0.3, 0.4])
  #   conn.query("CREATE (:Document {embedding: $vec})", vec: vec)
  class Vector
    # @return [String] Canonical coordinate type name (e.g. `"FLOAT32"`, `"INTEGER8"`).
    attr_reader :coordinate_type

    # @return [Array<Integer, Float>] Coordinate values.
    attr_reader :values

    # Create a new Vector validated against Relate's coordinate type rules.
    #
    # @param coordinate_type [String, Symbol] Coordinate type name or alias
    #   (e.g. `"FLOAT32"`, `"FLOAT"`, `"INTEGER8"`, `"INT32"`).
    # @param values [Array<Integer, Float>] Numeric coordinates.
    # @raise [ArgumentError] If `coordinate_type` is unknown or `values` is not an Array of numerics.
    # @raise [DataError] If any coordinate fails width or range validation for the type.
    def initialize(coordinate_type, values)
      raise ArgumentError, "values must be an Array" unless values.is_a?(Array)

      validated = Relate._validate_vector(coordinate_type.to_s, values)
      @coordinate_type = validated[:coordinate_type].freeze
      @values = validated[:values].freeze
      @text = validated[:text].freeze
    end

    # @api private
    def self._from_native(coordinate_type:, values:, text:)
      obj = allocate
      obj.instance_variable_set(:@coordinate_type, coordinate_type.freeze)
      obj.instance_variable_set(:@values, values.freeze)
      obj.instance_variable_set(:@text, text.freeze)
      obj
    end

    # Return the number of dimensions (coordinates) in this vector.
    #
    # @return [Integer]
    def dimension
      @values.length
    end

    alias length dimension
    alias size dimension

    # Return the Cypher vector text representation.
    #
    # @return [String]
    def to_s
      @text
    end

    # Return the vector as a Hash with `:coordinate_type`, `:dimension`, and `:values`.
    #
    # @return [Hash{Symbol => Object}]
    def to_h
      {
        coordinate_type: @coordinate_type,
        dimension: dimension,
        values: @values.dup
      }
    end

    # Compare vectors by {#coordinate_type} and numeric coordinate equality.
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Vector) &&
        other.coordinate_type == @coordinate_type &&
        other.values == @values
    end

    alias eql? ==

    # Hash code consistent with {#==}.
    #
    # @return [Integer]
    def hash
      normalized = @values.map do |v|
        if v.is_a?(Float)
          if v.zero?
            0
          elsif v.finite? && v.truncate == v
            v.to_i
          else
            v
          end
        else
          v
        end
      end
      [self.class, @coordinate_type, normalized].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::Vector coordinate_type=#{@coordinate_type.inspect} values=#{@values.inspect}>"
    end
  end
end
