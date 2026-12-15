<p align="center"><img src="https://raw.githubusercontent.com/tassiolucas/space-micro/main/docs/assets/logo-512.png" width="128" alt="Space Micro"></p>

# Space Micro Bridge

Ponte entre o **Cursor** e o app **Space Micro** (painel de agentes para o teclado AI Micro, no macOS). A extensão recebe comandos do app por um socket local e executa ações do Cursor (ciclar modo e esforço do modelo, focar o chat, abrir o chat lateral) e devolve o estado atual do editor.

## Como usar

1. Instale o app Space Micro no Mac e o firmware no teclado (veja o [repositório](https://github.com/tassiolucas/space-micro)).
2. Instale esta extensão. Ela ativa sozinha ao abrir o Cursor e conecta ao app.
3. Comandos da paleta: `Space Micro: Reconectar ao app` e `Space Micro: Listar comandos de chat/agente`.

Sem o app rodando a extensão fica ociosa e não altera nada no editor.

## English

Bridge between Cursor (or VS Code) and the Space Micro macOS menu-bar app for the AI Micro keyboard. It receives commands from the app over a local socket, runs editor actions (cycle agent mode and model effort, focus chat, open the side chat) and reports editor state back. It does nothing unless the app is running.

Licença MIT. Código e documentação: https://github.com/tassiolucas/space-micro
