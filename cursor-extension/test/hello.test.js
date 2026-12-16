// Run with: node --test "cursor-extension/test/*.test.js"
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');

let registered = [];
const vscodeMock = {
  commands: {
    getCommands: async () => registered.slice(),
    executeCommand: async () => {},
    registerCommand: () => ({ dispose() {} }),
  },
  window: { createOutputChannel: () => ({ appendLine() {}, dispose() {} }), createStatusBarItem: () => ({ show() {} }) },
  workspace: { workspaceFolders: [{ uri: { fsPath: '/work/project' } }] },
  StatusBarAlignment: { Right: 2 },
  cursor: undefined,
};
const originalLoad = Module._load;
Module._load = function (request, ...rest) { return request === 'vscode' ? vscodeMock : originalLoad.call(this, request, ...rest); };
const { _test } = require('../extension.js');
Module._load = originalLoad;

function setup(cursor, commands = []) {
  vscodeMock.cursor = cursor;
  registered = commands;
  _test.resetCache();
}

test('hello carries the window identity read from vscode.cursor', async () => {
  setup({ isGlass: false, glassWorkspaceRole: 'primary', nativeWindowId: 42 });
  const hello = await _test.buildHello();
  assert.strictEqual(hello.type, 'hello');
  assert.strictEqual(hello.client, 'cursor-extension');
  assert.strictEqual(hello.isGlass, false);
  assert.strictEqual(hello.glassWorkspaceRole, 'primary');
  assert.strictEqual(hello.nativeWindowId, 42);
  assert.strictEqual(hello.windowKind, 'classic');
  assert.deepStrictEqual(hello.workspace, ['/work/project']);
  assert.ok(hello.capabilities.includes('windowIdentity'));
  assert.ok(hello.capabilities.includes('setModelParams'));
});

test('an Agents window announces itself as agents', async () => {
  setup({ isGlass: true, nativeWindowId: 'abc' });
  const hello = await _test.buildHello();
  assert.strictEqual(hello.windowKind, 'agents');
  assert.strictEqual(hello.nativeWindowId, 'abc');
});

test('without vscode.cursor the window kind falls back to the glass.* command marker', async () => {
  setup(undefined, ['composer.focusComposer']);
  let hello = await _test.buildHello();
  assert.strictEqual(hello.windowKind, 'classic');
  assert.strictEqual('isGlass' in hello, false);
  setup(undefined, ['composer.focusComposer', 'glass.cycleMode']);
  hello = await _test.buildHello();
  assert.strictEqual(hello.windowKind, 'agents');
});

test('throwing getters and non-primitive values are ignored, never fatal', async () => {
  const cursor = {};
  Object.defineProperty(cursor, 'isGlass', { get() { throw new Error('nope'); } });
  cursor.glassWorkspaceRole = { complex: true };
  cursor.nativeWindowId = 7;
  setup(cursor, ['composer.focusComposer']);
  const hello = await _test.buildHello();
  assert.strictEqual('isGlass' in hello, false);
  assert.strictEqual('glassWorkspaceRole' in hello, false);
  assert.strictEqual(hello.nativeWindowId, 7);
  assert.strictEqual(hello.windowKind, 'classic');
  JSON.stringify(hello);   // must serialise
});
