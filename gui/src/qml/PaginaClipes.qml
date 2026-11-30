// Aba Clipes: o atalho que guarda os últimos segundos, a edição automática (ClipesEdicao) e a biblioteca.
// Cada clipe tem "Mandar pra edição": abre a caixa do pedido (EdicaoPedido) e o vídeo sai pronto pra postar.
// Clipe automático: o Play salva sozinho os momentos fortes (som do jogo e, se a pessoa quiser, o microfone).
// Edita Como Eu (app à parte, contrato em EDICAO/EDITA-COMO-EU/CONTRATO-PLAY.md): a pessoa marca os clipes e manda,
// ou liga "Mandar todo clipe novo" (o ClipRecorder manda sozinho ao salvar). Sem o Edita no PC, o pedido fica guardado
// no Play e vai quando ele aparecer (o IncipitHub tenta a cada 15 s).
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Templates as T

import org.streetpea.chiaking

InPagina {
    id: cl
    titulo: root.t("Clipes")
    apoio: montando ? "" : root.clipes.autoLigado
        ? root.t("O Play salva sozinho os momentos fortes do jogo, e o atalho guarda os últimos %1 s quando você quiser.").arg(root.clipes.segundos)
        : root.t("Apertou o atalho, o app guarda os últimos %1 s do jogo, sem perder qualidade.").arg(root.clipes.segundos)

    readonly property var cfg: root.clipes
    property var lista: Clips.library()
    property string aviso: ""
    property bool avisoBom: true
    property bool mostrarOpcoes: false
    property bool montando: false
    property string filtro: "todos"          // todos | auto | voce
    property var marcados: ({})               // caminho -> dados do clipe, pra montagem
    readonly property int nMarcados: Object.keys(marcados).length
    function marcar(c) {
        const m = Object.assign({}, marcados);
        if (m[c.caminho]) delete m[c.caminho]; else m[c.caminho] = c;
        marcados = m;
    }
    function marcarTodos(lista, ligar) {
        const m = Object.assign({}, marcados);
        for (const c of lista) { if (ligar) m[c.caminho] = c; else delete m[c.caminho]; }
        marcados = m;
    }
    function passaFiltro(c) {
        return filtro === "todos" || (filtro === "auto" ? c.origem === "auto" : c.origem !== "auto");
    }
    function abrirMontagem() {
        // na ordem em que foram gravados
        const lista = Object.keys(marcados).map(k => marcados[k]).sort((a, b) => a.criado - b.criado);
        montagem.iniciar(lista);
        montando = true;
    }
    function recarregar() { lista = Clips.library(); }

    // Edita Como Eu (app à parte): instalado? aberto? A pasta combinada é a verdade; a porta só diz se está aberto.
    property var edita: Clips.edita()
    property bool editaAberto: false
    property string editaAviso: ""
    property bool editaAvisoBom: true
    function olharEdita() {
        edita = Clips.edita();
        if (!edita.instalado) { editaAberto = false; return; }
        const x = new XMLHttpRequest();
        x.onreadystatechange = function () { if (x.readyState === XMLHttpRequest.DONE) cl.editaAberto = x.status === 200; };
        x.open("GET", edita.url + "api/estado");
        x.timeout = 1500;
        x.send();
    }
    Component.onCompleted: olharEdita()
    Timer { interval: 5000; repeat: true; running: cl.visible; onTriggered: cl.olharEdita() }
    function mandarMarcados() {
        const lista = Object.keys(marcados).map(k => marcados[k]).sort((a, b) => a.criado - b.criado);
        let foram = 0, guardados = 0, fora = 0;
        for (const c of lista) {
            const r = Clips.mandarProEdita(c.caminho, "", false);
            if (r === "enviado") foram++; else if (r === "guardado") guardados++; else fora++;
        }
        marcados = ({});
        olharEdita();
        const n = foram + guardados;
        if (guardados > 0)
            editarAviso(n === 1 ? root.t("O Edita Como Eu não está neste PC. O clipe ficou guardado e vai sozinho quando ele estiver.")
                                : root.t("O Edita Como Eu não está neste PC. Os %1 clipes ficaram guardados e vão sozinhos quando ele estiver.").arg(n), false);
        else if (foram > 0 && !editaAberto)
            editarAviso(foram === 1 ? root.t("1 clipe na caixa do Edita Como Eu. Ele está fechado: o clipe aparece quando você clicar em Abrir o Edita Como Eu.")
                                    : root.t("%1 clipes na caixa do Edita Como Eu. Ele está fechado: aparecem quando você clicar em Abrir o Edita Como Eu.").arg(foram), false);
        else if (foram > 0)
            editarAviso(foram === 1 ? root.t("1 clipe foi pro Edita Como Eu.") : root.t("%1 clipes foram pro Edita Como Eu.").arg(foram), true);
        if (fora > 0)
            editarAviso(root.t("Só dá pra mandar clipe que está na pasta de clipes do Play."), false);
    }
    function editarAviso(t, bom) { editaAviso = t; editaAvisoBom = bom; }
    Connections {
        target: Clips
        function onEditaMudou(path, estado) {
            if (estado === "erro") { cl.editarAviso(root.t("Um clipe não chegou no Edita Como Eu (disco cheio ou pasta sem permissão). O clipe continua aqui."), false); return; }
            if (!cl.cfg.guardado.editaAuto) return;
            const hora = Qt.formatTime(new Date(), "HH:mm");
            if (estado === "guardado") cl.editarAviso(root.t("O Edita Como Eu não está neste PC. Os clipes novos ficam guardados e vão sozinhos quando ele estiver."), false);
            else if (estado === "enviado") cl.editarAviso(cl.editaAberto ? root.t("Último clipe foi pro Edita Como Eu às %1.").arg(hora)
                                                                        : root.t("Último clipe foi pra caixa do Edita Como Eu às %1. Ele está fechado: aparece quando você clicar em Abrir o Edita Como Eu.").arg(hora), cl.editaAberto);
            else if (estado === "erro") cl.editarAviso(root.t("Um clipe não chegou no Edita Como Eu (disco cheio ou pasta sem permissão). O clipe continua aqui."), false);
        }
    }
    function avisar(t, bom) { aviso = t; avisoBom = bom; }

    Connections {
        target: Clips
        function onLibraryChanged() { cl.recarregar(); }
        function onClipFailed(r) { cl.avisar(root.t(r), false); }
        function onObsStatus(t, ok) { cl.avisar(root.t(t), ok); }
    }

    acoes: [
        InBotao { visible: !cl.montando; text: cl.mostrarOpcoes ? root.t("Fechar opções") : root.t("Opções"); icone: "engrenagem"; onClicked: cl.mostrarOpcoes = !cl.mostrarOpcoes }
    ]

    // ------------------------------------------------------------ montagem (no lugar da biblioteca)
    ClipesMontagem {
        id: montagem
        visible: cl.montando
        Layout.fillWidth: true
        largura: cl.largura
        onVoltar: { cl.montando = false; cl.marcados = ({}); }
    }

    // ------------------------------------------------------------ estado do atalho
    InCartao {
        visible: !cl.montando
        marcado: cl.cfg.ligado && Clips.hotkeyActive
        RowLayout {
            Layout.fillWidth: true
            spacing: 20
            Rectangle {
                Layout.preferredWidth: tecla.implicitWidth + 28
                Layout.preferredHeight: 44
                color: root.tema.fundo
                border.width: 1
                border.color: Clips.hotkeyActive ? root.tema.destaque : root.tema.borda
                InTexto { id: tecla; anchors.centerIn: parent; text: cl.cfg.atalho; font.family: root.tema.mono; wrapMode: Text.NoWrap }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: Number.POSITIVE_INFINITY   // a coluna estica mesmo com parágrafo de 680 px; o botão fica na borda
                spacing: 4
                InTexto {
                    Layout.fillWidth: true
                    tipo: "titulo"
                    text: !cl.cfg.ligado ? root.t("Clipes desligados")
                        : !Clips.hotkeyActive ? root.t("%1 já é de outro programa").arg(cl.cfg.atalho)
                        : Clips.streaming ? root.t("Gravando o jogo agora") : root.t("Pronto pra clipar")
                }
                InTexto {
                    Layout.fillWidth: true
                    tipo: "apoio"
                    text: !cl.cfg.ligado ? root.t("Ligue pra o atalho funcionar.")
                        : !Clips.hotkeyActive ? root.t("O app do NVIDIA usa Alt+F10 pro replay dele. Escolha outro atalho em Opções.")
                        : Clips.streaming ? root.t("No PlayStation o vídeo fica guardado na memória (agora %1 MB). Na aba Switch, a placa grava enquanto está aberta.").arg(Clips.bufferMegabytes)
                        : (cl.cfg.guardado.obs ? root.t("Funciona com o app minimizado, durante o jogo do PlayStation e da placa de captura e no OBS.") : root.t("Funciona com o app minimizado, durante o jogo do PlayStation e da placa de captura."))
                }
            }
            InBotao {
                visible: Clips.streaming
                tipo: "forte"
                text: root.t("Salvar agora")
                icone: "video"
                onClicked: Clips.saveNow()
            }
            InBotao {
                text: cl.cfg.ligado ? root.t("Desligar") : root.t("Ligar")
                tipo: cl.cfg.ligado ? "quieto" : "forte"
                onClicked: cl.cfg.ligar(!cl.cfg.ligado)
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: cl.cfg.ligado
            spacing: 8
            InIcone { nome: cl.cfg.autoLigado ? "check" : "info"; tamanho: 16; cor: cl.cfg.autoLigado ? root.tema.ok : root.tema.texto2; Layout.alignment: Qt.AlignVCenter }
            InTexto {
                Layout.fillWidth: true
                tipo: "pequeno"
                text: !cl.cfg.autoLigado ? root.t("Clipe automático desligado. Ligue em Opções pra o Play salvar sozinho os momentos fortes.")
                    : Clips.streaming ? (Clips.autoCount === 0 ? root.t("Clipe automático ligado: ainda nenhum momento forte nesta partida.") : Clips.autoCount === 1 ? root.t("Clipe automático ligado: 1 clipe salvo nesta partida.") : root.t("Clipe automático ligado: %1 clipes salvos nesta partida.").arg(Clips.autoCount))
                        + (Clips.micActive ? " " + root.t("Ouvindo o microfone (só o volume, nada é gravado).") : "")
                    : root.t("Clipe automático ligado: no PlayStation, o Play salva %1 s sozinho quando o jogo explode.").arg(cl.cfg.guardado.autoSegundos)
            }
        }
        InTexto {
            Layout.fillWidth: true
            visible: cl.aviso !== ""
            tipo: "pequeno"
            color: cl.avisoBom ? root.tema.ok : root.tema.alerta
            text: cl.aviso
        }
    }

    // ------------------------------------------------------------ opções
    InCartao {
        visible: cl.mostrarOpcoes && !cl.montando
        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 24
            rowSpacing: 14

            InTexto { text: root.t("Clipe automático"); font.weight: Font.DemiBold; Layout.preferredWidth: 180; Layout.alignment: Qt.AlignVCenter }
            Flow {
                Layout.fillWidth: true
                spacing: 12
                InOpcao { texto: root.t("Ligado"); marcada: cl.cfg.guardado.autoLigado; onClicked: cl.cfg.mudarAuto(true, cl.cfg.guardado.autoSegundos, cl.cfg.guardado.autoSensibilidade, cl.cfg.guardado.autoMic) }
                InOpcao { texto: root.t("Só no atalho"); marcada: !cl.cfg.guardado.autoLigado; onClicked: cl.cfg.mudarAuto(false, cl.cfg.guardado.autoSegundos, cl.cfg.guardado.autoSensibilidade, cl.cfg.guardado.autoMic) }
            }

            Item { visible: cl.cfg.guardado.autoLigado; Layout.preferredWidth: 1; Layout.preferredHeight: 1 }
            InTexto {
                visible: cl.cfg.guardado.autoLigado
                Layout.fillWidth: true
                Layout.topMargin: -8
                tipo: "pequeno"
                text: root.t("Em teste. O Play escolhe pela explosão de som, então acerta mais em jogo do que em live de conversa. No máximo 10 por hora, e o atalho continua valendo.")
            }

            InTexto { visible: cl.cfg.guardado.autoLigado; text: root.t("Tamanho do automático"); font.weight: Font.DemiBold; Layout.alignment: Qt.AlignVCenter }
            InEscolha {
                visible: cl.cfg.guardado.autoLigado
                Layout.preferredWidth: 320
                model: cl.cfg.duracoesAuto.map(s => root.t("%1 segundos").arg(s) + (s === 30 ? " " + root.t("(padrão)") : ""))
                currentIndex: Math.max(0, cl.cfg.duracoesAuto.indexOf(cl.cfg.guardado.autoSegundos))
                onActivated: (i) => cl.cfg.mudarAuto(true, cl.cfg.duracoesAuto[i], cl.cfg.guardado.autoSensibilidade, cl.cfg.guardado.autoMic)
            }

            InTexto { visible: cl.cfg.guardado.autoLigado; text: root.t("Quantos momentos"); font.weight: Font.DemiBold; Layout.alignment: Qt.AlignVCenter }
            InEscolha {
                visible: cl.cfg.guardado.autoLigado
                Layout.preferredWidth: 320
                model: [root.t("Poucos, só os mais fortes"), root.t("Médio (padrão)"), root.t("Muitos, qualquer pico")]
                currentIndex: cl.cfg.guardado.autoSensibilidade
                onActivated: (i) => cl.cfg.mudarAuto(true, cl.cfg.guardado.autoSegundos, i, cl.cfg.guardado.autoMic)
            }

            Item { visible: cl.cfg.guardado.autoLigado; Layout.preferredWidth: 1; Layout.preferredHeight: 1 }
            ColumnLayout {
                visible: cl.cfg.guardado.autoLigado
                spacing: 2
                InOpcao { caixa: true; texto: root.t("Ouvir o meu microfone também"); marcada: cl.cfg.guardado.autoMic; onClicked: cl.cfg.mudarAuto(true, cl.cfg.guardado.autoSegundos, cl.cfg.guardado.autoSensibilidade, !cl.cfg.guardado.autoMic) }
                InTexto { Layout.fillWidth: true; tipo: "pequeno"; text: root.t("Grito e risada contam como momento forte. O Play só mede o volume enquanto você joga; nada é gravado nem sai do PC.") }
            }

            InTexto { text: root.t("Atalho"); font.weight: Font.DemiBold; Layout.preferredWidth: 180; Layout.alignment: Qt.AlignVCenter; Layout.topMargin: 16 }
            InEscolha {
                Layout.topMargin: 16
                Layout.preferredWidth: 320
                model: cl.cfg.atalhos
                currentIndex: Math.max(0, cl.cfg.atalhos.indexOf(cl.cfg.atalho))
                onActivated: (i) => {
                    const ok = cl.cfg.mudarAtalho(cl.cfg.atalhos[i]);
                    cl.avisar(ok ? root.t("Atalho trocado pra %1.").arg(cl.cfg.atalhos[i]) : root.t("%1 já é de outro programa. Escolha outro.").arg(cl.cfg.atalhos[i]), ok);
                }
            }

            InTexto { text: root.t("Quanto guardar"); font.weight: Font.DemiBold; Layout.alignment: Qt.AlignVCenter }
            InEscolha {
                Layout.preferredWidth: 320
                model: cl.cfg.duracoes.map(s => (s < 60 ? root.t("%1 segundos").arg(s) : s === 60 ? root.t("1 minuto") : root.t("%1 minutos").arg(s % 60 ? root.numero((s / 60).toFixed(1)) : s / 60)) + (s === 90 ? " " + root.t("(padrão)") : ""))
                currentIndex: Math.max(0, cl.cfg.duracoes.indexOf(cl.cfg.segundos))
                onActivated: (i) => cl.cfg.mudarSegundos(cl.cfg.duracoes[i])
            }

            InTexto { text: root.t("Música nos editados"); font.weight: Font.DemiBold; Layout.alignment: Qt.AlignVCenter }
            RowLayout {
                spacing: 12
                InTexto { Layout.preferredWidth: 320; Layout.maximumWidth: 320; Layout.alignment: Qt.AlignVCenter; text: cl.cfg.guardado.edMusica === "" ? root.t("Desligada") : cl.cfg.guardado.edMusica; tipo: "apoio"; lineHeight: 1.0; elide: Text.ElideMiddle; wrapMode: Text.NoWrap }
                InBotao { text: cl.cfg.guardado.edMusica === "" ? root.t("Escolher pasta") : root.t("Trocar"); onClicked: escolhaMusica.open() }
                InBotao { visible: cl.cfg.guardado.edMusica !== ""; tipo: "quieto"; text: root.t("Desligar"); onClicked: cl.cfg.guardado.edMusica = "" }
            }

            InTexto { text: root.t("Pasta dos clipes"); font.weight: Font.DemiBold; Layout.alignment: Qt.AlignVCenter }
            RowLayout {
                spacing: 12
                InTexto { Layout.preferredWidth: 320; Layout.maximumWidth: 320; Layout.alignment: Qt.AlignVCenter; text: { cl.lista; return Clips.clipsDir(); } tipo: "apoio"; lineHeight: 1.0; elide: Text.ElideMiddle; wrapMode: Text.NoWrap }
                InBotao { text: root.t("Trocar"); onClicked: escolhaPasta.open() }
            }
        }

        Rectangle { Layout.fillWidth: true; Layout.topMargin: 8; height: 1; color: root.tema.linha }

        InTexto { tipo: "titulo"; text: root.t("Lives no OBS") }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            text: root.t("Com o OBS aberto, o mesmo atalho também salva o Replay Buffer dele. No OBS: Ferramentas > Configurações do servidor WebSocket > Habilitar, e ligue o Replay Buffer em Controles.")
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            InOpcao { Layout.alignment: Qt.AlignBottom; caixa: true; texto: root.t("Salvar no OBS também"); marcada: cl.cfg.guardado.obs; onClicked: cl.cfg.mudarObs(!cl.cfg.guardado.obs, Number(porta.text) || 4455, senha.text) }
            InCampo { id: porta; Layout.fillWidth: false; Layout.preferredWidth: 96; Layout.maximumWidth: 96; numerico: true; rotulo: root.t("Porta"); placeholderText: "4455"; text: String(cl.cfg.guardado.obsPorta); validator: IntValidator { bottom: 1; top: 65535 } }
            InCampo { id: senha; Layout.preferredWidth: 240; rotulo: root.t("Senha do WebSocket"); text: Clips.obsPassword(); echoMode: TextInput.Password }
            InBotao { Layout.alignment: Qt.AlignBottom; Layout.bottomMargin: 2; text: root.t("Testar"); onClicked: { cl.cfg.mudarObs(cl.cfg.guardado.obs, Number(porta.text) || 4455, senha.text); Clips.testObs(); } }
        }

    }

    // ------------------------------------------------------------ edição automática
    ClipesEdicao {
        visible: !cl.montando
        Layout.topMargin: 12
        largura: cl.largura
        onPedirEdicao: (c) => cl.abrirPedido(c)
    }

    function abrirPedido(c) {
        if (Edicao.estado === "editando" || Edicao.estado === "baixando" || Edicao.estado === "fila") {
            cl.avisar(root.t("Já tem um clipe na edição. Espere ele terminar ou cancele."), false);
            return;
        }
        pedidoEdicao.clipe = c;
        pedidoEdicao.open();
    }

    // ------------------------------------------------------------ biblioteca, por transmissão
    readonly property int total: {
        let n = 0;
        for (let i = 0; i < lista.length; i++) n += lista[i].clipes.length;
        return n;
    }

    // ------------------------------------------------------------ montar um vídeo com vários clipes + filtro
    InCartao {
        Layout.topMargin: 32
        visible: !cl.montando
        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: Number.POSITIVE_INFINITY
                spacing: 4
                InTexto { tipo: "titulo"; text: "Edita Como Eu" }
                InTexto {
                    Layout.fillWidth: true
                    tipo: "apoio"
                    text: cl.cfg.guardado.editaAuto ? root.t("Todo clipe novo vai sozinho pra bandeja do Edita Como Eu.")
                        : root.t("Marque os clipes abaixo e mande. Eles aparecem no Edita Como Eu pra você escolher.")
                }
            }
            InBotao {
                icone: "externo"
                text: root.t("Abrir o Edita Como Eu")
                // sem o Edita no PC, abre a montagem que mora dentro do Play
                onClicked: { if (!Clips.abrirEdita()) cl.abrirMontagem(); }
            }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: root.tema.linha }
        InChave {
            Layout.fillWidth: true
            texto: root.t("Mandar todo clipe novo pro Edita Como Eu")
            apoio: root.t("Em teste. Mais prático, um pouco menos preciso: com o Edita em “Gerar sozinho”, cada clipe já sai editado.")
            ligada: cl.cfg.guardado.editaAuto
            onClicked: { cl.cfg.guardado.editaAuto = !cl.cfg.guardado.editaAuto; cl.editarAviso("", true); if (cl.cfg.guardado.editaAuto) cl.marcados = ({}); }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: !cl.cfg.guardado.editaAuto
            spacing: 12
            InTexto {
                Layout.fillWidth: true
                Layout.maximumWidth: Number.POSITIVE_INFINITY   // o texto estica e os botões ficam na borda
                tipo: "apoio"
                text: cl.total === 0 ? root.t("Os clipes que você salvar aparecem abaixo pra marcar.")
                    : cl.nMarcados === 0 ? root.t("Nenhum clipe marcado") : cl.nMarcados === 1 ? root.t("1 clipe marcado") : root.t("%1 clipes marcados").arg(cl.nMarcados)
            }
            InBotao { visible: cl.nMarcados > 0; text: root.t("Desmarcar"); onClicked: cl.marcados = ({}) }
            InBotao { tipo: "forte"; icone: "enviar"; enabled: cl.nMarcados > 0; opacity: enabled ? 1 : 0.45; text: root.t("Mandar os marcados"); onClicked: cl.mandarMarcados() }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: cl.editaAviso !== "" || (cl.edita.pendentes > 0 && !cl.edita.instalado)
            spacing: 8
            InIcone { nome: cl.editaAvisoBom && cl.editaAviso !== "" ? "check" : "info"; tamanho: 16; cor: cl.editaAvisoBom && cl.editaAviso !== "" ? root.tema.ok : root.tema.quente; Layout.alignment: Qt.AlignVCenter }
            InTexto {
                Layout.fillWidth: true
                Layout.maximumWidth: Number.POSITIVE_INFINITY   // o aviso estica e o "Abrir agora" fica na borda
                Layout.alignment: Qt.AlignVCenter
                tipo: "pequeno"
                color: cl.editaAvisoBom && cl.editaAviso !== "" ? root.tema.ok : root.tema.quente
                text: cl.editaAviso !== "" ? cl.editaAviso
                    : cl.edita.pendentes === 1 ? root.t("O Edita Como Eu não está neste PC. 1 clipe guardado vai sozinho quando ele estiver.")
                    : root.t("O Edita Como Eu não está neste PC. %1 clipes guardados vão sozinhos quando ele estiver.").arg(cl.edita.pendentes)
            }
        }
    }

    // filtro da grade de clipes (fora do cartão do Edita Como Eu: ele filtra a lista, não escolhe o que vai pra edição)
    RowLayout {
        visible: !cl.montando && cl.total > 0
        Layout.fillWidth: true
        Layout.topMargin: 24
        spacing: 12
        InTexto { tipo: "rotulo"; text: root.t("Mostrar"); Layout.alignment: Qt.AlignVCenter }
        InOpcao { texto: root.t("Todos"); marcada: cl.filtro === "todos"; onClicked: cl.filtro = "todos" }
        InOpcao { texto: root.t("Automáticos"); marcada: cl.filtro === "auto"; onClicked: cl.filtro = "auto" }
        InOpcao { texto: root.t("Salvos por você"); marcada: cl.filtro === "voce"; onClicked: cl.filtro = "voce" }
        Item { Layout.fillWidth: true }
    }

    InCartao {
        Layout.topMargin: 12
        visible: cl.total === 0 && !cl.montando
        InTexto { tipo: "titulo"; text: root.t("Nenhum clipe ainda"); Layout.bottomMargin: -8 }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            text: cl.cfg.autoLigado ? root.t("Durante o jogo, o Play salva sozinho os momentos fortes, e %1 salva na hora que você quiser. Os clipes aparecem aqui.").arg(cl.cfg.atalho)
                : root.t("Durante o jogo, aperte %1. O clipe vai pra sua pasta e aparece aqui.").arg(cl.cfg.atalho)
        }
    }

    Repeater {
        model: cl.total > 0 ? cl.lista : []
        delegate: ColumnLayout {
            id: sessao
            required property var modelData
            readonly property var filtrados: { cl.filtro; return modelData.clipes.filter(c => cl.passaFiltro(c)); }
            readonly property bool todosMarcados: { cl.marcados; return filtrados.length > 0 && filtrados.every(c => !!cl.marcados[c.caminho]); }
            Layout.fillWidth: true
            Layout.topMargin: 12
            visible: !cl.montando && filtrados.length > 0
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                InTexto {
                    tipo: "rotulo"
                    Layout.alignment: Qt.AlignBaseline
                    wrapMode: Text.NoWrap
                    text: {
                        if (sessao.modelData.atual) return root.t("Clipes desta transmissão");
                        const m = /^(\d{4})-(\d{2})-(\d{2}) (\d{2})-(\d{2}) (.*)$/.exec(sessao.modelData.nome);
                        return m ? (root.lingua.en ? m[2] + "/" + m[3] : m[3] + "/" + m[2]) + " " + m[4] + ":" + m[5] + " · " + m[6] : root.t(sessao.modelData.nome);
                    }
                }
                InTexto { tipo: "pequeno"; Layout.alignment: Qt.AlignBaseline; lineHeight: 1.0; lineHeightMode: Text.ProportionalHeight; wrapMode: Text.NoWrap; text: (sessao.filtrados.length === 1 ? root.t("1 clipe") : root.t("%1 clipes").arg(sessao.filtrados.length)) }
                Item { Layout.fillWidth: true }
                InBotao { visible: !cl.cfg.guardado.editaAuto; text: sessao.todosMarcados ? root.t("Desmarcar todos") : root.t("Marcar todos"); onClicked: cl.marcarTodos(sessao.filtrados, !sessao.todosMarcados) }
                InBotao { text: root.t("Abrir pasta"); icone: "externo"; onClicked: Edicao.abrirPasta(sessao.modelData.pasta) }
            }

            GridLayout {
                id: grade
                Layout.fillWidth: true
                columns: Math.max(1, Math.floor((cl.largura + 16) / 340))
                readonly property real larguraCartao: (cl.largura - (columns - 1) * columnSpacing) / columns
                columnSpacing: 16
                rowSpacing: 16
                Repeater {
                    model: sessao.filtrados
                    delegate: Rectangle {
                        id: item
                        required property var modelData
                        readonly property bool marcado: { cl.marcados; return !!cl.marcados[modelData.caminho]; }
                        border.width: marcado ? 2 : 0
                        border.color: root.tema.destaque
                        Layout.preferredWidth: grade.larguraCartao
                        Layout.alignment: Qt.AlignTop
                        implicitHeight: col.implicitHeight
                        color: root.tema.sup
                        ColumnLayout {
                            id: col
                            anchors { left: parent.left; right: parent.right }
                            spacing: 0
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: width * 9 / 16
                                color: "black"
                                Image {
                                    anchors.fill: parent
                                    source: item.modelData.miniatura || ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: 480
                                }
                                Rectangle {
                                    anchors { right: parent.right; bottom: parent.bottom; margins: 8 }
                                    width: dur.implicitWidth + 12; height: 24
                                    color: Qt.rgba(0, 0, 0, 0.75)
                                    visible: !!item.modelData.segundos
                                    Text { id: dur; anchors.centerIn: parent; color: "white"; font.family: root.tema.mono; font.pixelSize: 13
                                        text: { const s = Math.round(item.modelData.segundos || 0); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); } }
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Edicao.abrirVideo(item.modelData.caminho) }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.maximumWidth: Number.POSITIVE_INFINITY   // a coluna estica mesmo com parágrafo de 680 px; o botão fica na borda
                                Layout.margins: 16
                                spacing: 4
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    InTexto { text: Qt.formatDateTime(item.modelData.criado, "HH:mm"); font.family: root.tema.mono; wrapMode: Text.NoWrap }
                                    InTexto {
                                        Layout.fillWidth: true
                                        tipo: "pequeno"; elide: Text.ElideRight; wrapMode: Text.NoWrap
                                        text: item.modelData.origem === "auto" ? root.t("automático") : item.modelData.origem === "atalho" ? root.t("no atalho")
                                            : item.modelData.origem === "botao" ? root.t("no botão") : item.modelData.origem === "placa" ? root.t("da placa") : ""
                                    }
                                    // já foi? "No Edita Como Eu" (está na caixa dele) ou "Guardado pro Edita" (Edita não está no PC)
                                    Row {
                                        visible: item.modelData.edita === "enviado" || item.modelData.edita === "guardado"
                                        spacing: 6
                                        Layout.alignment: Qt.AlignVCenter
                                        InIcone { nome: item.modelData.edita === "enviado" ? "check" : "relogio"; tamanho: 14; cor: item.modelData.edita === "enviado" ? root.tema.ok : root.tema.quente; anchors.verticalCenter: parent.verticalCenter }
                                        InTexto {
                                            tipo: "pequeno"; wrapMode: Text.NoWrap
                                            color: item.modelData.edita === "enviado" ? root.tema.ok : root.tema.quente
                                            text: item.modelData.edita === "enviado" ? root.t("No Edita Como Eu") : root.t("Guardado pro Edita")
                                        }
                                    }
                                }
                                InTexto { tipo: "pequeno"; font.family: root.tema.mono; font.pixelSize: 13; text: root.numero(item.modelData.tamanhoMb) + " MB" }
                                RowLayout {
                                    Layout.topMargin: 6
                                    Layout.fillWidth: true
                                    visible: !cl.cfg.guardado.editaAuto
                                    spacing: 8
                                    InOpcao {
                                        caixa: true
                                        texto: root.t("Marcar pro Edita")
                                        marcada: item.marcado
                                        onClicked: cl.marcar(item.modelData)
                                    }
                                }
                                RowLayout {
                                    Layout.topMargin: 4
                                    spacing: 8
                                    InBotao {
                                        text: root.t("Editar no Play")
                                        icone: "video"
                                        onClicked: cl.abrirPedido(item.modelData)
                                    }
                                    Item { Layout.fillWidth: true }
                                    InBotao {
                                        tipo: "quieto"; icone: "jogar"
                                        Accessible.name: root.t("Assistir")
                                        dica: root.t("Assistir")
                                        onClicked: Edicao.abrirVideo(item.modelData.caminho)
                                    }
                                    InBotao {
                                        tipo: "quieto"; icone: "lixo"
                                        Accessible.name: root.t("Apagar clipe")
                                        dica: root.t("Apagar (vai pra Lixeira)")
                                        onClicked: root.showConfirmDialog(root.t("Apagar clipe"), root.t("Mandar este clipe pra Lixeira do Windows? Dá pra recuperar de lá."), () => Clips.trash(item.modelData.caminho), null, root.t("Mandar pra Lixeira"), true)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    EdicaoPedido {
        id: pedidoEdicao
        onMarcarCamera: (c) => { marcaCamera.clipe = c; marcaCamera.open(); }
    }
    EdicaoCamera {
        id: marcaCamera
        onClosed: if (pedidoEdicao.clipe.caminho && !pedidoEdicao.visible && Edicao.estado !== "editando") pedidoEdicao.open()
    }

    FolderDialog {
        id: escolhaMusica
        title: root.t("Pasta com as suas músicas")
        onAccepted: cl.cfg.guardado.edMusica = decodeURIComponent(selectedFolder.toString().replace(/^file:\/{3}/, ""))
    }

    FolderDialog {
        id: escolhaPasta
        title: root.t("Pasta dos clipes")
        onAccepted: {
            cl.cfg.mudarPasta(decodeURIComponent(selectedFolder.toString().replace(/^file:\/{3}/, "")));
            cl.recarregar();
        }
    }
}
