# frozen_string_literal: true

module Relate
  # A lossless Cypher `DURATION` value with four independent components:
  # {#months}, {#days}, {#seconds}, and {#nanoseconds}.
  #
  # Cypher keeps `days` separate from `seconds` (`PT36H` is 129,600 seconds
  # whereas `P1DT12H` is 1 day and 43,200 seconds) and tracks `months`
  # separately because months have variable length. Equality follows Cypher's
  # `=` semantics: `months` and `days` compare directly, while `seconds` and
  # `nanoseconds` compare as their combined total nanoseconds.
  #
  # @example Create and bind a duration
  #   dur = Relate::Duration.new(months: 1, days: 2, seconds: 3600)
  #   dur.to_s # => "P1M2DT1H"
  class Duration
    # Number of nanoseconds in a second.
    NANOS_PER_SECOND = 1_000_000_000
    private_constant :NANOS_PER_SECOND

    # @return [Integer] Whole months (years are 12 months each).
    attr_reader :months

    # @return [Integer] Whole days, kept distinct from {#seconds}.
    attr_reader :days

    # @return [Integer] Whole seconds, kept distinct from {#days}.
    attr_reader :seconds

    # @return [Integer] Sub-second (or unnormalized) nanoseconds.
    attr_reader :nanoseconds

    # Create a new Duration.
    #
    # @param months [Integer] Whole months.
    # @param days [Integer] Whole days.
    # @param seconds [Integer] Whole seconds.
    # @param nanoseconds [Integer] Nanoseconds.
    # @raise [ArgumentError] If any component is not an Integer.
    def initialize(months: 0, days: 0, seconds: 0, nanoseconds: 0)
      validate_integer!(:months, months)
      validate_integer!(:days, days)
      validate_integer!(:seconds, seconds)
      validate_integer!(:nanoseconds, nanoseconds)

      @months = months
      @days = days
      @seconds = seconds
      @nanoseconds = nanoseconds
      @to_s = nil
    end

    # @api private
    def self._from_native(months:, days:, seconds:, nanoseconds:, text:)
      obj = allocate
      obj.instance_variable_set(:@months, months)
      obj.instance_variable_set(:@days, days)
      obj.instance_variable_set(:@seconds, seconds)
      obj.instance_variable_set(:@nanoseconds, nanoseconds)
      obj.instance_variable_set(:@to_s, text.freeze)
      obj
    end

    # Return the engine's canonical ISO-8601 duration string.
    #
    # @return [String]
    def to_s
      @to_s ||= Relate._format_duration(@months, @days, @seconds, @nanoseconds).freeze
    end

    # Return the duration components as a Hash.
    #
    # @return [Hash{Symbol => Integer}]
    def to_h
      {
        months: @months,
        days: @days,
        seconds: @seconds,
        nanoseconds: @nanoseconds
      }
    end

    # Compare durations using Cypher `=` semantics (`months`, `days`, and
    # combined `seconds * 1e9 + nanoseconds`).
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Duration) && identity == other.send(:identity)
    end

    alias eql? ==

    # Hash code consistent with {#==}.
    #
    # @return [Integer]
    def hash
      [self.class, *identity].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::Duration months=#{@months} days=#{@days} seconds=#{@seconds} nanoseconds=#{@nanoseconds}>"
    end

    private

    def identity
      [@months, @days, (@seconds * NANOS_PER_SECOND) + @nanoseconds]
    end

    def validate_integer!(name, value)
      raise ArgumentError, "#{name} must be an Integer" unless value.is_a?(Integer)
    end
  end
end
