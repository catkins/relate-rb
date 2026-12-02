# frozen_string_literal: true

module Relate
  # A 2D or 3D spatial point value (Cypher `POINT`).
  #
  # Common SRIDs:
  # - `4326`: WGS-84 geographic 2D (`longitude`, `latitude`)
  # - `4979`: WGS-84 geographic 3D (`longitude`, `latitude`, `height`)
  # - `7203`: Cartesian 2D (`x`, `y`)
  # - `9157`: Cartesian 3D (`x`, `y`, `z`)
  #
  # @example Pass a point parameter and read it back
  #   pt = Relate::Point.new(srid: 4326, x: 144.9631, y: -37.8136)
  #   conn.query("CREATE (:City {name: 'Melbourne', loc: $loc})", loc: pt)
  class Point
    # @return [Integer] Spatial Reference Identifier (e.g. `4326`, `7203`).
    attr_reader :srid

    # @return [Float] X coordinate (or longitude for geographic SRIDs).
    attr_reader :x

    alias longitude x

    # @return [Float] Y coordinate (or latitude for geographic SRIDs).
    attr_reader :y

    alias latitude y

    # @return [Float, nil] Z coordinate (or height for 3D SRIDs), or `nil` for 2D points.
    attr_reader :z

    alias height z

    # @return [String] Coordinate reference system name (e.g. `"wgs-84"`, `"cartesian"`).
    attr_reader :crs

    # Create a new Point.
    #
    # @param srid [Integer] Spatial Reference Identifier.
    # @param x [Numeric] X coordinate (or longitude).
    # @param y [Numeric] Y coordinate (or latitude).
    # @param z [Numeric, nil] Optional Z coordinate (or height) for 3D points.
    # @param crs [String, nil] Optional CRS name; derived from `srid` when omitted.
    def initialize(srid:, x:, y:, z: nil, crs: nil)
      raise ArgumentError, "srid must be an Integer" unless srid.is_a?(Integer)
      raise ArgumentError, "x must be Numeric" unless x.is_a?(Numeric)
      raise ArgumentError, "y must be Numeric" unless y.is_a?(Numeric)
      raise ArgumentError, "z must be Numeric or nil" unless z.nil? || z.is_a?(Numeric)

      @srid = srid
      @x = x.to_f
      @y = y.to_f
      @z = z&.to_f
      @crs = (crs || Relate._crs_name(@srid)).freeze
    end

    # Return the point as a Hash.
    #
    # @return [Hash{Symbol => Object}]
    def to_h
      hash = { srid: @srid, crs: @crs, x: @x, y: @y }
      hash[:z] = @z unless @z.nil?
      hash
    end

    # Compare points by SRID and coordinates.
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Point) &&
        other.srid == @srid &&
        other.x == @x &&
        other.y == @y &&
        other.z == @z
    end

    alias eql? ==

    # Hash code consistent with {#==} (folds `-0.0` onto `0.0`).
    #
    # @return [Integer]
    def hash
      [self.class, @srid, normalize_zero(@x), normalize_zero(@y), @z ? normalize_zero(@z) : nil].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      if @z.nil?
        "#<Relate::Point srid=#{@srid} crs=#{@crs.inspect} x=#{@x} y=#{@y}>"
      else
        "#<Relate::Point srid=#{@srid} crs=#{@crs.inspect} x=#{@x} y=#{@y} z=#{@z}>"
      end
    end

    private

    def normalize_zero(value)
      value.zero? ? 0.0 : value
    end
  end
end
