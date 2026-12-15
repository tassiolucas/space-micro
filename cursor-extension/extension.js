// SPDX-License-Identifier: MIT
// Space Micro Bridge — roda dentro do Cursor e conversa com o app da barra de menus
// por um socket Unix local. Uma mensagem JSON por linha.
//   app -> ext: {"type":"exec","id":1,"command":"...","args":[]}
//               {"type":"listCommands","id":2,"filter":"composer|chat"}
//               {"type":"cycleN","id":3,"commands":["glass.x","composer.x"],"count":3}
//                 runs the first available command `count` times back to back, awaiting each
//   ext -> app: {"type":"hello","client":"cursor-extension",...}
//               {"type":"result","id":1,"ok":true}
//               {"type":"result","id":3,"ok":true,"done":3,"command":"..."}   (done = runs that finished)
const vscode = require('vscode');
const net = require('net');
const os = require('os');
const path = require('path');

const VERSION = '0.2.0';
const CAPABILITIES = ['cycleN'];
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

function send(obj) {
  if (socket && !socket.destroyed) socket.write(JSON.stringify(obj) + '\n');
}

let commandCache = null;
let cycleChain = Promise.resolve();   // cycleN requests run one after another, in arrival order
const MAX_CYCLES = 12;

async function cycleN(msg) {
  const list = Array.isArray(msg.commands) ? msg.commands : [];
  const known = await knownCommands();
  const target = list.find(c => known.has(c));
  if (!target) {
    send({ type: 'result', id: msg.id, ok: false, done: 0, error: 'nenhum comando disponível' });
    return;
  }
  const count = Math.max(0, Math.min(Math.floor(Number(msg.count)) || 0, MAX_CYCLES));
  let done = 0;
  let error;
  while (done < count) {
    try {
      await vscode.commands.executeCommand(target, ...(msg.args || []));
      done += 1;
    } catch (e) {
      error = String(e && e.message || e);
      log(`cycleN ${target} falhou após ${done}/${count}: ${error}`);
      break;
    }
  }
  send({ type: 'result', id: msg.id, ok: done === count, done, command: target, error });
}

async function knownCommands() {
  if (!commandCache) commandCache = new Set(await vscode.commands.getCommands(true));
  return commandCache;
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
  } else if (msg.type === 'cycleN') {
    cycleChain = cycleChain.then(() => cycleN(msg)).catch(e => log(`cycleN erro: ${e && e.message}`));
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
    send({ type: 'hello', client: 'cursor-extension', version: VERSION, capabilities: CAPABILITIES,
           workspace: (vscode.workspace.workspaceFolders || []).map(f => f.uri.fsPath) });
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

module.exports = { activate, deactivate };
