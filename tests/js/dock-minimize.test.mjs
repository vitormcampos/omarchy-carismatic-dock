import { assert, test } from 'vitest';
import fs from 'node:fs';
import vm from 'node:vm';

const source = fs.readFileSync(new URL('../../src/Dock.qml', import.meta.url), 'utf8');

// Run the real activateWindow handler without starting a second desktop shell.
function click({ floating, activated = true, minimized = false, windowWorkspace = 1, workspaceId = 1 }) {
  const calls = [];
  const context = {
    DockModel: { effectiveWorkspaceId: () => windowWorkspace },
    minimize: (selected, id) => calls.push(['minimize', id]),
    bringForward: (selected, id) => calls.push(['bringForward', id]),
    isFloating: () => floating,
  };
  context.root = context;
  vm.createContext(context);
  const start = source.indexOf('  function activateWindow(');
  assert.ok(start >= 0, 'activateWindow');
  const end = source.indexOf('\n  }', start);
  assert.ok(end >= 0, 'activateWindow end');
  vm.runInContext(source.slice(start, end + 4), context);
  context.activateWindow({ toplevel: { activated }, minimized }, workspaceId);
  return calls;
}

test('a dock click minimizes only on a floating workspace', () => {
  assert.deepEqual(click({ floating: true }), [['minimize', 1]]);
  // Tiling lays its own windows out, so the click just brings it forward.
  assert.deepEqual(click({ floating: false }), [['bringForward', 1]]);
});

test('a dock click brings forward unless the window is focused and visible', () => {
  assert.deepEqual(click({ floating: true, activated: false }), [['bringForward', 1]]);
  assert.deepEqual(click({ floating: true, minimized: true }), [['bringForward', 1]]);
  assert.deepEqual(click({ floating: true, windowWorkspace: 2 }), [['bringForward', 2]]);
});
