# frozen_string_literal: true

module Relate
  # A single result row returned by a Cypher query.
  #
  # Columns preserve the statement's `RETURN` order and can be accessed by
  # String name (`row["p.name"]`), Symbol name (`row[:name]`), integer index
  # (`row[0]`), or read-only attribute method (`row.name`) when the column
  # alias is a valid Ruby identifier.
  #
  # @example Access columns in multiple styles
  #   row = conn.query("MATCH (p:Person) RETURN p.name AS name, p.age AS age").single
  #   row["name"]  # => "Alice"
  #   row[:name]   # => "Alice"
  #   row[0]       # => "Alice"
  #   row.name     # => "Alice"
  #   row.to_h     # => {"name" => "Alice", "age" => 30}
  class Record
    include Enumerable

    # Create a new Record.
    #
    # @param columns [Array<String>] Column names in `RETURN` order.
    # @param values [Hash{String => Object}] Column values keyed by column name.
    def initialize(columns, values)
      @columns = columns.dup.freeze
      @values = values
    end

    # Look up a value by column name (String or Symbol) or positional index (Integer).
    #
    # @param key [String, Symbol, Integer] Column name or 0-based index.
    # @return [Object, nil] Column value, or `nil` if the key/index is out of bounds.
    def [](key)
      case key
      when Integer
        col = @columns[key]
        col ? @values[col] : nil
      when Symbol
        @values[key.to_s]
      else
        @values[key]
      end
    end

    # Look up a value by column name or positional index, raising `KeyError` or
    # `IndexError` if missing unless a default or block is given.
    #
    # @param key [String, Symbol, Integer] Column name or 0-based index.
    # @param args [Array] Optional default value.
    # @yield [key] Optional fallback block.
    # @return [Object] Column value or fallback.
    def fetch(key, *args, &)
      case key
      when Integer
        fetch_by_index(key, args, &)
      when Symbol
        @values.fetch(key.to_s, *args, &)
      else
        @values.fetch(key, *args, &)
      end
    end

    # Return whether this record contains the given column name.
    #
    # @param key [String, Symbol] Column name.
    # @return [Boolean]
    def key?(key)
      @values.key?(key.is_a?(Symbol) ? key.to_s : key)
    end

    alias include? key?

    # Return column names in `RETURN` order.
    #
    # @return [Array<String>]
    def keys
      @columns.dup
    end

    alias columns keys

    # Return column values in `RETURN` order.
    #
    # @return [Array<Object>]
    def values
      @columns.map { |col| @values[col] }
    end

    # Iterate over `[column, value]` pairs in `RETURN` order.
    #
    # @yield [column, value] Yields each column name and its value.
    # @return [Enumerator, self]
    def each(&)
      return enum_for(:each) unless block_given?

      @columns.each { |col| yield col, @values[col] }
      self
    end

    # Return the number of columns in this record.
    #
    # @return [Integer]
    def size
      @columns.length
    end

    alias length size

    # Return whether this record has no columns.
    #
    # @return [Boolean]
    def empty?
      @columns.empty?
    end

    # Return a plain Hash copy of the row in `RETURN` order, keeping rich
    # Relate value objects ({Node}, {Relationship}, {Path}, etc.) intact.
    #
    # @return [Hash{String => Object}]
    def to_h
      @columns.to_h { |col| [col, @values[col]] }
    end

    # Return a plain Hash copy of the row converted in the Neo4j driver's
    # `data()` style: nodes and relationships become property Hashes and paths
    # become alternating node-properties / relationship-type Arrays.
    #
    # @return [Hash{String => Object}]
    def data
      ValueCopy.to_data(to_h)
    end

    # Return a JSON-ready Hash copy of the row preserving ids, element ids,
    # labels, types, and relationship endpoints on all graph entities.
    #
    # @return [Hash{String => Object}]
    def to_dict
      ValueCopy.to_dict(to_h)
    end

    # Compare records by their ordered column values. Also compares equal to a
    # plain Hash with matching string keys and values for convenience.
    #
    # @param other [Object] Value to compare against.
    # @return [Boolean]
    def ==(other)
      case other
      when Record
        @columns == other.keys && to_h == other.to_h
      when Hash
        to_h == other
      else
        false
      end
    end

    alias eql? ==

    # Hash code consistent with {#==}.
    #
    # @return [Integer]
    def hash
      [self.class, @columns, to_h].hash
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      pairs = @columns.map { |col| "#{col.inspect}=>#{@values[col].inspect}" }.join(", ")
      "#<Relate::Record {#{pairs}}>"
    end

    private

    def fetch_by_index(index, args)
      raise ArgumentError, "wrong number of arguments (given #{args.length + 1}, expected 1..2)" if args.length > 1
      return @values[@columns[index]] if index >= -@columns.length && index < @columns.length
      return yield(index) if block_given?
      return args.first unless args.empty?

      raise IndexError, "index #{index} outside of record bounds"
    end

    def method_missing(name, *args, &)
      key = name.to_s
      return @values[key] if args.empty? && !block_given? && @values.key?(key)

      super
    end

    def respond_to_missing?(name, include_private = false)
      @values.key?(name.to_s) || super
    end
  end
end
