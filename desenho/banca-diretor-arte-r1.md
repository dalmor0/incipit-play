CRÍTICO: site-diretor-arte · ALVO: Incipit Play, desenho de Mandar / Momentos / Configurações (r1) · NOTA: 7,3

NOTAS POR TELA (pergunta: ao lado da régua, isso fica no mesmo nível?)
- A · Mandar 2 clipes: 7,0. Em 1440 e 1920 fica no nível: três prévias reais em pé escolhidas por cartão, mais claro que três botões com nome, e um botão forte só. Cai porque em 1024x700 o rodapé com "Mandar 2 clipes" some fora da janela.
- B · Momentos da sessão: 6,5. Não fica no nível da régua: no Steam e no Eklipse o motivo mora na própria faixa de tempo; aqui a faixa é uma régua muda (oito traços iguais, só o número liga ao cartão). Em 1024 as pílulas estouram e a segunda fileira é cortada sem rolagem.
- C · Configurações > Clipes: 8,5. Fica no nível do app atual (34-guardado-relogio.png) e resolve o recado em três linhas. Mas a chave na esquerda quebra a coluna de títulos do bloco, e os valores não parecem editáveis.
- Média: 7,3. Bloqueia (piso 8,5).

ACHADOS
1. [ALTO] mandar · escuro · 1024 (altura 700) · rodapé do modal
   problema: o modal tem uns 800 px de altura e o `main` está com `overflow: hidden`. Topo e rodapé ficam fora da tela e o botão "Mandar 2 clipes" não aparece. Qualquer notebook com janela abaixo de uns 820 px de altura perde a ação principal.
   conserto: `.modal { max-height: calc(100vh - 48px); display: flex; flex-direction: column; }`. Embrulhar as três `section` em `<div class="miolo">` com `.miolo { overflow-y: auto; flex: 1; min-height: 0; }`, assim o `footer` fica sempre à vista. Junto: `@media (max-height: 820px) { .tela { height: 148px } .fone { width: 83px; height: 148px } }`.

2. [ALTO] momentos · escuro · todas · grade de cartões
   problema: `.grade { overflow: hidden }` corta em silêncio o que não cabe. Em 1024 a segunda fileira some atrás da barra. Em 1440, com 9 ou 10 momentos (o produto promete de 5 a 10), a terceira fileira nunca aparece e não há rolagem.
   conserto: `.grade { overflow-y: auto; padding-bottom: 24px; }` e `@media (max-width: 1200px) { .grade { grid-template-columns: repeat(2, 1fr); } }`. Em 1024 cada cartão sai de uns 164 px pra uns 347 px de largura.

3. [ALTO] momentos · escuro · 1024 · pílulas (contador e "Silêncio quebrado")
   problema: `.chip` tem `height: 26px` fixo. O texto quebra em duas linhas e vaza pra fora da pílula ("8 momentos fora do seu normal" e "Silêncio quebrado"). Salta no primeiro olhar.
   conserto: `.chip { white-space: nowrap; height: auto; min-height: 26px; padding: 3px 10px; }`, `.contador { flex: none; }`, `.topo { flex-wrap: wrap; row-gap: 12px; }` e `.m .l1 { flex-wrap: wrap; gap: 6px 8px; }`.

4. [MÉDIO] momentos · escuro · todas · linha do tempo (o que falta pra chegar na régua)
   problema: os oito trechos têm a mesma cor e quase o mesmo peso, marcado ou não (alfa .22 contra .5). A faixa não diz o motivo nem o que já virou clipe, então a pessoa precisa ler a grade pra entender a sessão. No Steam (caveira em cima do ponto) e no Eklipse (só os achados acesos) a faixa conta isso sozinha. Pra piorar, "Pico de voz" usa o mesmo azul da seleção e do contador: uma cor com três sentidos.
   conserto: trecho com a cor do motivo, igual à pílula: `.trecho.pico { border-left-color: <cor do pico>; background: rgba(<cor>, .25) }`, idem `.sil` com `var(--ok)` e `.ris` com `var(--quente)`. Marcado com `background` alfa .6 e o `.num` em `color: var(--texto); font-weight: 600`; não marcado com `.num { color: var(--texto3) }`. Pro pico, tirar o azul de seleção: `.pico { color: #7FD6E8; background: rgba(127, 214, 232, .13); }` (ciano, nada de roxo). Se a gravação já guarda quadros, o fundo da `.faixa` pode virar a tira de miniaturas do Eklipse, com `height: 40px` mantido.

5. [MÉDIO] momentos · escuro · 1440 e 1024 · rodapé dos cartões
   problema: no cartão 1 o detalhe ocupa duas linhas e o "Virar clipe" dele desce pra y 479, enquanto os vizinhos da mesma fileira ficam em y 461. As caixas de marcar não formam linha.
   conserto: `.m { display: flex; flex-direction: column; } .m .corpo { flex: 1; } .m .marcar { margin-top: auto; }`.

6. [MÉDIO] config · escuro · todas · bloco de itens
   problema: dois itens têm o valor na direita e o terceiro tem a chave na esquerda. O título "Sugerir momentos" começa em x 354, os outros em x 296, e a coluna de controles fica partida. "Alt+F10" e "90 s" são texto solto, sem cara de coisa que se muda.
   conserto: chave pra direita com `.item .chave { order: 2; margin-top: 2px; }`, assim os três títulos alinham em 296 e os controles na borda direita. `.valor { border: 1px solid var(--borda); padding: 6px 12px; border-radius: 2px; }`, mesmo raio do `.btn`. Acabamento (BAIXO, aqui e na barra da B): mono só no algarismo, `<span class="mono">9</span> GB` e `<span class="mono">5,1</span> GB`, porque o espaço da Plex abre um buraco em "9  GB" e "5,1  GB".

NÃO MEXER
- momentos · barra de baixo: uma ação forte ("Salvar 3 clipes"), a destrutiva em botão quieto e o aviso com o tamanho da gravação. A hierarquia está certa e honesta.
- mandar · escolha do enquadramento: prévia real em pé dentro de cada cartão, seleção com borda de 2 px e fundo, descrição de uma linha. Resolve a pergunta melhor que a fileira de nomes.
