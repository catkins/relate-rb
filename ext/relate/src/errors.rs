use magnus::prelude::*;
use magnus::{Error, Exception, RModule, Ruby, Value};
use relate::{binding_error_metadata, error_info, Error as RelateError, ErrorInfo};

/// Map a typed [`RelateError`] to the corresponding `Relate::*Error` Ruby exception,
/// preserving the engine's `kind`, `tck_class`, `code`, `gql_status`, `stage`, and `retryable`.
pub fn map_relate_error(ruby: &Ruby, err: &RelateError) -> Error {
    let (kind, tck_class) = binding_error_metadata(err);
    let info = error_info(err);
    let message = err.to_string();
    let class_name = exception_class_name(kind, tck_class);
    build_exception(ruby, class_name, &message, Some(kind), non_empty(tck_class), Some(info))
}

/// Map a typed [`RelateError`] from transaction lifecycle calls (`begin`, `commit`,
/// `rollback`) so transaction state errors surface as `Relate::TransactionError`
/// while preserving more specific classes like `Relate::ConstraintError` and `Relate::InternalError`.
pub fn map_transaction_error(ruby: &Ruby, err: &RelateError) -> Error {
    let (kind, tck_class) = binding_error_metadata(err);
    let info = error_info(err);
    let message = err.to_string();
    let class_name = match exception_class_name(kind, tck_class) {
        "OperationalError" | "DatabaseError" => "TransactionError",
        specific => specific,
    };
    build_exception(ruby, class_name, &message, Some(kind), non_empty(tck_class), Some(info))
}

/// Build a `Relate::ClosedError` for operations on a closed database or connection.
pub fn closed_error(ruby: &Ruby, message: &str) -> Error {
    build_exception(
        ruby,
        "ClosedError",
        message,
        Some("ConnectionClosed"),
        None,
        None,
    )
}

/// Build a `Relate::ParameterError` for invalid Cypher parameter shapes, keys, or types.
pub fn parameter_error(ruby: &Ruby, message: &str) -> Error {
    build_exception(
        ruby,
        "ParameterError",
        message,
        Some("InvalidParameter"),
        None,
        None,
    )
}

/// Build a `Relate::DataError` for out-of-range integers, invalid values, or cycles/depth overflow.
pub fn data_error(ruby: &Ruby, message: &str) -> Error {
    build_exception(ruby, "DataError", message, Some("DataError"), None, None)
}

/// Build a `Relate::InternalError` for unexpected engine/binding invariant failures.
pub fn internal_error(ruby: &Ruby, message: &str) -> Error {
    build_exception(
        ruby,
        "InternalError",
        message,
        Some("InternalError"),
        None,
        None,
    )
}

/// Build a Ruby `ArgumentError` for invalid Ruby-side method options.
pub fn argument_error(ruby: &Ruby, message: &str) -> Error {
    Error::new(ruby.exception_arg_error(), message.to_string())
}

fn non_empty(s: &str) -> Option<&str> {
    if s.is_empty() {
        None
    } else {
        Some(s)
    }
}

fn exception_class_name(kind: &str, tck_class: &str) -> &'static str {
    match kind {
        "ConstraintViolation" | "DeleteConnectedNode" => "ConstraintError",
        "InternalError" => "InternalError",
        "DataException" | "DataError" => "DataError",
        "SyntaxError" | "MergeReadOwnWrites" => "SyntaxError",
        "ParameterMissing" => "ParameterError",
        "ConnectionClosed" => "ClosedError",
        "ProcedureError" | "ProcedureNotFound" => "ProcedureError",
        "StatementTimeout" => "TimeoutError",
        "TransactionError" | "WriteConflict" => "TransactionError",
        "UnsupportedAdministrationCommand" => "NotSupportedError",
        "EntityNotFound"
        | "DeletedEntityAccess"
        | "DatabaseNotFound"
        | "WriteOnReadOnlyAccessDatabase"
        | "AccessMode"
        | "StorageError" => "OperationalError",
        _ => match tck_class {
            "SyntaxError" => "SyntaxError",
            "ParameterMissing" => "ParameterError",
            "TypeError" | "ArgumentError" => "DataError",
            "ConstraintVerificationFailed" => "ConstraintError",
            "ProcedureError" => "ProcedureError",
            "EntityNotFound" | "SemanticError" => "OperationalError",
            _ => "DatabaseError",
        },
    }
}

fn build_exception(
    ruby: &Ruby,
    class_name: &str,
    message: &str,
    kind: Option<&str>,
    tck_class: Option<&str>,
    info: Option<ErrorInfo>,
) -> Error {
    let result: Result<Exception, Error> = (|| {
        let relate_mod: RModule = ruby.class_object().const_get("Relate")?;
        let exc_class: Value = relate_mod.const_get(class_name)?;
        let kwargs = ruby.hash_new();
        if let Some(k) = kind {
            kwargs.aset(ruby.to_symbol("kind"), k)?;
        }
        if let Some(tc) = tck_class {
            kwargs.aset(ruby.to_symbol("tck_class"), tc)?;
        }
        if let Some(i) = info {
            kwargs.aset(ruby.to_symbol("code"), i.neo4j_code)?;
            kwargs.aset(ruby.to_symbol("gql_status"), i.gql_status)?;
            kwargs.aset(ruby.to_symbol("stage"), i.stage.as_str())?;
            kwargs.aset(ruby.to_symbol("retryable"), i.retryable)?;
        }
        exc_class.funcall("new", (message, magnus::KwArgs(kwargs)))
    })();

    match result {
        Ok(exc) => Error::from(exc),
        Err(_) => Error::new(ruby.exception_runtime_error(), message.to_string()),
    }
}
