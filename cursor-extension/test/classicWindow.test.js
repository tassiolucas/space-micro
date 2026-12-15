// Run with: node --test "cursor-extension/test/*.test.js"
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');

const calls = [];
let registered = [];
let failOn = null;
const vscodeMock = {
  commands: {
    getCommands: async () => registered.slice(),
    executeCommand: async command => { calls.push(command); if (command === failOn) throw new Error('boom'); },
    registerCommand: () => ({ dispose() {} }),
  },
  window: { createOutputChannel: () => ({ appendLine() {}, dispose() {} }), createStatusBarItem: () => ({ show() {} }) },
  workspace: { workspaceFolders: [] },
  StatusBarAlignment: { Right: 2 },
};
const originalLoad = Module._load;
Module._load = function (request, ...rest) { return request === 'vscode' ? vscodeMock : originalLoad.call(this, request, ...rest); };
const { _test } = require('../extension.js');
Module._load = originalLoad;

const CLASSIC = ['composer.focusComposer', 'composer.openModeMenu', 'composerMode.plan'];
const AGENTS = [...CLASSIC, 'glass.cycleMode', 'glass.cycleModelParameter'];
let replies;
function setup(available, fail = null) {
  calls.length = 0; replies = []; registered = available; failOn = fail;
  _test.resetCache(); _test.setSink(m => replies.push(m));
}

test('classic window: mode step focuses the chat, then cycles; never a toggle command', async () => {
  setup(CLASSIC);
  await _test.classicChat({ type: 'classicCycleMode', id: 1 });
  assert.deepStrictEqual(calls, ['composer.focusComposer', 'composer.openModeMenu']);
  assert.deepStrictEqual(replies, [{ type: 'result', id: 1, ok: true, handled: true }]);
  assert.ok(!calls.some(c => c.startsWith('composerMode.') || c === 'composer.startComposerPrompt2'));
});

test('classic window: focus chat only focuses', async () => {
  setup(CLASSIC);
  await _test.classicChat({ type: 'classicFocusChat', id: 2 });
  assert.deepStrictEqual(calls, ['composer.focusComposer']);
  assert.strictEqual(replies[0].handled, true);
});

test('Agents window: nothing runs and the app is told to use its usual path', async () => {
  setup(AGENTS);
  await _test.classicChat({ type: 'classicCycleMode', id: 3 });
  await _test.classicChat({ type: 'classicFocusChat', id: 4 });
  assert.deepStrictEqual(calls, []);
  assert.deepStrictEqual(replies.map(r => [r.ok, r.handled]), [[true, false], [true, false]]);
});

test('a failing command is reported as handled + not ok (no second attempt)', async () => {
  setup(CLASSIC, 'composer.openModeMenu');
  await _test.classicChat({ type: 'classicCycleMode', id: 5 });
  assert.strictEqual(replies[0].ok, false);
  assert.strictEqual(replies[0].handled, true);
  assert.deepStrictEqual(calls, ['composer.focusComposer', 'composer.openModeMenu']);
});
