use std::ffi::c_void;
use std::panic::{self, AssertUnwindSafe};

use rb_sys::rb_thread_call_without_gvl;

/// Execute a closure without holding the Ruby GVL.
///
/// Allows other Ruby threads to run concurrently while blocking I/O or CPU-heavy
/// Relate engine calls execute.
///
/// # Safety contract for callers
///
/// Never call Ruby APIs (`Ruby::get()`, Magnus methods, etc.) inside `f`.
/// Convert Ruby arguments before entering `without_gvl` and convert Rust results
/// back to Ruby values after it returns.
pub fn without_gvl<F, T>(f: F) -> Result<T, String>
where
    F: FnOnce() -> T,
{
    struct Closure<F, T> {
        f: Option<F>,
        result: Option<Result<T, String>>,
    }

    extern "C" fn call_closure<F, T>(data: *mut c_void) -> *mut c_void
    where
        F: FnOnce() -> T,
    {
        let closure = unsafe { &mut *(data as *mut Closure<F, T>) };
        if let Some(f) = closure.f.take() {
            let outcome = panic::catch_unwind(AssertUnwindSafe(f)).map_err(panic_message);
            closure.result = Some(outcome);
        }
        std::ptr::null_mut()
    }

    let mut closure = Closure {
        f: Some(f),
        result: None,
    };

    unsafe {
        rb_thread_call_without_gvl(
            Some(call_closure::<F, T>),
            (&mut closure as *mut Closure<F, T>).cast::<c_void>(),
            None,
            std::ptr::null_mut(),
        );
    }

    closure
        .result
        .unwrap_or_else(|| Err("GVL-released operation did not run".to_string()))
}

fn panic_message(payload: Box<dyn std::any::Any + Send>) -> String {
    if let Some(msg) = payload.downcast_ref::<&str>() {
        format!("internal panic in relate engine: {msg}")
    } else if let Some(msg) = payload.downcast_ref::<String>() {
        format!("internal panic in relate engine: {msg}")
    } else {
        "internal panic in relate engine".to_string()
    }
}
