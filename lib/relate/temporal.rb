# frozen_string_literal: true

module Relate
  # Lossless representation of Cypher temporal values that Ruby's stdlib `Date`
  # and `Time` cannot carry without loss:
  #
  # - `datetime` values carrying an IANA timezone name (e.g. `"Europe/Stockholm"`)
  # - `localdatetime` values (wall clock with no timezone or offset)
  # - `time` values (time of day with a UTC offset)
  # - `localtime` values (wall-clock time of day with no offset)
  #
  # Cypher `DATE` values return Ruby `Date`, and offset-only `DATETIME` values
  # return Ruby `Time` (which natively preserves nanosecond precision and fixed
  # UTC offsets). Any `Relate::Temporal` instance can also be passed back as a
  # query parameter without loss.
  class Temporal
    # @return [String] Canonical engine kind: `"datetime"`, `"localdatetime"`, `"time"`, or `"localtime"`.
    attr_reader :kind

    # @return [String] Engine's canonical ISO-8601 text representation.
    attr_reader :text

    alias to_s text

    # @return [Integer, nil] Calendar year (for `datetime` / `localdatetime`), or `nil`.
    attr_reader :year

    # @return [Integer, nil] Calendar month `1..12`, or `nil`.
    attr_reader :month

    # @return [Integer, nil] Calendar day `1..31`, or `nil`.
    attr_reader :day

    # @return [Integer] Hour `0..23`.
    attr_reader :hour

    # @return [Integer] Minute `0..59`.
    attr_reader :minute

    # @return [Integer] Second `0..59`.
    attr_reader :second

    # @return [Integer] Nanosecond `0..999_999_999`.
    attr_reader :nanosecond

    # @return [Integer, nil] UTC offset in seconds (for `datetime` / `time`), or `nil`.
    attr_reader :offset_seconds

    # @return [String, nil] IANA timezone name (e.g. `"Europe/Stockholm"`), or `nil`.
    attr_reader :zone_name

    private_class_method :new

    class << self
      # Construct a zoned Cypher `DATETIME` temporal value.
      #
      # @param year [Integer] Calendar year.
      # @param month [Integer] Calendar month (`1..12`).
      # @param day [Integer] Calendar day (`1..31`).
      # @param hour [Integer] Hour (`0..23`).
      # @param minute [Integer] Minute (`0..59`).
      # @param second [Integer] Second (`0..59`).
      # @param nanosecond [Integer] Nanosecond (`0..999_999_999`).
      # @param offset_seconds [Integer] UTC offset in seconds (default `0`).
      # @param zone_name [String, nil] Optional IANA timezone name (e.g. `"Australia/Melbourne"`).
      # @return [Temporal]
      def datetime(
        year:,
        month:,
        day:,
        hour: 0,
        minute: 0,
        second: 0,
        nanosecond: 0,
        offset_seconds: 0,
        zone_name: nil
      )
        build_validated(
          kind: "datetime",
          year: year,
          month: month,
          day: day,
          hour: hour,
          minute: minute,
          second: second,
          nanosecond: nanosecond,
          offset_seconds: offset_seconds,
          zone_name: zone_name
        )
      end

      # Construct a Cypher `LOCAL DATETIME` (wall clock with no timezone/offset).
      #
      # @param year [Integer] Calendar year.
      # @param month [Integer] Calendar month (`1..12`).
      # @param day [Integer] Calendar day (`1..31`).
      # @param hour [Integer] Hour (`0..23`).
      # @param minute [Integer] Minute (`0..59`).
      # @param second [Integer] Second (`0..59`).
      # @param nanosecond [Integer] Nanosecond (`0..999_999_999`).
      # @return [Temporal]
      def local_datetime(year:, month:, day:, hour: 0, minute: 0, second: 0, nanosecond: 0)
        build_validated(
          kind: "localdatetime",
          year: year,
          month: month,
          day: day,
          hour: hour,
          minute: minute,
          second: second,
          nanosecond: nanosecond
        )
      end

      # Construct a Cypher `TIME` (time of day with a UTC offset).
      #
      # @param hour [Integer] Hour (`0..23`).
      # @param minute [Integer] Minute (`0..59`).
      # @param second [Integer] Second (`0..59`).
      # @param nanosecond [Integer] Nanosecond (`0..999_999_999`).
      # @param offset_seconds [Integer] UTC offset in seconds (default `0`).
      # @return [Temporal]
      def time(hour:, minute: 0, second: 0, nanosecond: 0, offset_seconds: 0)
        build_validated(
          kind: "time",
          hour: hour,
          minute: minute,
          second: second,
          nanosecond: nanosecond,
          offset_seconds: offset_seconds
        )
      end

      # Construct a Cypher `LOCAL TIME` (wall-clock time of day with no offset).
      #
      # @param hour [Integer] Hour (`0..23`).
      # @param minute [Integer] Minute (`0..59`).
      # @param second [Integer] Second (`0..59`).
      # @param nanosecond [Integer] Nanosecond (`0..999_999_999`).
      # @return [Temporal]
      def local_time(hour:, minute: 0, second: 0, nanosecond: 0)
        build_validated(
          kind: "localtime",
          hour: hour,
          minute: minute,
          second: second,
          nanosecond: nanosecond
        )
      end

      # @api private
      def _from_native(
        kind:,
        text:,
        hour:,
        minute:,
        second:,
        nanosecond:,
        year: nil,
        month: nil,
        day: nil,
        offset_seconds: nil,
        zone_name: nil
      )
        obj = allocate
        obj.send(
          :assign_fields,
          kind: kind,
          text: text,
          year: year,
          month: month,
          day: day,
          hour: hour,
          minute: minute,
          second: second,
          nanosecond: nanosecond,
          offset_seconds: offset_seconds,
          zone_name: zone_name
        )
        obj
      end

      private

      def build_validated(opts)
        formatted = Relate._format_temporal(opts.compact)
        _from_native(
          kind: formatted[:kind],
          text: formatted[:text],
          year: opts[:year],
          month: opts[:month],
          day: opts[:day],
          hour: opts[:hour] || 0,
          minute: opts[:minute] || 0,
          second: opts[:second] || 0,
          nanosecond: opts[:nanosecond] || 0,
          offset_seconds: formatted[:offset_seconds],
          zone_name: formatted[:zone_name]
        )
      end
    end

    # Convert a `datetime` or `localdatetime` value to a Ruby `Time`.
    #
    # For a zoned `datetime`, the returned `Time` carries the fixed UTC offset
    # (dropping the IANA zone name). For `localdatetime`, the returned `Time`
    # uses UTC offset `0`. Raises `TypeError` for `time` / `localtime` values,
    # which have no calendar date.
    #
    # @return [Time]
    # @raise [TypeError] If this temporal has no date component (`time` / `localtime`).
    def to_time
      raise TypeError, "cannot convert Relate::Temporal of kind #{@kind.inspect} to Time" if @year.nil?

      sec_with_frac = Rational((@second * 1_000_000_000) + @nanosecond, 1_000_000_000)
      Time.new(@year, @month, @day, @hour, @minute, sec_with_frac, @offset_seconds || 0)
    end

    # Compare temporal values using their canonical ISO-8601 text, matching
    # Relate's equality semantics (including zone identity).
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      other.is_a?(Temporal) && other.kind == @kind && other.text == @text
    end

    alias eql? ==

    # Hash code consistent with {#==}.
    #
    # @return [Integer]
    def hash
      [self.class, @kind, @text].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      "#<Relate::Temporal kind=#{@kind.inspect} text=#{@text.inspect}>"
    end

    private

    def assign_fields(
      kind:,
      text:,
      year:,
      month:,
      day:,
      hour:,
      minute:,
      second:,
      nanosecond:,
      offset_seconds:,
      zone_name:
    )
      @kind = kind.freeze
      @text = text.freeze
      @year = year
      @month = month
      @day = day
      @hour = hour
      @minute = minute
      @second = second
      @nanosecond = nanosecond
      @offset_seconds = offset_seconds
      @zone_name = zone_name&.freeze
    end
  end
end
