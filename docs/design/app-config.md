# Space Micro — Janela de configuração (design)

Status: **proposta para aprovação do PO**. Fonte da verdade enquanto não houver Figma: este documento + `app-config-mockup.html` (estático, 1100x720; botões "Estado" no rodapé alternam tecla de agente, comando, knob, joystick e touch).
Linguagem visual: **Branco Gesso** — off-white quente, superfícies foscas, sombras suaves, tipografia do sistema (SF Pro), cromo nativo do macOS.

## 1. Princípios

1. O teclado é o herói: o mapa visual ocupa o centro; tudo se configura clicando no controle.
2. Cor é informação: só LEDs, esforço e modo usam cor saturada; o resto é gesso e grafite.
3. Menu da barra minimalista (ver 5); mapeamento só na janela.
4. Autosave (sem botão "Aplicar"); "Restaurar padrão" por controle.
5. Perfil ativo no aparelho sempre visível (ponto verde no seletor).

## 2. Tokens

### 2.1 Cores (gesso) — claro / escuro
Aparência segue o macOS (`@Environment(\.colorScheme)`; no mockup: Auto / Claro / Escuro). Todos os tokens vêm em par; no SwiftUI viram Color Set no Asset Catalog (Any/Dark).
| Token | Claro | Escuro | Uso |
|---|---|---|---|
| plaster-0 | #F6F2EB | #1C1B19 | fundo da janela |
| plaster-1 | #EFEAE0 | #262421 | toolbar, rebaixos |
| plaster-2 | #E6E0D3 | #34312D | trilho do segmented |
| surface | #FBF9F5 | #23211F | painéis, inspetor, status |
| raised | #FFFFFF | #2C2A27 | cartões, campos |
| line / line-soft | #DED8CB / #E9E4D9 | #3D3A35 / #2F2D29 | divisórias |
| ink | #2A2723 | #F2EEE6 | texto primário |
| ink-2 | #6F685E | #B5AEA2 | texto secundário |
| ink-3 | #716A5F | #958E83 | rótulos auxiliares |
| accent | #3E6BE0 | #7AA2FF | seleção, foco, botão primário |
| accent-soft | #E4EBFB | #1F2B4A | item selecionado, halo |
| ok / warn / err | #2FA866 / #E0A100 / #D6453D | #4CC38A / #F0B429 / #F06A62 | conexão e status |

Contraste (texto, mínimo 4,5:1; WCAG): claro — ink/plaster-0 ~13:1, ink-2 ~4,9:1, ink-3 ~4,8:1 em plaster-0 (nota: ink-3 sobre plaster-2 cai para ~4,1:1, então não usar ali), accent sobre branco ~4,9:1; escuro — ink/surface ~14:1, ink-2 ~7,6:1, ink-3 ~5,0:1, accent ~7:1, ok ~8:1, err ~5,9:1. `warn` e as cores de LED/modo/esforço são indicadores, nunca texto (sempre acompanhados de rótulo). (Ajuste vs. v1: ink-3 claro era #9C9588, ~2,7:1, escurecido.) Valores estimados por cálculo; revalidar com ferramenta ao implementar.

**Dispositivo no modo escuro (decisão): variante grafite da imagem de referência** — placa preta/grafite, teclas de agente cinza translúcidas com o LED aceso por dentro, teclas de comando creme (mantêm o ícone grafite), knob e base do joystick cremes, acrílico escuro com o anel brilhando. Justificativa: uma placa branca sobre janela escura vira o ponto mais claro da tela e ofusca; a variante grafite é a que o próprio fabricante usa na tela de personalização, mantém as cores dos LEDs mais legíveis (brilham sobre fundo escuro) e as teclas cremes seguem sendo o contraste forte. No claro mantém-se a réplica gesso fiel do aparelho real (pergunta 8).

### 2.2 Rampa de esforço (azul → verde → amarelo → laranja → vermelho)
`e1 #3B82F6`, `e2 #22C55E`, `e3 #EAB308`, `e4 #F97316`, `e5 #EF4444`. Níveis 1–5; indicador = 5 pílulas 16x7 pt acesas até o nível, cada uma na sua cor; o anel de LEDs usa o mesmo gradiente. (O número real de níveis depende do modelo: mapear proporcionalmente, ver pergunta 4.)

### 2.3 Cores de modo (iguais às de `SMCore/CursorModes.swift`)
Agent `#22C55E`, Plan `#3B82F6`, Ask `#06B6D4`, Debug `#EF4444`, Multitask `#8B5CF6`, Spec `#F59E0B`, desconhecido `#94A3B8`. Uso: pílula do modo na status strip e cor de fundo do aparelho.

### 2.4 Cores de status de agente (LED)
rodando `#3B82F6`, concluído `#22C55E`, aguardando você `#EAB308`, erro `#EF4444`, livre `#94A3B8`. Paleta de LED escolhível: vermelho, laranja, amarelo, verde, ciano, azul, roxo, rosa, branco quente + roda personalizada (`ColorPicker`).

### 2.5 Tipografia (SF Pro via `.system`)
| Estilo | Tamanho/peso | SwiftUI |
|---|---|---|
| Título do inspetor | 15 semibold | `.headline` |
| Corpo | 13 regular/medium | `.body` (macOS) |
| Rótulo de seção | 11 semibold, caixa alta, +0,06 em, ink-3 | `.caption.weight(.semibold)` + `.textCase(.uppercase)` |
| ID de tecla (AG00…) | 9 semibold, +0,06 em | `.system(size:9)` |
| Auxiliar | 11–12 ink-3 | `.caption` |

### 2.6 Espaçamento, raios, sombras
- Grade 4 pt: 4, 8, 12, 16, 22. Padding da janela 18/22; inspetor 14/18; largura do inspetor 330; janela 1100x720 (mín. 980x640).
- Raios: tecla 14, cartão 12, campo 8, segmented 9/7, dispositivo 26, pílula 99.
- Sombras: `sh-1` 0 1 2 rgba(60,48,30,.08); `sh-2` 0 4 12 rgba(60,48,30,.10); **tecla** `0 2 0 #D5CEBF, 0 5 10 rgba(60,48,30,.12)` + brilho interno branco de 1 pt (efeito "tecla de gesso"); tecla pressionada: sombra some e desce 2 pt; janela: sistema.

## 3. Componentes e estados

| Componente | Estados | SwiftUI |
|---|---|---|
| ProfileSegmented (1/2/3, nome renomeável, ponto "ativo no aparelho") | normal, selecionado, ativo-no-aparelho, renomeando | `Picker(.segmented)` custom `ToolbarItem(.principal)`; ponto via overlay |
| TargetAppChip (Cursor macOS ▾) | normal; lista de apps futura | `Menu` |
| StatusStrip (conexão, Cursor, modelo, modo, esforço, bateria) | ok / aviso / desconectado | `HStack` de `StatusItem` |
| EffortMeter | níveis 1–5 | `HStack` de `Capsule` |
| ModePill | 5 modos | `Capsule().fill(modeColor)` |
| DeviceView (caixa acrílico + placa + grade 4x4; mesmas proporções do aparelho) | anel aceso/apagado, perfil trocando (anel pisca 1/2/3) | `ZStack` de `RoundedRectangle` + `Grid` 4x4 |
| KeyButton (agente / comando) | normal, hover (+brilho), pressionado, **selecionado** (contorno azul accent 3 pt), personalizado (ponto azul), sem função (tracejado), LED aceso | `Button` + `ButtonStyle` custom |
| LedBar (sob a tecla) | cor do perfil; em agente pode mostrar status ao vivo | `Capsule` + `.shadow(color:)` |
| KnobControl / JoystickControl / TouchPad | normal, hover, selecionado | `Circle`/`Capsule` com `ButtonStyle` |
| LedRing preview | gradiente de esforço, piscar 1/2/3 ao trocar perfil | `Capsule` + `LinearGradient` |
| Inspector | vazio (nada selecionado), tecla, knob, joystick, touch | `ScrollView` + `VStack`, seções |
| FunctionPicker (busca + lista agrupada + check) | busca, hover, selecionado | `List`/`ForEach` em `GroupBox` |
| ColorSwatchRow | normal, selecionado (anel), custom | `HStack` + `ColorPicker` |
| ModifierChips (⌃⌥⇧⌘) | on/off | `Toggle(.button)` |
| ShortcutRecorder | ocioso, gravando, conflito | NSViewRepresentable (campo de captura) |
| AgentBindingCard | vinculado (título + status), livre, conversa sumida | `HStack` |
| SlotsList (rodapé do canvas) | 6 linhas AG00–05 | `Grid` |

## 4. Tela: Configuração (única janela, `Window` / `WindowGroup(id:"config")`)

Layout: toolbar (52) → status strip (46) → corpo = canvas (flex) | inspetor (330).

1. **Toolbar**: título "Space Micro", segmented de perfis ao centro (`1 Dia a dia · 2 Revisão ● · 3 Perfil 3`), chip do app-alvo e "Renomear" à direita. Ponto verde = perfil ativo no aparelho em tempo real; muda sozinho quando o touch segurado 1,5 s troca o perfil (o anel pisca 1/2/3; o app anima o ponto). Clicar num perfil só edita; não troca o do aparelho (ver pergunta 3).
2. **Status strip**: Conexão (USB/BLE + nome) · Cursor (vínculo) · Modelo · Modo (pílula colorida) · Esforço (5 pílulas) · Bateria.
3. **Mapa do teclado** (réplica do aparelho real, foto do PO): caixa de **acrílico fosco translúcido** (raio 44) cujo **anel de LEDs da base** brilha ao redor da borda (cor = "anel", roxo no exemplo); dentro, **placa gesso** (raio 12) com 4 parafusos nos cantos, "↑" no topo, "Space Micro" vertical à esquerda (no lugar do nome do fabricante) e "Let's build" embaixo. Grade quadrada **4x4**:
   - Linha 1: **knob** (creme, serrilhado, risco indicador) | K01 = AG00 | K02 = AG01 | **joystick** (tampa preta em base quadrada)
   - Linha 2: K03–K06 = AG02–AG05
   - Linha 3: ⚡ ACT06 | ✓ ACT07 | ⊗ ACT08 | ↗ ACT09 (seta entrando em colchete)
   - Linha 4: **touch** (disco preto, 3 pontinhos de LED à esquerda) | 🎤 ACT10 | ✎ ACT11 | ☺ ACT12 (nuvem sorridente; hoje Enter/Cmd+Enter)
   Teclas de agente: capa translúcida fosca com o LED brilhando por dentro na cor escolhida. Teclas de comando: capa creme sólida, ícone de linha grafite, filete de luz na cor do LED na base. **Selecionada**: contorno azul `accent` 3 pt (como "Currently Selected" do app do fabricante). **Personalizada**: ponto azul no canto superior direito ("Customized"). Clicar no acrílico/anel seleciona a cor do anel.
4. **Legenda** de status + **Agentes vinculados**: 6 linhas AG00–05, ponto de status, título da conversa, rótulo de status (do `SlotManager`).
5. **Inspetor** (muda com a seleção; títulos terminam em "· Perfil N"):
   - **Cor (destaque, primeira seção de qualquer tecla com LED e do anel)**: cartão com a cor atual + nome, 10 amostras de 32 pt (vermelho, laranja, amarelo, verde, ciano, azul, roxo, rosa, branco, apagado) e roda personalizada (`ColorPicker`). A prévia do aparelho atualiza ao vivo e a tecla ganha o ponto azul.
   - **Anel da base**: cor, efeito (fixo / respirar / mostrar esforço / cor do modo), brilho.
   - **Tecla de agente**: Função (default Slot de agente), Conversa vinculada (título, status, "Trocar"; toque longo na tecla desvincula), Cor do LED (nota: automático mostra status).
   - **Tecla de comando**: Função (busca + lista agrupada: Cursor — aprovar, rejeitar, ciclar esforço, próximo modo Plan/Debug/Multitask/Ask, seletor de modelo, chat lateral; Entrada — ditar, focar chat/escrever, Enter, Cmd+Enter; Agentes — slot; Avançado — atalho personalizado com gravador, nenhum), Cor do LED, Toque longo.
   - **Knob**: Girar (+ modificadores), Girar com ⚡ segurado, Girar com touch segurado, Clicar (+ modificadores), Anel de LEDs.
   - **Joystick**: ação por direção (esquerda/direita/cima/baixo).
   - **Touch**: segurar 1,5 s = trocar perfil; >= 8 s sem outra entrada = apagar pareamento BLE (fixo, não editável).
6. **Estados vazios/erros**: Cursor desconectado → ponto cinza + faixa "Abra o Cursor"; aparelho desconectado → mapa em tom fosco (50%) e inspetor continua editável; conflito de atalho → campo com borda `warn` e texto de ajuda.

### 4.1 Decisões do PO
- **Perfil**: clicar num perfil no app = **somente editar**. O botão **"Usar no teclado"** (ao lado do texto "Editando Perfil N · ativo/não está ativo no teclado") ativa o perfil no aparelho; fica desabilitado quando o perfil editado já é o ativo. O ponto verde no seletor sempre marca o perfil realmente ativo no teclado.
- **Anel da base**: padrão = **mostra a cor do modo / nível de esforço** (azul → vermelho). **Override por perfil** para cor fixa, escolhida na seção Cor do anel (amostras + personalizada); "Restaurar padrão" volta ao automático.

## 5. Menu da barra (painel gesso)
Ícone do teclado na barra. Ao clicar abre um **painel** (`MenuBarExtra(.window)`, 320 pt, sem rolagem no estado normal) com os mesmos tokens da janela, claro e escuro. Mockup: `menubar-mockup.html`.
1. **Cabeçalho**: ícone do app, "Space Micro", ponto de conexão + "USB · 82%" (ou "Teclado desconectado") e, à direita, a **miniatura do teclado** acesa com o mesmo `LightFrame` enviado ao aparelho (borda brilha com o anel).
2. **Perfil no teclado**: segmented 1/2/3 igual ao da janela (versão compacta); aqui clicar **troca o perfil do aparelho** (`selectProfile`). Desabilitado sem teclado, com a dica "Conecte o teclado para trocar de perfil."
3. **Agora** (cartão `raised`): IDE, Modelo, Modo (pílula na cor do modo), Esforço (pílulas da rampa + nome do nível), Último hook. Sem ponte do Cursor: faixa `warn` "Abra o Cursor…".
4. **Permissões** (só quando faltam): cartão `warn` com "Permitir Acessibilidade…" (botão) e/ou "Monitoramento de Entrada" (texto com o caminho em Ajustes).
5. **Ações** (linhas gesso: hover `plaster-1`, pressionado `plaster-2`): Abrir configuração… (⌘,), Diagnóstico ▸ (expande no próprio painel: instalar/reinstalar hooks, instalar extensão, editar/recarregar config.json, conversa em foco, fonte ao vivo (só leitura), Copiar log de sincronia, exportar árvore de Acessibilidade, listar comandos, bipar, Abrir no login), separador, Sair (⌘Q).
6. **Rodapé**: última mensagem do app (resultado da última ação), em `ink-3`.
Nada de mapeamento aqui. Textos em `SMCore/ConfigStrings.swift` (`MenuBarStrings`); o que cada linha mostra vem de `SMCore/MenuBarModel.swift` (testado).

## 6. Mapeamento SwiftUI / código
Janela: `Window("Space Micro", id: "config")` aberta do `MenuBarExtra`; estado em `ConfigViewModel` (ObservableObject/`@Observable`) alimentado por `SMCore` (`Config`, `Slots`, `CursorModes`, `CursorModels`) — sem lógica em `View`. O catálogo de funções vira um enum em `SMCore` (testável); `FUNCS` do mockup é só referência. Cores/sombras vão para um `PlasterTheme.swift` (Asset Catalog + extensões). Perfis ainda não existem em `Config.swift`: precisam de modelo `Profile {id, name, targetApp, bindings[controlId], leds[controlId]}` (tarefa para o Dev). Atualizar `docs/design/mapping.md` quando houver Figma/implementação (ainda não existe).

## 7. Perguntas abertas ao PO
1. (Resolvida) Layout agora espelha a foto do PO. Falta só confirmar o ícone do ↗ e do ☺ no aparelho real.
2. Nomes dos perfis ("Dia a dia", "Revisão") são exemplos; qual o padrão? Ou "Perfil 1/2/3"?
3. (Decidida, ver 4.1) Clicar num perfil só edita.
4. Esforço tem quantos níveis reais por modelo? Mantenho 5 pílulas proporcionais?
5. (Resolvida) Modo escuro entra agora, seguindo o macOS.
6. Figma: criar o arquivo do design system a partir deste mockup (autenticação do Figma pendente) ou o mockup HTML basta por ora?
7. Perfis para outros apps (Xcode, Android Studio…) entram em roadmap próximo?
8. No claro o dispositivo é a réplica gesso (foto do aparelho) e no escuro a variante grafite da referência: ok ou prefere gesso nos dois?
