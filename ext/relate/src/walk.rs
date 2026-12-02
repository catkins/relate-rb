use std::collections::HashSet;

use magnus::rb_sys::AsRawValue;
use magnus::{Error, Ruby, Value};

use crate::errors::data_error;

/// Maximum Array/Hash nesting depth accepted when converting Ruby parameters.
/// Matches Relate's Python binding cap so deeply nested inputs fail cleanly
/// instead of overflowing the stack.
pub const RUBY_VALUE_DEPTH_CAP: usize = 128;

pub struct Walk {
    visiting: HashSet<usize>,
}

impl Walk {
    pub fn new() -> Self {
        Self {
            visiting: HashSet::new(),
        }
    }

    pub fn enter<T>(
        &mut self,
        ruby: &Ruby,
        obj: Value,
        body: impl FnOnce(&mut Self) -> Result<T, Error>,
    ) -> Result<T, Error> {
        if self.visiting.len() > RUBY_VALUE_DEPTH_CAP {
            return Err(data_error(
                ruby,
                &format!("parameter nesting exceeds the maximum depth of {RUBY_VALUE_DEPTH_CAP}"),
            ));
        }
        let raw = obj.as_raw() as usize;
        if !self.visiting.insert(raw) {
            return Err(data_error(
                ruby,
                "parameter contains a cycle: an Array or Hash references itself",
            ));
        }
        let result = body(self);
        self.visiting.remove(&raw);
        result
    }
}
