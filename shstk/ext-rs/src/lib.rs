//! A minimal extension, built by maturin: it takes what the Rust toolchain does by default.
use pyo3::prelude::*;

#[pymodule]
mod pyprobe_rs {
    use pyo3::prelude::*;

    #[pyfunction]
    fn f() -> i64 {
        1
    }
}
