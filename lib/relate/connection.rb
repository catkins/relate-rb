# frozen_string_literal: true

module Relate
  # A session connection to a Relate {Database}.
  #
  # Connections execute Cypher statements via {#query} (or {#execute}), manage
  # explicit transactions via {#transaction} or {#begin}/{#commit}/{#rollback},
  # and carry per-session settings including {#namespace}, {#access_mode}, and
  # {#statement_timeout}.
  #
  # By default every statement runs in auto-commit mode. Calling {#transaction}
  # or {#begin} groups statements into an atomic transaction with snapshot
  # isolation.
  #
  # @example Execute parameterized queries
  #   Relate.connect do |conn|
  #     conn.query("CREATE (:Person {name: $name, age: $age})", name: "Alice", age: 30)
  #     row = conn.query("MATCH (p:Person) RETURN p.name AS name, p.age AS age").single
  #     puts "#{row[:name]} is #{row[:age]}"
  #   end
  class Connection
    private_class_method :new

    # Execute a Cypher statement and return a materialized {Result}.
    #
    # Parameters may be supplied either as a single Hash positional argument
    # (`conn.query("... $name ...", { name: "Alice" })`) or as Ruby keyword
    # arguments (`conn.query("... $name ...", name: "Alice")`). Both String
    # and Symbol parameter keys are accepted.
    #
    # @param cypher [String] Cypher statement to execute.
    # @param params [Hash, nil] Optional parameter hash (String or Symbol keys).
    # @param kw_params [Hash] Optional keyword parameters (cannot be combined with a non-nil `params` Hash).
    # @return [Result] Materialized query result.
    # @raise [ClosedError] If the connection is closed.
    # @raise [SyntaxError] If the statement fails parsing or static checks.
    # @raise [ParameterError] If required parameters are missing or parameter types/keys are invalid.
    # @raise [DataError] If a value overflows 64-bit integer range, contains a cycle, or fails type checks.
    # @raise [ConstraintError] If a uniqueness/existence/detach constraint is violated.
    # @raise [TimeoutError] If the statement exceeds {#statement_timeout}.
    # @raise [OperationalError] If writing under `:read` access mode or on a read-only database.
    def query(cypher, params = nil, **kw_params)
      resolved = resolve_params(params, kw_params)
      raw = _query(cypher.to_s, resolved)
      Result._from_native(raw)
    end

    alias execute query

    # Execute a Cypher statement once for each parameter Hash in `params_list`.
    #
    # Returns the {Result} of the final execution, or an empty {Result} if
    # `params_list` is empty.
    #
    # @param cypher [String] Cypher statement to execute.
    # @param params_list [Enumerable<Hash>] Sequence of parameter Hashes.
    # @return [Result] Result of the final execution (or an empty Result).
    def query_many(cypher, params_list)
      last_result = nil
      params_list.each do |params|
        last_result = query(cypher, params)
      end
      last_result || Result._empty
    end

    alias executemany query_many

    # Execute a block inside an explicit transaction.
    #
    # Begins a transaction, yields `self`, and commits automatically when the
    # block returns normally (unless the block already called {#commit} or
    # {#rollback}). If the block raises any exception, rolls back the open
    # transaction before re-raising.
    #
    # @yield [conn] Yields this connection inside the open transaction.
    # @return [Object] The return value of the block.
    # @raise [ClosedError] If the connection is closed.
    # @raise [TransactionError] If a transaction is already open or commit conflicts.
    #
    # @example Atomic multi-statement transaction
    #   conn.transaction do |tx|
    #     tx.query("CREATE (:Person {name: 'Alice'})")
    #     tx.query("CREATE (:Person {name: 'Bob'})")
    #   end
    def transaction
      raise ArgumentError, "block required for transaction" unless block_given?

      begin_transaction
      result = yield self
      commit if in_transaction?
      result
    rescue StandardError
      begin
        rollback if !closed? && in_transaction?
      rescue StandardError
        nil
      end
      raise
    end

    # Begin an explicit transaction.
    #
    # @return [void]
    # @raise [ClosedError] If the connection is closed.
    # @raise [TransactionError] If a transaction is already open.
    def begin_transaction
      _begin
    end

    alias begin begin_transaction

    # Commit the active explicit transaction.
    #
    # Returns the transaction's commit bookmark (e.g. `"relate:1"`), or `nil`
    # when the transaction committed no writes.
    #
    # @return [String, nil] Commit bookmark, or `nil` if nothing was written.
    # @raise [ClosedError] If the connection is closed.
    # @raise [TransactionError] If no transaction is open or commit fails (check `#retryable?`).
    def commit
      _commit
    end

    # Roll back the active explicit transaction, discarding all staged writes.
    #
    # @return [void]
    # @raise [ClosedError] If the connection is closed.
    # @raise [TransactionError] If no transaction is open.
    def rollback
      _rollback
    end

    # Return whether an explicit transaction is currently open on this connection.
    #
    # @return [Boolean]
    # @raise [ClosedError] If the connection is closed.
    def in_transaction?
      _in_transaction?
    end

    # Return the active session namespace (`"neo4j"`, `"system"`, or `"system_ontologies"`).
    #
    # @return [String]
    # @raise [ClosedError] If the connection is closed.
    def namespace
      _namespace
    end

    # Change the session namespace between transactions (case-insensitive).
    #
    # @param name [String, Symbol] Target namespace (`"neo4j"`, `"system"`, or `"system_ontologies"`).
    # @return [void]
    # @raise [ClosedError] If the connection is closed.
    # @raise [OperationalError] If `name` is unknown or hidden, or a transaction is open.
    def namespace=(name)
      _set_namespace(name.to_s)
    end

    alias set_namespace namespace=

    # Return the connection's access mode (`:read` or `:write`).
    #
    # @return [Symbol] `:read` or `:write`.
    # @raise [ClosedError] If the connection is closed.
    def access_mode
      _access_mode.to_sym
    end

    # Set the connection's access mode (`:read` or `:write`).
    #
    # In `:read` mode, Relate refuses any write or schema statement at plan time
    # with {OperationalError} before any work executes.
    #
    # @param mode [Symbol, String] `:read` or `:write`.
    # @return [void]
    # @raise [ClosedError] If the connection is closed.
    # @raise [ArgumentError] If `mode` is not `:read` or `:write`.
    def access_mode=(mode)
      _set_access_mode(mode.to_s)
    end

    alias set_access_mode access_mode=

    # Return the per-statement timeout in seconds, or `nil` when unbounded.
    #
    # @return [Float, nil]
    # @raise [ClosedError] If the connection is closed.
    def statement_timeout
      _statement_timeout
    end

    # Set the per-statement timeout in seconds.
    #
    # Pass `nil` or `0` to clear the bound. A statement exceeding this limit is
    # cancelled and raises {TimeoutError}; the connection remains usable.
    #
    # @param seconds [Numeric, nil] Non-negative finite timeout in seconds, or `nil`.
    # @return [void]
    # @raise [ClosedError] If the connection is closed.
    # @raise [ArgumentError] If `seconds` is negative, NaN, infinite, or non-numeric.
    def statement_timeout=(seconds)
      if seconds.nil?
        _set_statement_timeout(nil)
      elsif seconds.is_a?(Numeric)
        _set_statement_timeout(seconds.to_f)
      else
        raise ArgumentError, "statement_timeout must be a non-negative Numeric or nil"
      end
    end

    alias set_statement_timeout statement_timeout=

    # Checkpoint pending changes on the backing database (no-op for in-memory
    # and read-only databases).
    #
    # @return [void]
    # @raise [ClosedError] If the connection is closed.
    def flush
      _flush
    end

    alias checkpoint flush

    # Close this connection.
    #
    # Any open transaction is rolled back first. If this connection owns its
    # backing database (opened via {Relate.connect}), pending persistent changes
    # are checkpointed and the database handle is released. Idempotent.
    #
    # @return [void]
    def close
      _close
    end

    # Return whether this connection has been closed.
    #
    # @return [Boolean]
    def closed?
      _closed?
    end

    # Return the total number of nodes visible in the current namespace.
    #
    # @return [Integer]
    # @raise [ClosedError] If the connection is closed.
    def node_count
      _node_count
    end

    # Return the total number of relationships visible in the current namespace.
    #
    # @return [Integer]
    # @raise [ClosedError] If the connection is closed.
    def relationship_count
      _relationship_count
    end

    # Return all node labels in sorted order.
    #
    # @return [Array<String>]
    # @raise [ClosedError] If the connection is closed.
    def labels
      _labels
    end

    # Return all relationship types in sorted order.
    #
    # @return [Array<String>]
    # @raise [ClosedError] If the connection is closed.
    def relationship_types
      _relationship_types
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      if closed?
        "#<Relate::Connection closed>"
      else
        "#<Relate::Connection namespace=#{namespace.inspect} access_mode=#{access_mode.inspect}>"
      end
    end

    private

    def resolve_params(params, kw_params)
      if !params.nil? && !kw_params.empty?
        raise ArgumentError, "pass query parameters either as a Hash or as keyword arguments, not both"
      end

      kw_params.empty? ? params : kw_params
    end
  end
end
