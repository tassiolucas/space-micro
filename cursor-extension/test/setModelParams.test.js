// Run with: node --test "cursor-extension/test/*.test.js"
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');

const calls = [];
let registered = [];
let failWith = null;
const vscodeMock = {
  commands: {
    getCommands: async () => registered.slice(),
    executeCommand: async (command, ...args) => {
      calls.push({ command, args });
      if (failWith) throw new Error(failWith);
    },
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

const SWITCH = 'cursorai.action.switchToModelSlug';
const CLASSIC = ['composer.focusComposer', SWITCH];
const AGENTS = [...CLASSIC, 'glass.cycleMode'];
let replies;
function setup(available, fail = null) {
  calls.length = 0; replies = []; registered = available; failWith = fail;
  _test.resetCache(); _test.setSink(m => replies.push(m));
}
const MSG = { id: 1, modelId: 'claude-sonnet-5-5', params: [{ id: 'context', value: '200k' }, { id: 'effort', value: 'high' }] };

test('classic window: switches the selected chat with every parameter as strings', async () => {
  setup(CLASSIC);
  await _test.setModelParams(MSG);
  assert.strictEqual(calls.length, 1);
  assert.strictEqual(calls[0].command, SWITCH);
  assert.deepStrictEqual(JSON.parse(calls[0].args[0].modelIdWithParams), { modelId: MSG.modelId, params: MSG.params });
  assert.strictEqual(replies[0].ok, true);
  assert.strictEqual(replies[0].handled, true);
});

test('Agents window: refused (the command would create a new agent), nothing executed', async () => {
  setup(AGENTS);
  await _test.setModelParams(MSG);
  assert.deepStrictEqual(calls, []);
  assert.strictEqual(replies[0].handled, false);
  assert.strictEqual(replies[0].ok, true);
});

test('rejects params whose values are not strings, or a missing model', async () => {
  setup(CLASSIC);
  await _test.setModelParams({ id: 2, modelId: 'm', params: [{ id: 'effort', value: 3 }] });
  await _test.setModelParams({ id: 3, modelId: '', params: [] });
  await _test.setModelParams({ id: 4, modelId: 'm', params: 'x' });
  assert.deepStrictEqual(calls, []);
  assert.deepStrictEqual(replies.map(r => r.error), ['invalid params', 'invalid params', 'invalid params']);
  assert.ok(replies.every(r => r.handled === true && r.ok === false));
});

test('a missing command is reported, a throwing command is reported', async () => {
  setup(['composer.focusComposer']);
  await _test.setModelParams(MSG);
  assert.strictEqual(replies[0].ok, false);
  setup(CLASSIC, 'boom');
  await _test.setModelParams(MSG);
  assert.strictEqual(replies[0].ok, false);
  assert.strictEqual(replies[0].error, 'boom');
});
