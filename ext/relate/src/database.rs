use std::path::PathBuf;
use std::str::FromStr;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use magnus::prelude::*;
use magnus::{function, method, Error, RHash, RModule, Ruby};
use relate::{
    Database as RelateDatabase, DurabilityMode, OpenMode, OpenOptions, PreviewFeatures,
};

use crate::connection::Connection;
use crate::convert::get_optional_sym;
use crate::errors::{argument_error, closed_error, internal_error, map_relate_error};
use crate::gvl::without_gvl;

#[magnus::wrap(class = "Relate::Database", free_immediately, size)]
pub struct Database {
    inner: Mutex<Option<Arc<RelateDatabase>>>,
}

impl Drop for Database {
    fn drop(&mut self) {
        if let Some(db) = self
            .inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take()
        {
            if let Err(e) = db.checkpoint_if_pending() {
                eprintln!("relate: final checkpoint on drop failed: {e}");
            }
        }
    }
}

impl Database {
    fn open_options_from_kwargs(ruby: &Ruby, kwargs: &RHash) -> Result<OpenOptions, Error> {
        let read_only = get_optional_sym::<bool>(ruby, kwargs, "read_only")?.unwrap_or(false);
        let mode_str = get_optional_sym::<String>(ruby, kwargs, "mode")?;
        let mode = match (read_only, mode_str.as_deref()) {
            (true, Some("writable")) => {
                return Err(argument_error(
                    ruby,
                    "cannot combine read_only: true with mode: :writable",
                ))
            }
            (true, None) => OpenMode::ReadOnly,
            (_, Some("writable")) => OpenMode::Writable,
            (_, Some("read_only" | "readonly")) => OpenMode::ReadOnly,
            (_, Some("follow")) => OpenMode::Follow,
            (_, Some("ephemeral")) => OpenMode::Ephemeral,
            (_, Some(other)) => {
                return Err(argument_error(
                    ruby,
                    &format!(
                        "invalid open mode {other:?} (expected :writable, :read_only, :follow, or :ephemeral)"
                    ),
                ))
            }
            (false, None) => OpenMode::Writable,
        };

        let preview_raw = get_optional_sym::<String>(ruby, kwargs, "preview")?;
        let preview = PreviewFeatures::parse_optional("preview", preview_raw.as_deref())
            .map_err(|e| map_relate_error(ruby, &e))?;

        let safe_mode = get_optional_sym::<bool>(ruby, kwargs, "safe_mode")?.unwrap_or(false);

        let durability_mode = match get_optional_sym::<String>(ruby, kwargs, "durability_mode")? {
            Some(raw) => Some(
                DurabilityMode::from_str(&raw).map_err(|e| map_relate_error(ruby, &e))?,
            ),
            None => None,
        };

        let checkpoint_interval =
            match get_optional_sym::<f64>(ruby, kwargs, "checkpoint_interval")? {
                Some(secs) if secs.is_finite() && secs >= 0.0 => {
                    Some(Duration::try_from_secs_f64(secs).map_err(|_| {
                        argument_error(ruby, "checkpoint_interval is out of range")
                    })?)
                }
                Some(_) => {
                    return Err(argument_error(
                        ruby,
                        "checkpoint_interval must be a non-negative finite number of seconds",
                    ))
                }
                None => None,
            };

        let logical_graph_size_limit =
            get_optional_sym::<u64>(ruby, kwargs, "logical_graph_size_limit")?;
        let wal_payload_limit = get_optional_sym::<u64>(ruby, kwargs, "wal_payload_limit")?;
        let max_traversal_depth = get_optional_sym::<u32>(ruby, kwargs, "max_traversal_depth")?;
        let expression_memory_limit =
            get_optional_sym::<u64>(ruby, kwargs, "expression_memory_limit")?;
        let load_csv_dir = get_optional_sym::<String>(ruby, kwargs, "load_csv_dir")?.map(PathBuf::from);
        let load_csv_max_bytes = get_optional_sym::<u64>(ruby, kwargs, "load_csv_max_bytes")?;
        let wal_dir = get_optional_sym::<String>(ruby, kwargs, "wal_dir")?.map(PathBuf::from);

        Ok(OpenOptions {
            mode,
            preview,
            safe_mode,
            durability_mode,
            checkpoint_interval,
            logical_graph_size_limit,
            wal_payload_limit,
            max_traversal_depth,
            expression_memory_limit,
            load_csv_dir,
            load_csv_max_bytes,
            wal_dir,
            ..OpenOptions::default()
        })
    }

    fn live_db(&self, ruby: &Ruby) -> Result<Arc<RelateDatabase>, Error> {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        guard
            .as_ref()
            .cloned()
            .ok_or_else(|| closed_error(ruby, "database is closed"))
    }

    pub fn open(ruby: &Ruby, path: String, kwargs: RHash) -> Result<Self, Error> {
        let options = Self::open_options_from_kwargs(ruby, &kwargs)?;
        let opened = without_gvl(move || RelateDatabase::open_with(&path, options))
            .map_err(|msg| internal_error(ruby, &msg))?
            .map_err(|e| map_relate_error(ruby, &e))?;
        Ok(Self {
            inner: Mutex::new(Some(Arc::new(opened))),
        })
    }

    pub fn open_and_connect(
        ruby: &Ruby,
        path: String,
        namespace: String,
        kwargs: RHash,
    ) -> Result<Connection, Error> {
        let options = Self::open_options_from_kwargs(ruby, &kwargs)?;
        let (db, conn) = without_gvl(move || {
            let db = Arc::new(RelateDatabase::open_with(&path, options)?);
            let conn = db.connect_namespace(&namespace)?;
            Ok::<_, relate::Error>((db, conn))
        })
        .map_err(|msg| internal_error(ruby, &msg))?
        .map_err(|e| map_relate_error(ruby, &e))?;

        Ok(Connection::new(db, conn, true))
    }

    pub fn connect(ruby: &Ruby, rb_self: &Self, namespace: String) -> Result<Connection, Error> {
        let db = rb_self.live_db(ruby)?;
        let conn = db
            .connect_namespace(&namespace)
            .map_err(|e| map_relate_error(ruby, &e))?;
        Ok(Connection::new(db, conn, false))
    }

    pub fn checkpoint(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        let db = rb_self.live_db(ruby)?;
        without_gvl(move || db.checkpoint())
            .map_err(|msg| internal_error(ruby, &msg))?
            .map_err(|e| map_relate_error(ruby, &e))
    }

    pub fn flush(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        let db = rb_self.live_db(ruby)?;
        without_gvl(move || db.checkpoint_if_writable())
            .map_err(|msg| internal_error(ruby, &msg))?
            .map_err(|e| map_relate_error(ruby, &e))
    }

    pub fn close(ruby: &Ruby, rb_self: &Self) -> Result<(), Error> {
        let db = rb_self
            .inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take();
        if let Some(db) = db {
            without_gvl(move || {
                let res = db.checkpoint_if_pending();
                drop(db);
                res
            })
            .map_err(|msg| internal_error(ruby, &msg))?
            .map_err(|e| map_relate_error(ruby, &e))?;
        }
        Ok(())
    }

    pub fn is_closed(&self) -> bool {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_none()
    }

    pub fn is_read_only(ruby: &Ruby, rb_self: &Self) -> Result<bool, Error> {
        Ok(rb_self.live_db(ruby)?.is_read_only())
    }

    pub fn is_safe_mode(ruby: &Ruby, rb_self: &Self) -> Result<bool, Error> {
        Ok(rb_self.live_db(ruby)?.is_safe_mode())
    }

    pub fn memory_usage(ruby: &Ruby, rb_self: &Self) -> Result<RHash, Error> {
        let db = rb_self.live_db(ruby)?;
        let (used, limit) = db.memory_usage().map_err(|e| map_relate_error(ruby, &e))?;
        let hash = ruby.hash_new_capa(2);
        hash.aset(ruby.to_symbol("used_bytes"), used)?;
        match limit {
            Some(lim) => hash.aset(ruby.to_symbol("limit_bytes"), lim)?,
            None => hash.aset(ruby.to_symbol("limit_bytes"), ruby.qnil())?,
        }
        Ok(hash)
    }

    pub fn snapshot_data_bytes(ruby: &Ruby, rb_self: &Self) -> Result<u64, Error> {
        let db = rb_self.live_db(ruby)?;
        db.snapshot_data_bytes()
            .map_err(|e| map_relate_error(ruby, &e))
    }
}

pub fn define_database_class(ruby: &Ruby, module: &RModule) -> Result<(), Error> {
    let class = module.define_class("Database", ruby.class_object())?;

    class.define_singleton_method("_open", function!(Database::open, 2))?;
    class.define_singleton_method(
        "_open_and_connect",
        function!(Database::open_and_connect, 3),
    )?;
    class.define_method("_connect", method!(Database::connect, 1))?;
    class.define_method("_checkpoint", method!(Database::checkpoint, 0))?;
    class.define_method("_flush", method!(Database::flush, 0))?;
    class.define_method("_close", method!(Database::close, 0))?;
    class.define_method("_closed?", method!(Database::is_closed, 0))?;
    class.define_method("_read_only?", method!(Database::is_read_only, 0))?;
    class.define_method("_safe_mode?", method!(Database::is_safe_mode, 0))?;
    class.define_method("_memory_usage", method!(Database::memory_usage, 0))?;
    class.define_method(
        "_snapshot_data_bytes",
        method!(Database::snapshot_data_bytes, 0),
    )?;

    Ok(())
}
