// Stand-in for an editor's touch logic: the reducer the app's pointer handlers and the native
// import callback both call. In a real app, import that module here instead of this copy; it must
// run without a DOM. Protocol: one JSON array of ops per stdin line; one JSON array of states,
// one after each op, per stdout line. Every line starts from a fresh editor.
// TOUCH_BUG=stale-layout or TOUCH_BUG=unsafe-return switches on a known bug, to see the test fail;
// TOUCH_BUG=hang makes a cancel during an import spin forever, to see the harness's timeout work.
import { createInterface } from 'node:readline';

const BUG = process.env.TOUCH_BUG ?? '';

function fresh() {
  return { layout: ['a', 'b', ''], held: '', origin: -1, importing: null, imported: false };
}

// A cancelled drag, or a drop on a full cell, puts the photo back.
function putBack(s) {
  if (BUG === 'unsafe-return' || s.layout[s.origin] === '') s.layout[s.origin] = s.held;
  else s.layout[s.layout.indexOf('')] = s.held;
  s.held = '';
  s.origin = -1;
}

function apply(s, op) {
  const [name, arg] = typeof op === 'string' ? [op, undefined] : Object.entries(op)[0];
  switch (name) {
    case 'StartImport':           // importPhotos(): decoding starts in the background
      if (!s.importing && !s.imported) s.importing = { snapshot: [...s.layout] };
      break;
    case 'PointerDown':           // pointerdown on a cell: lift its photo
      if (!s.held && s.layout[arg]) { s.held = s.layout[arg]; s.origin = arg; s.layout[arg] = ''; }
      break;
    case 'PointerUp':             // pointerup over a cell: drop there, or put back if it is full
      if (s.held) {
        if (s.layout[arg] === '') { s.layout[arg] = s.held; s.held = ''; s.origin = -1; }
        else putBack(s);
      }
      break;
    case 'PointerCancel':         // pointercancel: the system took the touch
      if (BUG === 'hang' && s.importing) for (;;) {}
      if (s.held) putBack(s);
      break;
    case 'ImportDone': {          // the native import callback places the new photo
      if (!s.importing) break;
      const base = BUG === 'stale-layout' ? [...s.importing.snapshot] : s.layout;
      const free = base.indexOf('');
      if (free >= 0) { base[free] = 'new'; s.layout = base; s.imported = true; }
      s.importing = null;
      break;
    }
  }
}

for await (const line of createInterface({ input: process.stdin })) {
  const s = fresh();
  const states = JSON.parse(line).map((op) => {
    apply(s, op);
    return { layout: [...s.layout], held: s.held, imported: s.imported };
  });
  process.stdout.write(JSON.stringify(states) + '\n');
}
