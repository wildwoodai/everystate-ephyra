//! Generated touch sequences, run against the editor's touch logic in one long-lived Node process.
//! Promise: no photo is lost or duplicated after any step.
use ephyra::gens;
use serde::Serialize;
use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::sync::Mutex;
use std::thread;
use std::time::Duration;

/// One input event. Variants are listed simplest first, which is the order shrinking prefers.
#[derive(Clone, Debug, Serialize, ephyra::Arbitrary)]
enum Touch {
    PointerCancel,
    ImportDone,
    StartImport,
    PointerDown(#[ephyra(gen = gens::int(0u8..=2))] u8),
    PointerUp(#[ephyra(gen = gens::int(0u8..=2))] u8),
}

struct Driver {
    child: Child,
    input: ChildStdin,
    replies: Receiver<String>,
}

/// How long one case may take before the driver counts as hung. TOUCH_DRIVER_TIMEOUT_MS overrides it.
fn timeout() -> Duration {
    let ms = std::env::var("TOUCH_DRIVER_TIMEOUT_MS").ok().and_then(|v| v.parse().ok()).unwrap_or(5_000);
    Duration::from_millis(ms)
}

/// Starting Node for every case would dominate the run, so one process serves them all. A reader
/// thread forwards its replies, so a hung driver becomes a timeout instead of a hung test.
fn start() -> Driver {
    let script = concat!(env!("CARGO_MANIFEST_DIR"), "/driver/editor.mjs");
    let mut child = Command::new("node")
        .arg(script)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("start the node driver");
    let input = child.stdin.take().unwrap();
    let output = BufReader::new(child.stdout.take().unwrap());
    let (send, replies) = mpsc::channel();
    thread::spawn(move || {
        for line in output.lines() {
            let Ok(line) = line else { break };
            if send.send(line).is_err() { break }
        }
    });
    Driver { child, input, replies }
}

static DRIVER: Mutex<Option<Driver>> = Mutex::new(None);

/// Send one sequence; get back the editor's state after each step. On a hang or a crash the driver
/// is killed and restarted for the next case, so a late reply can't be read as another case's.
fn run(ops: &[Touch]) -> Vec<serde_json::Value> {
    let mut slot = DRIVER.lock().unwrap_or_else(|e| e.into_inner());
    let driver = slot.get_or_insert_with(start);
    let sent = writeln!(driver.input, "{}", serde_json::to_string(ops).unwrap());
    let reply = sent.ok().and_then(|()| driver.replies.recv_timeout(timeout()).ok());
    match reply {
        Some(line) => serde_json::from_str(&line).expect("driver replied with JSON"),
        None => {
            if let Some(mut dead) = slot.take() {
                let _ = dead.child.kill();
            }
            drop(slot);
            panic!("the driver hung or crashed (no reply within {:?})", timeout());
        }
    }
}

#[ephyra::test(gen = gens::vec(ephyra::any::<Touch>()).len(0..=24), tests = 3000)]
fn no_photo_lost_or_duplicated(ops: Vec<Touch>) {
    let states = run(&ops);
    assert_eq!(states.len(), ops.len(), "driver skipped a step");
    for (i, s) in states.iter().enumerate() {
        let imported = s["imported"].as_bool().unwrap();
        for photo in ["a", "b", "new"] {
            let in_cells = s["layout"].as_array().unwrap().iter().filter(|c| **c == photo).count();
            let count = in_cells + usize::from(s["held"] == photo);
            let expected = usize::from(photo != "new" || imported);
            assert_eq!(count, expected, "after step {i} ({:?}) photo {photo:?}: {s}", ops[i]);
        }
    }
}
