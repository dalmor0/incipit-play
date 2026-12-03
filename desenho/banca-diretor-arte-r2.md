CRÍTICO: site-diretor-arte · ALVO: Incipit Play, desenho de Mandar / Momentos / Configurações (r2) · NOTA: 8,9

NOTAS POR TELA (pergunta: ao lado da régua, isso fica no mesmo nível?)
- A · Mandar 2 clipes: 8,8. Fica no nível. Mostra o enquadramento com a prévia real em pé dentro de cada cartão, mais direto que o comparador do Eklipse (06) pra uma escolha entre três, e tem uma ação forte só. Em 1024x700 a ação principal agora aparece. O que segura: o miolo é cortado no meio dos cartões e não há nada que mostre que dá pra rolar.
- B · Momentos da sessão: 8,7. Fica no nível. A faixa agora conta a sessão sozinha, como o Eklipse (05) e o Steam (03): a cor diz o motivo, a cor cheia e o número forte dizem o que vai virar clipe, e a legenda fica em cima. O contador em pílula está como o "4 moments found". O que segura: em 1920 a segunda fileira tem 3 cartões e um buraco de 2, e o mono no meio da frase.
- C · Configurações > Clipes: 9,2. Fica no nível do app. Títulos numa coluna só, controles na borda direita, valores com cara de campo. Sobra acabamento.
- Média: 8,9. Passa (piso 8,5).

CONSERTOS DA R1
1. Rodapé do modal em 1024: RESOLVIDO. "Mandar 2 clipes" fica à vista em 1024x700 e o miolo rola. A outra metade do conserto (prévia menor quando a janela é baixa) não entrou. Ver achado 2.
2. Grade da B rolando e com 2 colunas abaixo de 1200: RESOLVIDO. Em 1024 os cartões ficam com uns 347 px de largura e dá pra ler. A regra nova de 5 colunas acima de 1800 abriu outro problema. Ver achado 1.
3. Pílulas sem quebra: RESOLVIDO. "Silêncio quebrado" e o contador ficam em uma linha nas três larguras, e em 1024 o contador desce pra baixo do subtítulo sem estourar.
4. Linha do tempo com cor do motivo: RESOLVIDO. Ciano, âmbar e verde batem com as pílulas. O marcado (1, 3, 6) se distingue no primeiro olhar e o pico de voz não usa mais o azul da seleção.
5. "Virar clipe" no pé do cartão: RESOLVIDO. Em 1440 a fileira de cima tem as quatro caixas em y 521, mesmo com o cartão 1 em duas linhas.
6. Chave da C na direita e valores com borda: RESOLVIDO. Os três títulos ficam em x 296 e as bordas direitas em x 1128. O mono só nos algarismos ficou pela metade. Ver achado 3.

ACHADOS (o que ainda segura a nota, em ordem)
1. [MÉDIO] momentos · escuro · 1920 · grade de cartões
   problema: com 5 colunas e 8 momentos, a segunda fileira fica com 3 cartões e deixa um buraco de uns 650x300 px no canto de baixo à direita, bem no lugar pra onde o olho desce. Com 5 a 10 momentos, 5 colunas só fecham a conta com 5 ou 10.
   conserto: apagar a regra `@media (min-width: 1800px) { .grade { grid-template-columns: repeat(5, 1fr) } }` e deixar as 4 colunas de 1440. Em 1920 cada cartão fica com uns 388 px, duas fileiras somam uns 660 px e cabem acima da barra. Com 8 dá 4+4, e com 6 ou 10 sobra no máximo 2 na última fileira.

2. [MÉDIO] mandar · escuro · 1024 (altura 700) · miolo do modal
   problema: a borda de rolagem corta os três cartões de enquadramento no meio da descrição (y 565). O campo "O que você quer" some sem nada indicar que existe, e o cartão parece quebrado, não rolável.
   conserto: aplicar a segunda metade do conserto da r1: `@media (max-height: 820px) { .tela { height: 148px } .fone { width: 83px; height: 148px } }`. Os cartões inteiros cabem acima da borda e a linha do campo opcional fica à vista, o que já mostra que dá pra rolar. Só se ainda cortar: `.miolo { mask-image: linear-gradient(to bottom, #000 calc(100% - 24px), transparent); }`.

3. [BAIXO] momentos · escuro · todas · barra de baixo e subtítulo; config · todas · "90 s"
   problema: no meio da frase, o mono abre buraco. "(5,1 GB)" fica com a vírgula numa célula de mono inteira e parece "5 , 1", e "34:03" no subtítulo muda de família no meio da linha. Em "90 s" da C o "s" também está em mono.
   conserto: no texto corrido, tirar o `.mono` de "5,1" e de "34:03" e usar a família do texto com `font-variant-numeric: tabular-nums;`. O mono fica só onde é apoio: duração na miniatura, horário do cartão, régua de tempo e "Alt+F10". Na C, `<span class="mono">90</span> s`.

4. [BAIXO] config · escuro · 1024 · descrição de "Sugerir momentos"; momentos · 1920 · cartão 1
   problema: palavra sozinha na última linha: "escolha." na C em 1024 e "depois" no cartão 1 da B em 1920.
   conserto: `.item p, .m .det { text-wrap: pretty; }`.

5. [BAIXO] config · escuro · 1440 e 1920 · fio das abas
   problema: o fio embaixo das abas vai até x 1400 em 1440 (x 1880 em 1920), mas o bloco de itens para em x 1152. São duas larguras de coluna na mesma tela.
   conserto: dar ao bloco das abas a largura dos itens: `max-width: 880px;`, para o `border-bottom` terminar em x 1152 junto com o bloco.

NÃO MEXER
- momentos · linha do tempo: cor do motivo, cor cheia pro marcado, número forte em cima e legenda numa linha. É o que faz a B ficar no nível do Steam e do Eklipse.
- mandar · escolha do enquadramento: prévia real em pé dentro de cada cartão, seleção com borda de 2 px e fundo, uma ação forte no rodapé.
