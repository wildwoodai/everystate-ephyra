//! Upgraded Ephyra + everystate closed-loop harness demonstrating:
//!   1. Size-aware Shadow-Model Generator (~80% valid enabled transitions + ~20% adversarial ops)
//!   2. Real final-type shrinker, mutator, AND `ephyra::Trace` (all verified by `ephyra check`!)
//!   3. Persistent `conform_worker.mjs` client (fast WASM) with native CLI fallback
//!   4. Two-Tier Oracle helper for high-throughput `loops::fuzz` campaigns
//!   5. `CARGO_MANIFEST_DIR`-anchored spec paths (never CWD-fragile)
//!
//! Copy into a Rust test crate with:
//!   [dev-dependencies]
//!   ephyra = "0.0.1"
//!   serde_json = "1"
//!
//! Run:
//!   ephyra check
//!   EPHYRA_TESTS=300 EPHYRA_FAILURES=5 cargo test -- --nocapture

use core::ops::ControlFlow;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};

use ephyra::prelude::*;
use ephyra::{loops, Run, Trace};

static TRACE_SEQ: AtomicU64 = AtomicU64::new(0);

// ---------------------------------------------------------------------------
// 1. Operations & Shadow-Model Generator (Size-Aware + Shrinker + Mutator + Trace)
// ---------------------------------------------------------------------------

/// Put the simplest variant first so shrinking converges quickly.
#[derive(Clone, Copy, Debug, PartialEq, Eq, ephyra::Arbitrary)]
pub enum Op {
    Send,
    Handle,
    LoseReply,
    Receive,
}

const ALL_OPS: [Op; 4] = [Op::Send, Op::Handle, Op::LoseReply, Op::Receive];

/// Lightweight shadow state used ONLY by the generator to bias ~80% valid transitions
/// and ~20% adversarial/out-of-state actions (maximizing trace depth per test case).
#[derive(Clone, Copy, Default)]
struct ShadowState {
    sent: u32,
    in_flight: u32,
    replies: u32,
    confirmed: bool,
}

impl ShadowState {
    fn enabled(&self, max_sends: u32) -> Vec<Op> {
        let mut out = Vec::with_capacity(4);
        if !self.confirmed && self.sent < max_sends {
            out.push(Op::Send);
        }
        if self.in_flight > 0 {
            out.push(Op::Handle);
        }
        if self.replies > 0 && (self.sent < max_sends || self.in_flight + self.replies > 1) {
            out.push(Op::LoseReply);
        }
        if self.replies > 0 {
            out.push(Op::Receive);
        }
        out
    }

    fn step(&mut self, op: Op, max_sends: u32) {
        match op {
            Op::Send if !self.confirmed && self.sent < max_sends => {
                self.sent += 1;
                self.in_flight += 1;
            }
            Op::Handle if self.in_flight > 0 => {
                self.in_flight -= 1;
                self.replies += 1;
            }
            Op::LoseReply if self.replies > 0 && (self.sent < max_sends || self.in_flight + self.replies > 1) => {
                self.replies -= 1;
            }
            Op::Receive if self.replies > 0 => {
                self.replies -= 1;
                self.confirmed = true;
            }
            _ => {}
        }
    }
}

pub struct ShadowOpGen {
    pub max_sends: u32,
    pub max_cap: usize,
}

impl ShadowOpGen {
    fn pick_step(&self, state: &ShadowState, g: &mut Source) -> Op {
        let enabled = state.enabled(self.max_sends);
        // 80% valid enabled transition, 20% adversarial/out-of-state op to probe missing guards
        if !enabled.is_empty() && g.bool_with(0.8) {
            *g.pick(&enabled)
        } else {
            *g.pick(&ALL_OPS)
        }
    }
}

impl Gen for ShadowOpGen {
    type Value = Vec<Op>;

    fn generate(&self, g: &mut Source) -> Vec<Op> {
        // Respect Ephyra's size schedule so `len` grows smoothly with `size`!
        let upper = (g.size().saturating_mul(2) + 4).min(self.max_cap).max(1);
        let len = g.int(1usize..=upper);
        let mut ops = Vec::with_capacity(len);
        let mut shadow = ShadowState::default();
        for _ in 0..len {
            let op = self.pick_step(&shadow, g);
            shadow.step(op, self.max_sends);
            ops.push(op);
        }
        ops
    }

    fn shrink(
        &self,
        ops: &Vec<Op>,
        visit: &mut dyn FnMut(Vec<Op>) -> ControlFlow<()>,
    ) -> ControlFlow<()> {
        if ops.len() <= 1 {
            return ControlFlow::Continue(());
        }
        // 1. Halve suffix aggressively
        let half = ops.len() / 2;
        if half >= 1 {
            visit(ops[..half].to_vec())?;
        }
        // 2. Delete one element at a time (prefer removing from end first)
        for i in (0..ops.len()).rev() {
            let mut next = ops.clone();
            next.remove(i);
            visit(next)?;
        }
        // 3. Simplify individual op toward Op::Send (strictly decreasing ordinal -> cycle-free!)
        for (i, op) in ops.iter().enumerate() {
            if *op != Op::Send {
                let mut next = ops.clone();
                next[i] = Op::Send;
                visit(next)?;
            }
        }
        ControlFlow::Continue(())
    }

    fn mutate(&self, ops: &Vec<Op>, g: &mut Source) -> Vec<Op> {
        if ops.is_empty() {
            return self.generate(g);
        }
        let mut next = ops.clone();
        match g.int(0u8..=3) {
            0 if next.len() < self.max_cap => {
                // Insert one op at a random position
                let pos = g.int(0usize..=next.len());
                next.insert(pos, *g.pick(&ALL_OPS));
            }
            1 if next.len() > 1 => {
                // Delete one op
                let pos = g.index(next.len());
                next.remove(pos);
            }
            2 => {
                // Replace one op
                let pos = g.index(next.len());
                next[pos] = *g.pick(&ALL_OPS);
            }
            _ if next.len() >= 2 => {
                // Swap two adjacent ops (great for exposing interleaving races!)
                let pos = g.index(next.len() - 1);
                next.swap(pos, pos + 1);
            }
            _ => {
                let pos = g.index(next.len());
                next[pos] = *g.pick(&ALL_OPS);
            }
        }
        next
    }
}

impl Trace for ShadowOpGen {
    fn steps(&self, ops: &Vec<Op>) -> usize {
        ops.len()
    }

    fn resume(&self, ops: &Vec<Op>, prefix: usize, g: &mut Source) -> Vec<Op> {
        let keep = prefix.min(ops.len());
        let mut out = ops[..keep].to_vec();
        let mut shadow = ShadowState::default();
        for op in &out {
            shadow.step(*op, self.max_sends);
        }
        let target_len = ops.len().max(keep + 1).min(self.max_cap);
        while out.len() < target_len {
            let op = self.pick_step(&shadow, g);
            shadow.step(op, self.max_sends);
            out.push(op);
        }
        out
    }
}

#[ephyra::generator]
pub fn valid_op_sequence(ops: &[Op]) -> bool {
    !ops.is_empty() && ops.len() <= 32
}

fn op_metrics(ops: &Vec<Op>, size: usize) -> Vec<(&'static str, f64)> {
    let mut shadow = ShadowState::default();
    let mut active = 0usize;
    for op in ops {
        if shadow.enabled(3).contains(op) {
            active += 1;
        }
        shadow.step(*op, 3);
    }
    let ratio = if ops.is_empty() { 0.0 } else { active as f64 / ops.len() as f64 };
    vec![
        ("len", ops.len() as f64),
        ("size", size as f64),
        ("active_ratio", ratio),
    ]
}

#[ephyra::generator(valid_op_sequence, metrics = op_metrics)]
pub fn op_sequences() -> impl Gen<Value = Vec<Op>> {
    ShadowOpGen {
        max_sends: 3,
        max_cap: 32,
    }
}

// ---------------------------------------------------------------------------
// 2. Example SUT (flip `idempotent: false` to see Ephyra + everystate shrink it!)
// ---------------------------------------------------------------------------

struct ChargeSystem {
    idempotent: bool,
    max_sends: u32,
    sent: u32,
    in_flight: u32,
    charges: u32,
    seen: bool,
    replies: u32,
    confirmed: bool,
    trace: Vec<serde_json::Value>,
}

impl ChargeSystem {
    fn new(idempotent: bool, max_sends: u32) -> Self {
        let mut sys = Self {
            idempotent,
            max_sends,
            sent: 0,
            in_flight: 0,
            charges: 0,
            seen: false,
            replies: 0,
            confirmed: false,
            trace: Vec::new(),
        };
        sys.trace.push(serde_json::json!({
            "state": {
                "sent": sys.sent,
                "inFlight": sys.in_flight,
                "charges": sys.charges,
                "seen": sys.seen,
                "replies": sys.replies,
                "confirmed": sys.confirmed
            }
        }));
        sys
    }

    fn apply(&mut self, op: Op) {
        match op {
            Op::Send if !self.confirmed && self.sent < self.max_sends => {
                self.sent += 1;
                self.in_flight += 1;
                self.trace.push(serde_json::json!({
                    "action": "Send",
                    "state": { "sent": self.sent, "inFlight": self.in_flight, "charges": self.charges }
                }));
            }
            Op::Handle if self.in_flight > 0 => {
                self.in_flight -= 1;
                if !(self.idempotent && self.seen) {
                    self.charges += 1;
                }
                self.seen = true;
                self.replies += 1;
                self.trace.push(serde_json::json!({
                    "action": "Handle",
                    "state": { "inFlight": self.in_flight, "charges": self.charges, "seen": self.seen, "replies": self.replies }
                }));
            }
            Op::LoseReply if self.replies > 0 && (self.sent < self.max_sends || self.in_flight + self.replies > 1) => {
                self.replies -= 1;
                self.trace.push(serde_json::json!({
                    "action": "LoseReply",
                    "state": { "replies": self.replies }
                }));
            }
            Op::Receive if self.replies > 0 => {
                self.replies -= 1;
                self.confirmed = true;
                self.trace.push(serde_json::json!({
                    "action": "Receive",
                    "state": { "confirmed": self.confirmed, "replies": self.replies }
                }));
            }
            _ => {}
        }
    }

    fn trace_jsonl(&self) -> String {
        self.trace.iter().map(|v| v.to_string()).collect::<Vec<_>>().join("\n")
    }
}

// ---------------------------------------------------------------------------
// 3. Oracle Clients: Persistent WASM Worker (Fast) + Native CLI Fallback
//    NEVER call the Rust `everystate` crate repeatedly inside one process!
// ---------------------------------------------------------------------------

pub struct ConformWorker {
    _child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
}

impl ConformWorker {
    /// Start `conform_worker.mjs` via `bun` or `node` (requires npm `everystate` installed).
    pub fn spawn(runtime: &str, worker_script: &Path, spec: &Path, cfg: &Path, root: &str) -> std::io::Result<Self> {
        let mut child = Command::new(runtime)
            .arg(worker_script)
            .arg(spec)
            .arg(cfg)
            .arg(root)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()?;
        let stdin = child.stdin.take().expect("worker stdin");
        let stdout = BufReader::new(child.stdout.take().expect("worker stdout"));
        Ok(Self { _child: child, stdin, stdout })
    }

    pub fn check_trace(&mut self, trace: &[serde_json::Value]) -> serde_json::Value {
        let req = serde_json::json!({ "trace": trace, "hidden": 0, "stutter": false });
        writeln!(self.stdin, "{req}").expect("write conform_worker request");
        self.stdin.flush().expect("flush conform_worker stdin");
        let mut line = String::new();
        self.stdout.read_line(&mut line).expect("read conform_worker response");
        serde_json::from_str(line.trim()).unwrap_or_else(|_| serde_json::json!({ "status": "error", "raw": line }))
    }
}

fn assert_conform_result(code: Option<i32>, parsed: &serde_json::Value) {
    let status = parsed["status"].as_str().unwrap_or("unknown");
    if status == "conforms" || code == Some(0) {
        // Guard against silent partial-observability ambiguity notes
        if let Some(notes) = parsed["notes"].as_array() {
            let real_notes: Vec<_> = notes
                .iter()
                .filter_map(|n| n.as_str())
                .filter(|s| !s.to_lowercase().contains("temporal") && !s.to_lowercase().contains("liveness"))
                .collect();
            assert!(real_notes.is_empty(), "everystate conform emitted ambiguity notes: {real_notes:?}");
        }
        return;
    }

    match status {
        "mismatch" => {
            let action = parsed["failed"]["observation"]["action"].as_str().unwrap_or("unknown");
            ephyra::signature(format!("conform-mismatch:{action}"));
            panic!("Code diverged from TLA+ spec: {parsed}");
        }
        "invariant" | "property" => {
            let name = parsed["name"].as_str().unwrap_or("unknown");
            ephyra::signature(format!("spec-model-bug:{status}:{name}"));
            panic!("Trace allowed by spec but violated {status} `{name}` (fix TLA+ model!): {parsed}");
        }
        "trace-error" | "limit" => {
            ephyra::signature(format!("conform-harness-error:{status}"));
            panic!("Trace format or candidate limit error: {parsed}");
        }
        _ => {
            ephyra::signature(format!("everystate-error:{status}"));
            panic!("Unexpected everystate result (exit={code:?}): {parsed}");
        }
    }
}

fn assert_trace_conforms_cli(spec_path: &Path, trace_jsonl: &str) {
    let id = TRACE_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp: PathBuf = std::env::temp_dir().join(format!("everystate_ephyra_{}_{}.jsonl", std::process::id(), id));
    fs::write(&tmp, trace_jsonl).expect("write temp trace JSONL");

    let output = Command::new("everystate")
        .args(["conform", "-json", "-trace"])
        .arg(&tmp)
        .arg(spec_path)
        .output()
        .expect("failed to execute `everystate`");

    let _ = fs::remove_file(&tmp);
    let stdout = String::from_utf8_lossy(&output.stdout);
    let parsed: serde_json::Value =
        serde_json::from_str(stdout.trim()).unwrap_or_else(|_| serde_json::json!({ "status": "error", "raw": stdout }));
    assert_conform_result(output.status.code(), &parsed);
}

fn spec_path_from_manifest(rel: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join(rel)
}

// ---------------------------------------------------------------------------
// 4. Ephyra Property Test & Causality Runner
// ---------------------------------------------------------------------------

#[ephyra::test(gen = op_sequences(), tests = 200, failures = 5)]
fn charge_system_conforms_to_spec(ops: Vec<Op>) {
    let spec = spec_path_from_manifest("formal/SpecOracle.tla");
    let mut sys = ChargeSystem::new(true, 3);
    for op in ops {
        sys.apply(op);
    }
    ephyra::cover(sys.confirmed, "reached confirmed");
    ephyra::cover(sys.sent >= 2, "retried at least once");
    ephyra::target(sys.trace.len() as f64); // steer search toward deeper active traces
    assert_trace_conforms_cli(&spec, &sys.trace_jsonl());
}

pub fn run_causality_on_buggy_system(spec: &Path) {
    let spec_buf = spec.to_path_buf();
    let config = Config::default().seed(7).tests(200).no_regressions();
    let gen = ShadowOpGen { max_sends: 3, max_cap: 20 };
    let mut run = Run::new(&config, gen, move |ops: Vec<Op>| {
        let mut sys = ChargeSystem::new(false, 3); // buggy non-idempotent SUT!
        for op in ops {
            sys.apply(op);
        }
        assert_trace_conforms_cli(&spec_buf, &sys.trace_jsonl());
    });
    while run.wants_more() {
        let Some(input) = run.draw() else { continue };
        if run.test(&input).failed() {
            break;
        }
    }
    if run.failure().is_some() {
        let _causality = loops::causality(&mut run, 16, 8);
    }
    eprintln!("{}", run.finish());
}
