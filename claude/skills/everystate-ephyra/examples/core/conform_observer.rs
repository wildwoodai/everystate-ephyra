//! Drop-in Rust trace observer for `everystate conform`.
//! Gate behind a Cargo feature (`conform-trace`) so release builds carry zero overhead.
//!
//! Safety guarantees:
//!   - Rejects JSON `null` and floating-point numbers at debug time (`everystate conform` rejects them).
//!   - Thread-safe (`Mutex<BufWriter<File>>`) for multi-threaded Rust backends and Tauri cores.

use std::fs::{File, OpenOptions};
use std::io::{BufWriter, Write};
use std::path::Path;
use std::sync::Mutex;

use serde_json::{Map, Value};

pub struct ConformObserver {
    writer: Option<Mutex<BufWriter<File>>>,
}

impl ConformObserver {
    /// Open the trace path from `CONFORM_TRACE_PATH` env var (no-op if unset).
    pub fn from_env() -> Self {
        match std::env::var("CONFORM_TRACE_PATH") {
            Ok(p) if !p.is_empty() => Self::open(Path::new(&p)),
            _ => Self { writer: None },
        }
    }

    pub fn open(path: &Path) -> Self {
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .open(path)
            .expect("open CONFORM_TRACE_PATH");
        Self {
            writer: Some(Mutex::new(BufWriter::new(file))),
        }
    }

    /// Record one observation line at a state commit point.
    /// `action = None` records the initial state (`Init`).
    pub fn record(&self, action: Option<&str>, params: Option<Value>, state: Value) {
        let Some(lock) = &self.writer else { return };
        debug_assert!(
            validate_tla_json(&state).is_ok(),
            "ConformObserver: invalid TLA+ JSON value in state: {:?}",
            validate_tla_json(&state).err()
        );

        let mut obj = Map::new();
        if let Some(act) = action {
            obj.insert("action".into(), Value::String(act.to_string()));
        }
        if let Some(p) = params {
            obj.insert("params".into(), p);
        }
        obj.insert("state".into(), state);

        let line = serde_json::to_string(&Value::Object(obj)).expect("serialize observation");
        let mut w = lock.lock().expect("trace writer lock");
        let _ = writeln!(w, "{line}");
        let _ = w.flush();
    }
}

/// Verify recursively that no JSON `null` or floating-point values appear in TLA+ state.
pub fn validate_tla_json(v: &Value) -> Result<(), String> {
    match v {
        Value::Null => Err("JSON null matches nothing in everystate conform; use sentinel string".into()),
        Value::Number(n) if n.is_f64() && !n.is_i64() && !n.is_u64() => {
            Err(format!("float {n} matches nothing in everystate conform; use scaled int"))
        }
        Value::Array(items) => {
            for item in items {
                validate_tla_json(item)?;
            }
            Ok(())
        }
        Value::Object(map) => {
            for (k, val) in map {
                if k == "..." {
                    continue;
                }
                validate_tla_json(val)?;
            }
            Ok(())
        }
        _ => Ok(()),
    }
}
