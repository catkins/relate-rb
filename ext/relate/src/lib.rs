//! Ruby bindings for RelateDB via Magnus.

use magnus::{function, Error, Object, Ruby};

mod connection;
mod convert;
mod database;
mod errors;
mod gvl;
mod result;
mod walk;

#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    let module = ruby.define_module("Relate")?;

    module.define_singleton_method("_format_duration", function!(convert::format_duration, 4))?;
    module.define_singleton_method("_crs_name", function!(convert::crs_name, 1))?;
    module.define_singleton_method("_format_temporal", function!(convert::format_temporal, 1))?;
    module.define_singleton_method("_validate_vector", function!(convert::validate_vector, 2))?;

    database::define_database_class(ruby, &module)?;
    connection::define_connection_class(ruby, &module)?;

    Ok(())
}
