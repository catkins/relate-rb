# frozen_string_literal: true

module Relate
  # Base class for all Relate errors.
  #
  # Engine-originated errors carry the classification fields produced by
  # Relate's error tables (`kind`, `tck_class`, `code`, `gql_status`, `stage`,
  # and `retryable?`) so callers can branch on structured metadata rather than
  # matching error message strings.
  class Error < StandardError
    # @return [String, nil] Machine-readable binding error kind (e.g. `"SyntaxError"`,
    #   `"ConstraintViolation"`, `"WriteConflict"`, `"StatementTimeout"`, `"ConnectionClosed"`).
    attr_reader :kind

    # @return [String, nil] OpenCypher TCK error class (e.g. `"SyntaxError"`, `"TypeError"`),
    #   or `nil` for client/binding-level refusals.
    attr_reader :tck_class

    # @return [String, nil] Neo4j status code (e.g. `"Neo.ClientError.Statement.SyntaxError"`),
    #   or `nil` if the error did not originate from engine classification.
    attr_reader :code

    alias neo4j_code code

    # @return [String, nil] GQLSTATUS code (e.g. `"42001"`, `"22G03"`), or `nil`.
    attr_reader :gql_status

    # @return [String, nil] Execution stage where the failure occurred:
    #   `"compile"`, `"runtime"`, `"internal"`, or `nil`.
    attr_reader :stage

    # Create a new Relate error.
    #
    # @param message [String, nil] Human-readable error message.
    # @param kind [String, nil] Binding error kind.
    # @param tck_class [String, nil] OpenCypher TCK error class.
    # @param code [String, nil] Neo4j status code.
    # @param gql_status [String, nil] GQLSTATUS code.
    # @param stage [String, nil] Failure stage (`"compile"`, `"runtime"`, or `"internal"`).
    # @param retryable [Boolean] Whether retrying the operation/transaction can succeed.
    def initialize(
      message = nil,
      kind: nil,
      tck_class: nil,
      code: nil,
      gql_status: nil,
      stage: nil,
      retryable: false
    )
      @kind = kind
      @tck_class = tck_class
      @code = code
      @gql_status = gql_status
      @stage = stage
      @retryable = retryable == true
      super(message)
    end

    # Whether the engine classifies this failure as transient and safe to retry
    # (for example, a write-write transaction conflict).
    #
    # @return [Boolean] `true` if retrying can succeed, `false` otherwise.
    def retryable?
      @retryable
    end

    alias retriable? retryable?
  end

  # Base class for errors originating from the Relate database engine.
  class DatabaseError < Error; end

  # Raised when a Cypher statement fails parsing or static compile-time checks.
  class SyntaxError < DatabaseError; end

  # Raised for missing Cypher parameters or invalid parameter shapes, keys, or value types.
  class ParameterError < DatabaseError; end

  # Raised for data/type errors such as integer overflow, arithmetic failures,
  # invalid UTF-8, or cyclic/over-nested parameter structures.
  class DataError < DatabaseError; end

  # Raised when a graph integrity constraint is violated (uniqueness, node key,
  # property existence, or deleting a connected node without `DETACH`).
  class ConstraintError < DatabaseError; end

  # Raised for operational database failures such as open/storage errors, unknown
  # namespaces, or writing to a read-only database or read-mode connection.
  class OperationalError < DatabaseError; end

  # Raised when a statement exceeds the connection's configured `statement_timeout`.
  class TimeoutError < OperationalError; end

  # Raised for transaction lifecycle errors and write-write conflicts.
  # Check {#retryable?} to determine whether the transaction should be retried.
  class TransactionError < OperationalError; end

  # Raised when attempting an operation on a closed {Database} or {Connection}.
  class ClosedError < OperationalError; end

  # Raised when calling an unknown or misused Cypher procedure.
  class ProcedureError < DatabaseError; end

  # Raised when invoking an administration command or feature not supported by Relate.
  class NotSupportedError < DatabaseError; end

  # Raised for unexpected internal engine or binding invariant failures.
  class InternalError < DatabaseError; end

  # Raised by {Result#single} when a result contains zero or more than one row.
  class ResultNotSingleError < Error
    # @return [Integer] Actual number of rows in the result.
    attr_reader :row_count

    # Create a new ResultNotSingleError.
    #
    # @param row_count [Integer] Actual row count observed.
    def initialize(row_count)
      @row_count = row_count
      super("expected exactly one row, got #{row_count}")
    end
  end
end
