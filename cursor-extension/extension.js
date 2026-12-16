// SPDX-License-Identifier: MIT
// Space Micro Bridge — roda dentro do Cursor e conversa com o app da barra de menus
// por um socket Unix local. Uma mensagem JSON por linha.
//   app -> ext: {"type":"exec","id":1,"command":"...","args":[]}
//               {"type":"listCommands","id":2,"filter":"composer|chat"}
//               {"type":"cycleN","id":3,"commands":["glass.x","composer.x"],"count":3,"ttlMs":4900}
//                 runs the first available command `count` times, awaiting each. "First available" is
//                 decided from the registered command list (no command is run to probe it), so exactly
//                 `count` executions happen. Past `ttlMs` after arrival the request is dropped (the app
//                 has given up on it and would re-plan: running it late would press twice).
//               {"type":"classicCycleMode","id":4} / {"type":"classicFocusChat","id":5}
//                 chat commands for the classic editor window that never toggle the chat panel (in that
//                 window composerMode.* and Cmd+L both close an already focused panel). In the Agents
//                 window the reply is {"ok":true,"handled":false} and the app uses its usual path.
//               {"type":"setModelParams","id":6,"modelId":"claude-sonnet-5-5","params":[{"id":"effort","value":"high"}]}
//                 classic window only: sets the selected chat's model parameters directly (`params`
//                 replaces the model's whole list, so the app sends every current value). In the Agents
//                 window the same command would create a NEW agent, so the reply is {"handled":false}.
//   ext -> app: {"type":"hello","client":"cursor-extension","version":"0.5.0","capabilities":[...],"workspace":[...],
//                "windowKind":"classic"|"agents","isGlass":false,"glassWorkspaceRole":...,"nativeWindowId":...}
//                The window identity lets the app send each request to the extension of the window being driven
//                (every field is read defensively: `vscode.cursor` is only present in some windows/versions).
//               {"type":"result","id":1,"ok":true}
//               {"type":"result","id":3,"ok":true,"done":3,"requested":3,"command":"...","elapsedMs":41}
//                 (done = runs that finished; error "expired" = skipped or stopped because of ttlMs)
const vscode = require('vscode');
const net = require('net');
const os = require('os');
const path = require('path');

const VERSION = '0.5.0';
const CAPABILITIES = ['cycleN', 'classicWindow', 'setModelParams', 'windowIdentity'];
const SOCK = path.join(os.homedir(), 'Library', 'Application Support', 'SpaceMicro', 'bridge.sock');
let socket = null;
let retry = null;
let status = null;
let output = null;
let disposed = false;

function log(msg) { output && output.appendLine(`[${new Date().toISOString()}] ${msg}`); }

function setStatus(connected) {
  if (!status) return;
  status.text = connected ? '$(keyboard) SM' : '$(debug-disconnect) SM';
  status.tooltip = connected ? 'Space Micro: conectado ao app' : 'Space Micro: app não encontrado (clique para tentar de novo)';
}

let sink = null;   // tests capture replies here instead of the socket
function send(obj) {
  if (sink) { sink(obj); return; }
  if (socket && !socket.destroyed) socket.write(JSON.stringify(obj) + '\n');
}

let commandCache = null;
let cycleChain = Promise.resolve();   // cycleN requests run one after another, in arrival order
const MAX_CYCLES = 12;
const PRESS_GAP_MS = 30;   // lets Cursor commit one cycle before the next one reads the stored value
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

/** First of `list` that is registered. Side-effect free: only reads the command list. */
async function firstAvailable(list) {
  let known = await knownCommands();
  let target = list.find(c => known.has(c));
  if (!target) {   // the cache may predate a lazily registered command
    commandCache = null;
    known = await knownCommands();
    target = list.find(c => known.has(c));
  }
  return target;
}

async function cycleN(msg, receivedAt) {
  const started = Date.now();
  const ttl = Number(msg.ttlMs) > 0 ? Number(msg.ttlMs) : 0;
  const expired = () => ttl > 0 && Date.now() - receivedAt > ttl;
  const count = Math.max(0, Math.min(Math.floor(Number(msg.count)) || 0, MAX_CYCLES));
  if (expired()) {
    log(`cycleN id=${msg.id} expirou na fila (${started - receivedAt} ms > ${ttl} ms): não executado`);
    send({ type: 'result', id: msg.id, ok: false, done: 0, requested: count, error: 'expired' });
    return;
  }
  const target = await firstAvailable(Array.isArray(msg.commands) ? msg.commands : []);
  if (!target) {
    log(`cycleN id=${msg.id}: nenhum comando disponível entre ${JSON.stringify(msg.commands)}`);
    send({ type: 'result', id: msg.id, ok: false, done: 0, requested: count, error: 'nenhum comando disponível' });
    return;
  }
  log(`cycleN id=${msg.id} comando=${target} pedido=${count} (na fila ${started - receivedAt} ms)`);
  let done = 0;
  let error;
  while (done < count) {
    if (done > 0 && expired()) { error = 'expired'; break; }
    try {
      await vscode.commands.executeCommand(target, ...(msg.args || []));   // never retried: a throw ends the burst
      done += 1;
    } catch (e) {
      error = String(e && e.message || e);
      break;
    }
    if (done < count) await sleep(PRESS_GAP_MS);
  }
  const elapsedMs = Date.now() - started;
  log(`cycleN id=${msg.id} comando=${target} pedido=${count} executado=${done} em ${elapsedMs} ms${error ? ' erro=' + error : ''}`);
  send({ type: 'result', id: msg.id, ok: done === count, done, requested: count, command: target, elapsedMs, error });
}

async function knownCommands() {
  if (!commandCache) commandCache = new Set(await vscode.commands.getCommands(true));
  return commandCache;
}

// Only the Agents window registers `glass.*` actions (its own bundle); the classic window does not.
const AGENTS_WINDOW_MARKER = 'glass.cycleMode';
const FOCUS_CHAT = 'composer.focusComposer';   // opens/focuses the chat, never closes it
const CYCLE_MODE = 'composer.openModeMenu';    // despite the name: cycles to the next offered mode
const FOCUS_SETTLE_MS = 60;

async function isClassicWindow() {
  return !(await knownCommands()).has(AGENTS_WINDOW_MARKER);
}

/** Plain values describing this window; every read is guarded, an unavailable one is simply left out. */
function windowIdentity() {
  const out = {};
  let cursor;
  try { cursor = vscode.cursor; } catch (e) { cursor = undefined; }
  if (!cursor) return out;
  const read = name => { try { return cursor[name]; } catch (e) { return undefined; } };
  const isGlass = read('isGlass');
  if (typeof isGlass === 'boolean') out.isGlass = isGlass;
  for (const name of ['glassWorkspaceRole', 'nativeWindowId']) {
    const value = read(name);
    if (typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean') out[name] = value;
  }
  return out;
}

/** The hello message: version, capabilities, workspace and which window this extension lives in. */
async function buildHello() {
  const identity = windowIdentity();
  let windowKind;
  if (identity.isGlass === true) windowKind = 'agents';
  else if (identity.isGlass === false) windowKind = 'classic';
  else {
    try { windowKind = (await isClassicWindow()) ? 'classic' : 'agents'; } catch (e) { windowKind = undefined; }
  }
  const hello = { type: 'hello', client: 'cursor-extension', version: VERSION, capabilities: CAPABILITIES,
                  workspace: (vscode.workspace.workspaceFolders || []).map(f => f.uri.fsPath), ...identity };
  if (windowKind) hello.windowKind = windowKind;
  return hello;
}

/** Runs the classic-window chat command for `msg.type`; replies `handled:false` in the Agents window. */
async function classicChat(msg) {
  if (!(await isClassicWindow())) {
    send({ type: 'result', id: msg.id, ok: true, handled: false });
    return;
  }
  try {
    await vscode.commands.executeCommand(FOCUS_CHAT);
    if (msg.type === 'classicCycleMode') {
      await sleep(FOCUS_SETTLE_MS);
      await vscode.commands.executeCommand(CYCLE_MODE);
    }
    send({ type: 'result', id: msg.id, ok: true, handled: true });
  } catch (e) {
    log(`${msg.type} falhou: ${e && e.message}`);
    send({ type: 'result', id: msg.id, ok: false, handled: true, error: String(e && e.message || e) });
  }
}

const SWITCH_MODEL = 'cursorai.action.switchToModelSlug';

/** `params` must be [{id:string, value:string}]: Cursor's validator rejects anything else. */
function validModelParams(msg) {
  if (typeof msg.modelId !== 'string' || !msg.modelId) return false;
  if (!Array.isArray(msg.params)) return false;
  return msg.params.every(p => p && typeof p.id === 'string' && p.id && typeof p.value === 'string');
}

async function setModelParams(msg) {
  if (!(await isClassicWindow())) {   // the Agents window would create a new agent
    send({ type: 'result', id: msg.id, ok: true, handled: false });
    return;
  }
  if (!validModelParams(msg)) {
    send({ type: 'result', id: msg.id, ok: false, handled: true, error: 'invalid params' });
    return;
  }
  if (!(await knownCommands()).has(SWITCH_MODEL)) {
    send({ type: 'result', id: msg.id, ok: false, handled: true, error: 'nenhum comando disponível' });
    return;
  }
  const started = Date.now();
  try {
    await vscode.commands.executeCommand(SWITCH_MODEL, {
      modelIdWithParams: JSON.stringify({ modelId: msg.modelId, params: msg.params }),
    });
    send({ type: 'result', id: msg.id, ok: true, handled: true, command: SWITCH_MODEL, elapsedMs: Date.now() - started });
  } catch (e) {
    log(`setModelParams falhou: ${e && e.message}`);
    send({ type: 'result', id: msg.id, ok: false, handled: true, error: String(e && e.message || e) });
  }
}

async function handle(msg) {
  if (msg.type === 'exec') {
    try {
      await vscode.commands.executeCommand(msg.command, ...(msg.args || []));
      send({ type: 'result', id: msg.id, ok: true });
    } catch (e) {
      log(`exec ${msg.command} falhou: ${e && e.message}`);
      send({ type: 'result', id: msg.id, ok: false, error: String(e && e.message || e) });
    }
  } else if (msg.type === 'execFirst') {
    const list = Array.isArray(msg.commands) ? msg.commands : [];
    const known = await knownCommands();
    const target = list.find(c => known.has(c));
    if (!target) {
      send({ type: 'result', id: msg.id, ok: false, error: 'nenhum comando disponível' });
      return;
    }
    try {
      await vscode.commands.executeCommand(target, ...(msg.args || []));
      send({ type: 'result', id: msg.id, ok: true, command: target });
    } catch (e) {
      log(`execFirst ${target} falhou: ${e && e.message}`);
      send({ type: 'result', id: msg.id, ok: false, error: String(e && e.message || e) });
    }
  } else if (msg.type === 'classicCycleMode' || msg.type === 'classicFocusChat') {
    cycleChain = cycleChain.then(() => classicChat(msg)).catch(e => log(`classicChat erro: ${e && e.message}`));
  } else if (msg.type === 'setModelParams') {
    cycleChain = cycleChain.then(() => setModelParams(msg)).catch(e => log(`setModelParams erro: ${e && e.message}`));
  } else if (msg.type === 'cycleN') {
    const receivedAt = Date.now();
    cycleChain = cycleChain.then(() => cycleN(msg, receivedAt)).catch(e => log(`cycleN erro: ${e && e.message}`));
  } else if (msg.type === 'closeActiveEditor') {
    const activeTab = vscode.window.tabGroups && vscode.window.tabGroups.activeTabGroup && vscode.window.tabGroups.activeTabGroup.activeTab;
    if (!activeTab) {
      send({ type: 'result', id: msg.id, ok: true, closed: false });
      return;
    }
    try {
      await vscode.commands.executeCommand('workbench.action.closeActiveEditor');
      send({ type: 'result', id: msg.id, ok: true, closed: true });
    } catch (e) {
      log(`closeActiveEditor falhou: ${e && e.message}`);
      send({ type: 'result', id: msg.id, ok: false, closed: false, error: String(e && e.message || e) });
    }
  } else if (msg.type === 'listCommands') {
    const all = await vscode.commands.getCommands(true);
    commandCache = new Set(all);
    const re = new RegExp(msg.filter || '.', 'i');
    send({ type: 'result', id: msg.id, ok: true, commands: all.filter(c => re.test(c)) });
  }
}

function connect() {
  clearTimeout(retry);
  if (disposed) return;
  const s = net.createConnection(SOCK);
  let buffer = '';
  s.on('connect', () => {
    socket = s;
    setStatus(true);
    log('conectado ao app');
    buildHello().then(hello => send(hello)).catch(e => log(`hello falhou: ${e && e.message}`));
  });
  s.on('data', chunk => {
    buffer += chunk.toString('utf8');
    let nl;
    while ((nl = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, nl);
      buffer = buffer.slice(nl + 1);
      try { handle(JSON.parse(line)); } catch (e) { log(`mensagem inválida: ${line}`); }
    }
  });
  const lost = () => {
    if (socket === s) { socket = null; setStatus(false); }
    if (!disposed) retry = setTimeout(connect, 3000);
  };
  s.on('error', () => {});
  s.on('close', lost);
}

function activate(context) {
  output = vscode.window.createOutputChannel('Space Micro');
  status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 100);
  status.command = 'spaceMicro.reconnect';
  setStatus(false);
  status.show();
  context.subscriptions.push(output, status,
    vscode.commands.registerCommand('spaceMicro.reconnect', () => { if (socket) socket.destroy(); connect(); }),
    vscode.commands.registerCommand('spaceMicro.listCommands', async () => {
      const all = (await vscode.commands.getCommands(true)).filter(c => /composer|chat|agent|aichat|model/i.test(c)).sort();
      const doc = await vscode.workspace.openTextDocument({ content: all.join('\n'), language: 'plaintext' });
      vscode.window.showTextDocument(doc);
    }),
    { dispose: () => { disposed = true; clearTimeout(retry); if (socket) socket.destroy(); } });
  connect();
}

function deactivate() { disposed = true; if (socket) socket.destroy(); }

module.exports = {
  activate,
  deactivate,
  _test: { cycleN, classicChat, setModelParams, buildHello, windowIdentity, validModelParams, firstAvailable, setSink: fn => { sink = fn; }, resetCache: () => { commandCache = null; } },
};
