/**
 * Node unit tests for Windows pure core (no Electron required).
 * Run: npm test  (from windows/)
 */
const assert = require("assert");
const core = require("./core");

function run(name, fn) {
  try {
    fn();
    console.log(`ok - ${name}`);
  } catch (e) {
    console.error(`FAIL - ${name}`);
    console.error(e);
    process.exitCode = 1;
  }
}

run("normalizeSelection inverts drag", () => {
  const n = core.normalizeSelection({ x: 100, y: 100, width: -40, height: -30 });
  assert.ok(n);
  assert.strictEqual(n.width, 40);
  assert.strictEqual(n.height, 30);
  assert.strictEqual(n.x, 60);
  assert.strictEqual(n.y, 70);
});

run("normalizeSelection rejects tiny", () => {
  assert.strictEqual(core.normalizeSelection({ x: 0, y: 0, width: 4, height: 100 }), null);
});

run("chrome pill size", () => {
  const s = core.chromePanelSize({ isMinimized: true });
  assert.strictEqual(s.width, 168);
  assert.strictEqual(s.height, 48);
});

run("chrome expanded grows with tiles", () => {
  const empty = core.chromePanelSize({ isMinimized: false, itemCount: 0 });
  const filled = core.chromePanelSize({ isMinimized: false, itemCount: 3 });
  assert.ok(filled.height > empty.height);
});

run("splitClip", () => {
  const parts = core.splitClip(0, 10, 10, 4);
  assert.ok(parts);
  assert.strictEqual(parts.left.outPoint, 4);
  assert.strictEqual(parts.right.inPoint, 4);
});

run("split rejects edges", () => {
  assert.strictEqual(core.splitClip(0, 10, 10, 0.05), null);
});

run("compositionDuration", () => {
  assert.strictEqual(core.compositionDuration([1.5, 2, 0.5]), 4);
});

run("cropRectFromCanvas", () => {
  const r = core.cropRectFromCanvas(
    { x: 0, y: 0, width: 50, height: 25 },
    { width: 100, height: 100 },
    { width: 200, height: 200 }
  );
  assert.ok(r);
  assert.strictEqual(r.width, 100);
  assert.strictEqual(r.height, 50);
});

if (process.exitCode) {
  console.error("Windows core tests failed");
  process.exit(1);
}
console.log("All Windows core tests passed");
