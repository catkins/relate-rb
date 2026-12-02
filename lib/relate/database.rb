# frozen_string_literal: true

module Relate
  # An open handle to a Relate graph database.
  #
  # Databases can be opened in-memory (`":memory:"`), on a persistent filesystem
  # directory (WAL + Parquet/JSON snapshot), or from a `.rl` bundle. A single
  # `Database` handle can spawn multiple independent {Connection} objects via
  # {#connect} and is safe to share across Ruby threads.
  #
  # @example Open an in-memory database with block auto-close
  #   Relate::Database.open do |db|
  #     conn = db.connect
  #     conn.query("CREATE (:Person {name: $name})", name: "Alice")
  #     puts conn.query("MATCH (p:Person) RETURN p.name AS name").single[:name]
  #   end
  #
  # @example Open a persistent database directory
  #   db = Relate::Database.open("/tmp/my-graph")
  #   conn = db.connect
  #   conn.query("CREATE (:Note {title: 'Hello'})")
  #   db.checkpoint
  #   db.close
  class Database
    private_class_method :new

    class << self
      # Open a Relate database.
      #
      # When called with a block, yields the opened database and ensures
      # {#close} is called when the block exits.
      #
      # @param path [String] `":memory:"` (default), a directory path, or a `.rl` bundle path.
      # @param read_only [Boolean] Load once and refuse writes and checkpoints (default `false`).
      # @param mode [Symbol, String, nil] Explicit open mode: `:writable`, `:read_only`,
      #   `:follow`, or `:ephemeral`. Overrides `read_only` when provided.
      # @param preview [String, Array<String, Symbol>, nil] Preview features to enable
      #   (comma-separated string or array of feature names, e.g. `"ontology"`).
      # @param safe_mode [Boolean] Refuse agent-typical dangerous statements such as
      #   unlabeled node creation or unbounded `MATCH` reads (default `false`).
      # @param durability_mode [Symbol, String, nil] Commit durability policy:
      #   `:full`, `:everysecond`, or `:snapshot`.
      # @param checkpoint_interval [Numeric, nil] Background checkpoint interval in seconds
      #   (`0` disables the timer).
      # @param logical_graph_size_limit [Integer, nil] Live graph + index cap in bytes (`0` = unlimited).
      # @param wal_payload_limit [Integer, nil] Per-commit WAL payload cap in bytes.
      # @param max_traversal_depth [Integer, nil] Maximum explicit variable-length traversal hop bound.
      # @param expression_memory_limit [Integer, nil] Per-allocation expression cap in bytes (`0` disables).
      # @param load_csv_dir [String, nil] Existing directory allowed for local `LOAD CSV`.
      # @param load_csv_max_bytes [Integer, nil] Maximum bytes read per CSV source.
      # @param wal_dir [String, nil] Custom WAL directory path (ignored for `":memory:"`).
      # @yield [db] Yields the opened database when a block is given.
      # @return [Database, Object] The opened database, or the block's return value.
      # @raise [OperationalError] If the database cannot be opened or is locked by another writer.
      # @raise [ArgumentError] If an invalid option value is passed.
      def open(
        path = ":memory:",
        read_only: false,
        mode: nil,
        preview: nil,
        safe_mode: false,
        durability_mode: nil,
        checkpoint_interval: nil,
        logical_graph_size_limit: nil,
        wal_payload_limit: nil,
        max_traversal_depth: nil,
        expression_memory_limit: nil,
        load_csv_dir: nil,
        load_csv_max_bytes: nil,
        wal_dir: nil,
        &block
      )
        opts = build_open_options(
          read_only: read_only, mode: mode, preview: preview, safe_mode: safe_mode,
          durability_mode: durability_mode, checkpoint_interval: checkpoint_interval,
          logical_graph_size_limit: logical_graph_size_limit, wal_payload_limit: wal_payload_limit,
          max_traversal_depth: max_traversal_depth, expression_memory_limit: expression_memory_limit,
          load_csv_dir: load_csv_dir, load_csv_max_bytes: load_csv_max_bytes, wal_dir: wal_dir
        )

        db = _open(path.to_s, opts)
        return db unless block

        yield_and_close(db, &block)
      end

      # @api private
      def _normalize_open_options(**)
        build_open_options(**)
      end

      private

      def yield_and_close(database)
        yield database
      ensure
        begin
          database.close
        rescue StandardError
          nil
        end
      end

      def build_open_options(
        read_only: false,
        mode: nil,
        preview: nil,
        safe_mode: false,
        durability_mode: nil,
        checkpoint_interval: nil,
        logical_graph_size_limit: nil,
        wal_payload_limit: nil,
        max_traversal_depth: nil,
        expression_memory_limit: nil,
        load_csv_dir: nil,
        load_csv_max_bytes: nil,
        wal_dir: nil
      )
        {
          read_only: read_only ? true : nil,
          mode: mode&.to_s,
          preview: normalize_preview(preview),
          safe_mode: safe_mode ? true : nil,
          durability_mode: durability_mode&.to_s,
          checkpoint_interval: checkpoint_interval&.to_f,
          logical_graph_size_limit: logical_graph_size_limit,
          wal_payload_limit: wal_payload_limit,
          max_traversal_depth: max_traversal_depth,
          expression_memory_limit: expression_memory_limit,
          load_csv_dir: load_csv_dir&.to_s,
          load_csv_max_bytes: load_csv_max_bytes,
          wal_dir: wal_dir&.to_s
        }.compact
      end

      def normalize_preview(preview)
        case preview
        when nil
          nil
        when Array
          preview.join(",")
        else
          preview.to_s
        end
      end
    end

    # Open a new {Connection} to this database.
    #
    # When called with a block, yields the connection and closes it on exit
    # (leaving this database open).
    #
    # @param namespace [String, Symbol] Initial session namespace: `"neo4j"` (default),
    #   `"system"`, or `"system_ontologies"` (requires the `ontology` preview feature).
    # @yield [conn] Yields the connection when a block is given.
    # @return [Connection, Object] The opened connection, or the block's return value.
    # @raise [ClosedError] If this database is closed.
    # @raise [OperationalError] If `namespace` is unknown or hidden.
    def connect(namespace: "neo4j")
      conn = _connect(namespace.to_s)
      return conn unless block_given?

      begin
        yield conn
      ensure
        begin
          conn.close
        rescue StandardError
          nil
        end
      end
    end

    # Force a checkpoint and recycle eligible WAL segments.
    #
    # Raises {OperationalError} on a read-only database; use {#flush} if you
    # want read-only handles to succeed as a no-op.
    #
    # @return [void]
    # @raise [ClosedError] If this database is closed.
    # @raise [OperationalError] If this database is read-only or checkpointing fails.
    def checkpoint
      _checkpoint
    end

    # Checkpoint pending changes if the database is writable (no-op for in-memory
    # and read-only databases).
    #
    # @return [void]
    # @raise [ClosedError] If this database is closed.
    def flush
      _flush
    end

    # Close this database handle, checkpointing any pending writes on persistent
    # stores. Idempotent: closing an already-closed database is a no-op.
    #
    # @return [void]
    def close
      _close
    end

    # Return whether this database handle has been closed.
    #
    # @return [Boolean]
    def closed?
      _closed?
    end

    # Return whether this database handle is currently read-only.
    #
    # @return [Boolean]
    # @raise [ClosedError] If this database is closed.
    def read_only?
      _read_only?
    end

    # Return whether this database was opened in safe mode.
    #
    # @return [Boolean]
    # @raise [ClosedError] If this database is closed.
    def safe_mode?
      _safe_mode?
    end

    # Return live graph + index memory usage and configured cap.
    #
    # @return [Hash{Symbol => Integer, nil}] Hash with `:used_bytes` and `:limit_bytes` (`nil` if unlimited).
    # @raise [ClosedError] If this database is closed.
    def memory_usage
      _memory_usage
    end

    # Return the total bytes of the latest persisted snapshot (excluding WAL).
    #
    # @return [Integer]
    # @raise [ClosedError] If this database is closed.
    def snapshot_data_bytes
      _snapshot_data_bytes
    end

    # Return a concise developer representation.
    #
    # @return [String]
    def inspect
      state = closed? ? "closed" : "open"
      "#<Relate::Database #{state}>"
    end
  end
end
