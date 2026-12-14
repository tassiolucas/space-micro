// SPDX-License-Identifier: MIT
// Projeto Keyboard Bridge — roda dentro do Cursor e conversa com o app da barra de menus
// por um socket Unix local. Uma mensagem JSON por linha.
//   app -> ext: {"type":"exec","id":1,"command":"...","args":[]}
//               {"type":"listCommands","id":2,"filter":"composer|chat"}
//   ext -> app: {"type":"hello","client":"cursor-extension",...}
//               {"type":"result","id":1,"ok":true}
const vscode = require('vscode');
const net = require('net');
const os = require('os');
const path = require('path');

const SOCK = path.join(os.homedir(), 'Library', 'Application Support', 'ProjetoKeyboard', 'bridge.sock');
let socket = null;
let retry = null;
let status = null;
let output = null;
let disposed = false;

function log(msg) { output && output.appendLine(`[${new Date().toISOString()}] ${msg}`); }

function setStatus(connected) {
  if (!status) return;
  status.text = connected ? '$(keyboard) PK' : '$(debug-disconnect) PK';
  status.tooltip = connected ? 'Projeto Keyboard: conectado ao app' : 'Projeto Keyboard: app não encontrado (clique para tentar de novo)';
}

function send(obj) {
  if (socket && !socket.destroyed) socket.write(JSON.stringify(obj) + '\n');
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
  } else if (msg.type === 'listCommands') {
    const all = await vscode.commands.getCommands(true);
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
    send({ type: 'hello', client: 'cursor-extension', version: '0.1.0',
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
  output = vscode.window.createOutputChannel('Projeto Keyboard');
  status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 100);
  status.command = 'projetoKeyboard.reconnect';
  setStatus(false);
  status.show();
  context.subscriptions.push(output, status,
    vscode.commands.registerCommand('projetoKeyboard.reconnect', () => { if (socket) socket.destroy(); connect(); }),
    vscode.commands.registerCommand('projetoKeyboard.listCommands', async () => {
      const all = (await vscode.commands.getCommands(true)).filter(c => /composer|chat|agent|aichat|model/i.test(c)).sort();
      const doc = await vscode.workspace.openTextDocument({ content: all.join('\n'), language: 'plaintext' });
      vscode.window.showTextDocument(doc);
    }),
    { dispose: () => { disposed = true; clearTimeout(retry); if (socket) socket.destroy(); } });
  connect();
}

function deactivate() { disposed = true; if (socket) socket.destroy(); }

module.exports = { activate, deactivate };
