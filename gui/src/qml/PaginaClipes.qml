// Aba Clipes: o atalho que guarda os últimos segundos, a edição automática (ClipesEdicao) e a biblioteca.
// Cada clipe tem "Mandar pra edição": abre a caixa do pedido (EdicaoPedido) e o vídeo sai pronto pra postar.
// Clipe automático: o Play salva sozinho os momentos fortes (som do jogo e, se a pessoa quiser, o microfone).
// Edita Como Eu: todo clipe salvo aparece lá pra escolher. A pessoa marca os que vão pra edição e abre, ou liga a
// edição automática (cada clipe salvo entra numa fila e sai editado sozinho).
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

    // edição automática: fila dos clipes salvos, um por vez
    property var filaEdicao: []
    function entrarNaFila(caminho) {
        if (!cfg.guardado.edAuto || !caminho) return;
        filaEdicao = filaEdicao.concat([caminho]);
    }
    Connections {
        target: Clips
        function onClipSaved(path, title, seconds) { cl.entrarNaFila(path); }
        function onAutoClipSaved(path, score) { cl.entrarNaFila(path); }
    }
    Timer {
        interval: 4000
        repeat: true
        running: cl.filaEdicao.length > 0
        onTriggered: {
            if (cl.montando || !(Edicao.estado === "livre" || Edicao.estado === "pronto")) return;
            const c = cl.filaEdicao[0];
            cl.filaEdicao = cl.filaEdicao.slice(1);
            const est = cl.cfg.guardado.edEstilo;
            Edicao.editar(c, { pedido: "", layout: cl.cfg.guardado.edLayout, estilo: est === "nenhuma" ? "" : est,
                               semLegenda: est === "nenhuma", camera: cl.cfg.camera, musica: cl.cfg.guardado.edMusica });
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

            InTexto { text: root.t("Edição dos clipes"); font.weight: Font.DemiBold; Layout.preferredWidth: 180; Layout.alignment: Qt.AlignVCenter; Layout.topMargin: 16 }
            Flow {
                Layout.fillWidth: true
                Layout.topMargin: 16
                spacing: 12
                InOpcao { texto: root.t("Eu escolho quais vão"); marcada: !cl.cfg.guardado.edAuto; onClicked: cl.cfg.guardado.edAuto = false }
                InOpcao { texto: root.t("Todo clipe salvo vai sozinho"); marcada: cl.cfg.guardado.edAuto; onClicked: cl.cfg.guardado.edAuto = true }
            }
            Item { visible: cl.cfg.guardado.edAuto; Layout.preferredWidth: 1; Layout.preferredHeight: 1 }
            InTexto {
                visible: cl.cfg.guardado.edAuto
                Layout.fillWidth: true
                Layout.topMargin: -8
                tipo: "pequeno"
                text: root.t("Cada clipe sai na vertical, com legenda, na pasta Editados. Um por vez, depois que o jogo fecha.")
                      + (cl.filaEdicao.length > 0 ? " " + root.t("%1 na fila agora.").arg(cl.filaEdicao.length) : "")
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
        Layout.topMargin: 12
        visible: !cl.montando && cl.total > 0
        marcado: cl.nMarcados > 0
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
                    text: cl.nMarcados === 0 ? root.t("Todo clipe salvo aparece lá pra escolher. Marque os clipes abaixo e mande, ou abra e escolha lá dentro.")
                        : cl.nMarcados === 1 ? root.t("1 clipe marcado.") : root.t("%1 clipes marcados.").arg(cl.nMarcados)
                }
            }
            InBotao { visible: cl.nMarcados > 0; tipo: "quieto"; text: root.t("Desmarcar"); onClicked: cl.marcados = ({}) }
            InBotao { tipo: "forte"; icone: "video"; text: cl.nMarcados > 0 ? root.t("Mandar pro Edita Como Eu") : root.t("Abrir o Edita Como Eu"); onClicked: cl.abrirMontagem() }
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
                InBotao { tipo: "quieto"; text: sessao.todosMarcados ? root.t("Desmarcar todos") : root.t("Marcar todos"); onClicked: cl.marcarTodos(sessao.filtrados, !sessao.todosMarcados) }
                InBotao { tipo: "quieto"; text: root.t("Abrir pasta"); icone: "externo"; onClicked: Edicao.abrirPasta(sessao.modelData.pasta) }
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
                                }
                                InTexto { tipo: "pequeno"; font.family: root.tema.mono; font.pixelSize: 13; text: root.numero(item.modelData.tamanhoMb) + " MB" }
                                InOpcao {
                                    Layout.topMargin: 6
                                    caixa: true
                                    texto: root.t("Marcar pra montagem")
                                    marcada: item.marcado
                                    onClicked: cl.marcar(item.modelData)
                                }
                                RowLayout {
                                    Layout.topMargin: 4
                                    spacing: 8
                                    InBotao {
                                        text: root.t("Mandar pra edição")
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
