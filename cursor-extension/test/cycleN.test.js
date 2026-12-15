// Run with: node --test "cursor-extension/test/*.test.js"
// Mocks the `vscode` module: no Cursor needed.
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');

const calls = [];          // every executeCommand, in order
let registered = [];       // what getCommands reports
let behaviour = async () => {};
let getCommandsCalls = 0;

const vscodeMock = {
  commands: {
    getCommands: async () => { getCommandsCalls += 1; return registered.slice(); },
    executeCommand: async (command, ...args) => { calls.push(command); return behaviour(command, args); },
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

const COMMANDS = ['glass.cycleModelParameter', 'composer.cycleModelParameter'];
let replies;
function setup({ available = COMMANDS, run = async () => {} } = {}) {
  calls.length = 0;
  replies = [];
  registered = available;
  behaviour = run;
  getCommandsCalls = 0;
  _test.resetCache();
  _test.setSink(msg => replies.push(msg));
}

test('runs exactly `count` executions of the first available command', async () => {
  setup();
  await _test.cycleN({ id: 1, commands: COMMANDS, count: 3 }, Date.now());
  assert.deepStrictEqual(calls, Array(3).fill('glass.cycleModelParameter'));
  assert.strictEqual(replies.length, 1);
  assert.strictEqual(replies[0].ok, true);
  assert.strictEqual(replies[0].done, 3);
  assert.strictEqual(replies[0].requested, 3);
  assert.strictEqual(replies[0].command, 'glass.cycleModelParameter');
  assert.ok(replies[0].elapsedMs >= 0);
});

test('availability is read from the command list: no command is executed to probe it', async () => {
  setup({ available: ['composer.cycleModelParameter'] });
  await _test.cycleN({ id: 2, commands: COMMANDS, count: 1 }, Date.now());
  assert.deepStrictEqual(calls, ['composer.cycleModelParameter']);
  assert.strictEqual(replies[0].command, 'composer.cycleModelParameter');
});

test('no registered command: nothing runs and the app is told', async () => {
  setup({ available: [] });
  await _test.cycleN({ id: 3, commands: COMMANDS, count: 2 }, Date.now());
  assert.deepStrictEqual(calls, []);
  assert.strictEqual(replies[0].ok, false);
  assert.strictEqual(replies[0].done, 0);
  assert.ok(replies[0].error);
});

test('a command registered late is found after the cache is refreshed', async () => {
  setup({ available: [] });
  await _test.firstAvailable(COMMANDS);       // primes the cache with an empty list
  registered = ['glass.cycleModelParameter'];
  assert.strictEqual(await _test.firstAvailable(COMMANDS), 'glass.cycleModelParameter');
});

test('a throw ends the burst and is never retried', async () => {
  setup({ run: async () => { if (calls.length === 2) throw new Error('boom'); } });
  await _test.cycleN({ id: 4, commands: COMMANDS, count: 4 }, Date.now());
  assert.strictEqual(calls.length, 2, 'no execution after the failure and no retry of the failed one');
  assert.strictEqual(replies[0].ok, false);
  assert.strictEqual(replies[0].done, 1);
  assert.strictEqual(replies[0].error, 'boom');
});

test('a request that waited past its ttl is dropped without running anything', async () => {
  setup();
  await _test.cycleN({ id: 5, commands: COMMANDS, count: 2, ttlMs: 1000 }, Date.now() - 5000);
  assert.deepStrictEqual(calls, []);
  assert.strictEqual(replies[0].error, 'expired');
  assert.strictEqual(replies[0].done, 0);
});

test('a burst that outlives its ttl stops instead of pressing late', async () => {
  setup({ run: async () => { await new Promise(r => setTimeout(r, 60)); } });
  await _test.cycleN({ id: 6, commands: COMMANDS, count: 6, ttlMs: 100 }, Date.now());
  assert.ok(calls.length < 6, `stopped early (ran ${calls.length})`);
  assert.strictEqual(replies[0].error, 'expired');
  assert.strictEqual(replies[0].done, calls.length);
});

test('count is clamped and zero runs nothing', async () => {
  setup();
  await _test.cycleN({ id: 7, commands: COMMANDS, count: 0 }, Date.now());
  assert.deepStrictEqual(calls, []);
  assert.strictEqual(replies[0].ok, true);
  setup();
  await _test.cycleN({ id: 8, commands: COMMANDS, count: 500 }, Date.now());
  assert.strictEqual(calls.length, 12);
});
