use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use magnus::prelude::*;
use magnus::{method, Error, RHash, RModule, Ruby, Value};
use relate::{
    cypher_to_value, AccessMode, Connection as RelateConnection, Database as RelateDatabase,
    Error as RelateError, Value as EngineValue,
};

use crate::convert::optional_params_to_cypher;
use crate::errors::{
    argument_error, closed_error, internal_error, map_relate_error, map_transaction_error,
};
use crate::gvl::without_gvl;
use crate::result::query_result_to_ruby;

struct ConnectionState {
    conn: RelateConnection,
    db: Arc<RelateDatabase>,
    owns_db: bool,
    access_mode: AccessMode,
}

#[magnus::wrap(class = "Relate::Connection", free_immediately, size)]
pub struct Connection {
    inner: Mutex<Option<ConnectionState>>,
}

impl Drop for Connection {
    fn drop(&mut self) {
        if let Some(mut state) = self
            .inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take()
        {
            if state.conn.in_transaction() {
                let _ = state.conn.rollback();
            }
            let owns_db = state.owns_db;
            let db = state.db;
            drop(state.conn);
            if owns_db {
                if let Err(e) = db.checkpoint_if_pending() {
                    eprintln!("relate: final checkpoint on connection drop failed: {e}");
                }
            }
        }
    }
}

enum ConnCallError {
    Closed,
    Relate(RelateError),
}

impl Connection {
    pub fn new(db: Arc<RelateDatabase>, conn: RelateConnection, owns_db: bool) -> Self {
        Self {
            inner: Mutex::new(Some(ConnectionState {
                conn,
                db,
                owns_db,
                access_mode: AccessMode::Write,
            })),
        }
    }

    fn map_conn_error(ruby: &Ruby, err: ConnCallError) -> Error {
        match err {
            ConnCallError::Closed => closed_error(ruby, "connection is closed"),
            ConnCallError::Relate(e) => map_relate_error(ruby, &e),
        }
    }

    fn map_txn_conn_error(ruby: &Ruby, err: ConnCallError) -> Error {
        match err {
            ConnCallError::Closed => closed_error(ruby, "connection is closed"),
            ConnCallError::Relate(e) => map_transaction_error(ruby, &e),
        }
    }

    fn with_state_off_gvl<T: Send>(
        &self,
        ruby: &Ruby,
        f: impl FnOnce(&mut ConnectionState) -> Result<T, RelateError>,
    ) -> Result<T, Error> {
        let inner = &self.inner;
        without_gvl(move || {
            let mut guard = inner.lock().unwrap_or_else(PoisonError::into_inner);
            let state = guard.as_mut().ok_or(ConnCallError::Closed)?;
            f(state).map_err(ConnCallError::Relate)
        })
        .map_err(|msg| internal_error(ruby, &msg))?
        .map_err(|e| Self::map_conn_error(ruby, e))
    }

    fn with_txn_off_gvl<T: Send>(
        &self,
        ruby: &Ruby,
        f: impl FnOnce(&mut ConnectionState) -> Result<T, RelateError>,
    ) -> Result<T, Error> {
        let inner = &self.inner;
        without_gvl(move || {
            let mut guard = inner.lock().unwrap_or_else(PoisonError::into_inner);
            let state = guard.as_mut().ok_or(ConnCallError::Closed)?;
            f(state).map_err(ConnCallError::Relate)
        })
        .map_err(|msg| internal_error(ruby, &msg))?
        .map_err(|e| Self::map_txn_conn_error(ruby, e))
    }

    pub fn query(
        ruby: &Ruby,
        rb_self: &Self,
        cypher: String,
        params: Option<Value>,
    ) -> Result<RHash, Error> {
        let cypher_params = optional_params_to_cypher(ruby, params)?;
        let engine_result = rb_self.with_state_off_gvl(ruby, |state| {
            let engine_params = cypher_params
                .into_iter()
                .map(|(k, v)| (k, cypher_to_value(&v)))
                .collect();
            state.conn.query_with_params(&cypher, engine_params)
        })?;
        query_result_to_ruby(ruby, engine_result)
    }

    pub fn begin(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        rb_self.with_txn_off_gvl(ruby, |state| state.conn.begin())
    }

    pub fn commit(ruby: &Ruby, rb_self: &Self) -> Result<Option<String>, Error> {
        rb_self.with_txn_off_gvl(ruby, |state| state.conn.commit())
    }

    pub fn rollback(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        rb_self.with_txn_off_gvl(ruby, |state| state.conn.rollback())
    }

    pub fn in_transaction(ruby: &Ruby, rb_self: &Self) -> Result<bool, Error> {
        let guard = rb_self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let state = guard
            .as_ref()
            .ok_or_else(|| closed_error(ruby, "connection is closed"))?;
        Ok(state.conn.in_transaction())
    }

    pub fn namespace(ruby: &Ruby, rb_self: &Self) -> Result<String, Error> {
        let guard = rb_self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let state = guard
            .as_ref()
            .ok_or_else(|| closed_error(ruby, "connection is closed"))?;
        Ok(state.conn.namespace().to_string())
    }

    pub fn set_namespace(ruby: &Ruby, rb_self: &Self, name: String) -> Result<(), Error> {
        rb_self.with_state_off_gvl(ruby, |state| state.conn.set_namespace(&name))
    }

    pub fn access_mode(ruby: &Ruby, rb_self: &Self) -> Result<String, Error> {
        let guard = rb_self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let state = guard
            .as_ref()
            .ok_or_else(|| closed_error(ruby, "connection is closed"))?;
        let mode = match state.access_mode {
            AccessMode::Read => "read",
            AccessMode::Write => "write",
        };
        Ok(mode.to_string())
    }

    pub fn set_access_mode(ruby: &Ruby, rb_self: &Self, mode: String) -> Result<(), Error> {
        let parsed = match mode.trim().to_ascii_lowercase().as_str() {
            "read" => AccessMode::Read,
            "write" => AccessMode::Write,
            other => {
                return Err(argument_error(
                    ruby,
                    &format!("invalid access_mode {other:?} (expected :read or :write)"),
                ))
            }
        };
        let mut guard = rb_self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let state = guard
            .as_mut()
            .ok_or_else(|| closed_error(ruby, "connection is closed"))?;
        state.conn.set_access_mode(parsed);
        state.access_mode = parsed;
        Ok(())
    }

    pub fn statement_timeout(ruby: &Ruby, rb_self: &Self) -> Result<Option<f64>, Error> {
        let guard = rb_self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let state = guard
            .as_ref()
            .ok_or_else(|| closed_error(ruby, "connection is closed"))?;
        Ok(state.conn.statement_timeout().map(|d| d.as_secs_f64()))
    }

    pub fn set_statement_timeout(
        ruby: &Ruby,
        rb_self: &Self,
        seconds: Option<f64>,
    ) -> Result<(), Error> {
        let limit = match seconds {
            None => None,
            Some(s) if s.is_finite() && s >= 0.0 => {
                let d = Duration::try_from_secs_f64(s)
                    .map_err(|_| argument_error(ruby, "statement_timeout is out of range"))?;
                (!d.is_zero()).then_some(d)
            }
            Some(_) => {
                return Err(argument_error(
                    ruby,
                    "statement_timeout must be a non-negative finite number of seconds or nil",
                ))
            }
        };
        let mut guard = rb_self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let state = guard
            .as_mut()
            .ok_or_else(|| closed_error(ruby, "connection is closed"))?;
        state.conn.set_statement_timeout(limit);
        Ok(())
    }

    pub fn flush(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        rb_self.with_state_off_gvl(ruby, |state| state.db.checkpoint_if_writable())
    }

    pub fn close(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        let inner = &rb_self.inner;
        let outcome = without_gvl(move || {
            let Some(mut state) = inner
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .take()
            else {
                return Ok(());
            };
            let mut first_err: Option<RelateError> = None;
            if state.conn.in_transaction() {
                if let Err(e) = state.conn.rollback() {
                    first_err = Some(e);
                }
            }
            let owns_db = state.owns_db;
            let db = state.db;
            drop(state.conn);
            if owns_db {
                if let Err(e) = db.checkpoint_if_pending() {
                    if first_err.is_none() {
                        first_err = Some(e);
                    }
                }
            }
            drop(db);
            match first_err {
                Some(e) => Err(e),
                None => Ok(()),
            }
        })
        .map_err(|msg| internal_error(ruby, &msg))?;

        outcome.map_err(|e| map_relate_error(ruby, &e))
    }

    pub fn is_closed(&self) -> bool {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_none()
    }

    pub fn node_count(ruby: &Ruby, rb_self: &Self) -> Result<u64, Error> {
        rb_self.scalar_count(ruby, "MATCH (n) RETURN count(n) AS count")
    }

    pub fn relationship_count(ruby: &Ruby, rb_self: &Self) -> Result<u64, Error> {
        rb_self.scalar_count(ruby, "MATCH ()-[r]->() RETURN count(r) AS count")
    }

    pub fn labels(ruby: &Ruby, rb_self: &Self) -> Result<Vec<String>, Error> {
        rb_self.string_column(
            ruby,
            "CALL db.labels() YIELD label RETURN label ORDER BY label",
        )
    }

    pub fn relationship_types(ruby: &Ruby, rb_self: &Self) -> Result<Vec<String>, Error> {
        rb_self.string_column(
            ruby,
            "CALL db.relationshipTypes() YIELD relationshipType RETURN relationshipType ORDER BY relationshipType",
        )
    }

    fn scalar_count(&self, ruby: &Ruby, query: &str) -> Result<u64, Error> {
        let result = self.with_state_off_gvl(ruby, |state| state.conn.query(query))?;
        match result.rows.first().and_then(|row| row.first()) {
            Some(EngineValue::Int(v)) => u64::try_from(*v)
                .map_err(|_| internal_error(ruby, "count query returned a negative value")),
            _ => Err(internal_error(
                ruby,
                "count query returned an unexpected value",
            )),
        }
    }

    fn string_column(&self, ruby: &Ruby, query: &str) -> Result<Vec<String>, Error> {
        let result = self.with_state_off_gvl(ruby, |state| state.conn.query(query))?;
        result
            .rows
            .iter()
            .map(|row| match row.first() {
                Some(EngineValue::String(s)) => Ok(String::from(&**s)),
                _ => Err(internal_error(
                    ruby,
                    "introspection query returned an unexpected value",
                )),
            })
            .collect()
    }
}

pub fn define_connection_class(ruby: &Ruby, module: &RModule) -> Result<(), Error> {
    let class = module.define_class("Connection", ruby.class_object())?;

    class.define_method("_query", method!(Connection::query, 2))?;
    class.define_method("_begin", method!(Connection::begin, 0))?;
    class.define_method("_commit", method!(Connection::commit, 0))?;
    class.define_method("_rollback", method!(Connection::rollback, 0))?;
    class.define_method("_in_transaction?", method!(Connection::in_transaction, 0))?;
    class.define_method("_namespace", method!(Connection::namespace, 0))?;
    class.define_method("_set_namespace", method!(Connection::set_namespace, 1))?;
    class.define_method("_access_mode", method!(Connection::access_mode, 0))?;
    class.define_method("_set_access_mode", method!(Connection::set_access_mode, 1))?;
    class.define_method(
        "_statement_timeout",
        method!(Connection::statement_timeout, 0),
    )?;
    class.define_method(
        "_set_statement_timeout",
        method!(Connection::set_statement_timeout, 1),
    )?;
    class.define_method("_flush", method!(Connection::flush, 0))?;
    class.define_method("_close", method!(Connection::close, 0))?;
    class.define_method("_closed?", method!(Connection::is_closed, 0))?;
    class.define_method("_node_count", method!(Connection::node_count, 0))?;
    class.define_method(
        "_relationship_count",
        method!(Connection::relationship_count, 0),
    )?;
    class.define_method("_labels", method!(Connection::labels, 0))?;
    class.define_method(
        "_relationship_types",
        method!(Connection::relationship_types, 0),
    )?;

    Ok(())
}
