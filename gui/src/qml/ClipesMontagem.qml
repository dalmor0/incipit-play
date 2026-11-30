// Edita Como Eu dentro do Play: os clipes (e vídeos do PC) viram um vídeo só. A pessoa descreve o que quer e cola o
// roteiro se tiver; "Pesquisar e mostrar as opções" traz os trechos pra ela aprovar, negar, pedir mudança e mudar a
// ordem; "Gerar automático" escolhe e já monta. A escolha usa o Claude da conta da pessoa (chave dela em
// Configurações > Contas conectadas) ou, sem chave, o motor local.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Basic as B
import QtQuick.Dialogs

import org.streetpea.chiaking

ColumnLayout {
    id: mt
    property real largura: 800
    property var trechos: []
    property string formato: "horizontal"
    property string pedido: ""
    property string quem: ""          // claude | local | "" (ainda ninguém sugeriu)
    property string explicacao: ""
    property string aviso: ""
    property string roteiro: ""
    property bool automatico: false   // "Gerar automático": monta assim que a sugestão chegar
    property bool escolhendoClipes: false
    property var biblioteca: []
    property var notas: ({})          // pedido de mudança por trecho (chave: clipe@início), fora de "trechos"
    property int proximoUid: 1
    function uid() { proximoUid = proximoUid + 1; return "t" + proximoUid; }
    function temNota(n, t) { return (n[chaveTrecho(t)] || "").trim() !== ""; }
    function chaveTrecho(t) { return t.uid || (chave(t.clipe) + "@" + Number(t.inicio).toFixed(2)); }
    function nomeSessao(n) {
        const m = /^(\d{4})-(\d{2})-(\d{2}) (\d{2})-(\d{2}) (.*)$/.exec(n || "");
        return m ? (root.lingua.en ? m[2] + "/" + m[3] : m[3] + "/" + m[2]) + " " + m[4] + ":" + m[5] + " · " + m[6] : root.t(n || "");
    }
    signal voltar()
    spacing: 16

    readonly property bool minha: Edicao.modo === "sugerir" || Edicao.modo === "montar"
    readonly property bool rodando: minha && (Edicao.estado === "editando" || Edicao.estado === "baixando" || Edicao.estado === "fila")
    readonly property bool ocupadaPorOutra: !minha && (Edicao.estado === "editando" || Edicao.estado === "baixando" || Edicao.estado === "fila")
    readonly property var entram: trechos.filter(t => t.entra)
    readonly property real total: entram.reduce((a, t) => a + Math.max(0, Math.min(t.fim, t.duracao || t.fim) - t.inicio), 0)
    readonly property int nNotas: { notas; trechos; return trechos.filter(t => (notas[chaveTrecho(t)] || "").trim() !== "").length; }
    readonly property bool temDoPc: trechos.some(t => t.origem === "pc" && !(t.duracao > 0))

    function chave(c) { return String(c || "").replace(/\\/g, "/").toLowerCase(); }
    function tempo(s) {
        s = Math.max(0, s || 0);
        const m = Math.floor(s / 60), r = s - m * 60;
        return m + ":" + (r < 10 ? "0" : "") + r.toFixed(1);
    }
    function tempoCurto(s) { s = Math.round(Math.max(0, s || 0)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }

    // começa com cada clipe inteiro: dá pra exportar na hora, sem esperar sugestão
    function iniciar(clipes) {
        trechos = clipes.map(c => ({ clipe: c.caminho, nome: c.nome, miniatura: c.miniatura || "", criado: c.criado,
                                     origem: c.origem || "", duracao: c.segundos || 0, inicio: 0, fim: c.segundos || 0,
                                     motivo: "", entra: true, nota: "", alterando: false, uid: uid() }));
        quem = ""; explicacao = ""; aviso = ""; automatico = false; escolhendoClipes = false; notas = ({});
        if (Edicao.estado === "pronto" || Edicao.estado === "erro") Edicao.fechar();
    }
    function mudar(i, campo, valor) {
        const t = trechos.slice();
        t[i] = Object.assign({}, t[i]);
        t[i][campo] = valor;
        if (campo === "inicio") t[i].inicio = Math.max(0, Math.min(valor, t[i].fim - 1));
        if (campo === "fim") t[i].fim = Math.min(t[i].duracao || valor, Math.max(valor, t[i].inicio + 1));
        trechos = t;
    }
    function mover(i, d) {
        const j = i + d;
        if (j < 0 || j >= trechos.length) return;
        const t = trechos.slice();
        const x = t[i]; t[i] = t[j]; t[j] = x;
        trechos = t;
    }
    function trechoDe(c) {
        const s = c.segundos || 0;
        return { clipe: c.caminho, nome: c.nome, miniatura: c.miniatura || "", criado: c.criado, origem: c.origem || "",
                 duracao: s, inicio: 0, fim: s > 0 ? s : 36000, motivo: "", entra: true, nota: "", alterando: false, uid: uid() };
    }
    function adicionar(c) {
        if (trechos.some(t => chave(t.clipe) === chave(c.caminho))) return;
        trechos = trechos.concat([trechoDe(c)]);
    }
    function lista() {
        const vistos = {}, l = [];
        for (const t of trechos) { const k = chave(t.clipe); if (!vistos[k]) { vistos[k] = true; l.push(t.clipe); } }
        return l;
    }
    // comMudancas: manda a lista da tela com os pedidos de mudança de cada trecho
    function sugerir(comMudancas) {
        aviso = "";
        Edicao.sugerirEdicao({ clipes: lista(), pedido: pedido, roteiro: roteiro, formato: formato,
                               anteriores: comMudancas ? trechos.map(t => ({ clipe: t.clipe, inicio: t.inicio, fim: t.fim, entra: t.entra, nota: notas[chaveTrecho(t)] || "" })) : [] });
    }
    function gerarAutomatico() { automatico = true; sugerir(nNotas > 0 && Edicao.claudeConectado); }
    function gerar() { Edicao.montar(entram, formato, nome.text.trim() !== "" ? nome.text : "Edita Como Eu"); }
    function aplicarSugestao(r) {
        const base = {};
        for (const t of trechos) if (!base[chave(t.clipe)]) base[chave(t.clipe)] = t;
        const usados = {}, novos = [];
        for (const s of (r.trechos || [])) {
            const b = base[chave(s.clipe)];
            if (!b) continue;
            usados[chave(s.clipe)] = true;
            novos.push(Object.assign({}, b, { inicio: s.inicio, fim: s.fim, motivo: s.motivo || "", entra: true, nota: "", alterando: false, uid: uid() }));
        }
        // o que ficou de fora continua na lista, desmarcado: a pessoa pode pôr de volta
        for (const k in base) if (!usados[k]) novos.push(Object.assign({}, base[k], { inicio: 0, fim: base[k].duracao || base[k].fim, motivo: root.t("Ficou de fora da sugestão."), entra: false, nota: "", alterando: false, uid: uid() }));
        // a duração dos vídeos do PC chega na sugestão
        const dur = {};
        for (const c of (r.clipes || [])) dur[chave(c.clipe)] = c.duracao;
        for (const t of novos) if (!(t.duracao > 0) && dur[chave(t.clipe)]) { t.duracao = dur[chave(t.clipe)]; t.fim = Math.min(t.fim, t.duracao); }
        trechos = novos;
        notas = ({});
        quem = r.quem || "local";
        explicacao = r.explicacao || "";
        aviso = r.aviso ? root.t(r.aviso) : "";
        if (r.titulo && nome.text === "") nome.text = r.titulo;
    }

    Connections {
        target: Edicao
        function onTerminou(ok) {
            if (ok && Edicao.modo === "sugerir" && Edicao.resultado.tipo === "sugestao") {
                mt.aplicarSugestao(Edicao.resultado);
                Edicao.fechar();
                if (mt.automatico) { mt.automatico = false; Qt.callLater(mt.gerar); }
            } else if (!ok) {
                mt.automatico = false;
            }
        }
    }

    // ------------------------------------------------------------ cabeçalho
    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        ColumnLayout {
            Layout.fillWidth: true
            Layout.maximumWidth: Number.POSITIVE_INFINITY
            spacing: 2
            InTexto { tipo: "secao"; text: "Edita Como Eu" }
            InTexto {
                tipo: "apoio"
                text: mt.trechos.length === 0 ? root.t("Nada escolhido ainda")
                      : (mt.entram.length === 1 ? root.t("1 trecho entra") : root.t("%1 trechos entram").arg(mt.entram.length))
                      + " · " + mt.tempoCurto(mt.total) + (mt.trechos.length > mt.entram.length ? " · " + root.t("%1 fora").arg(mt.trechos.length - mt.entram.length) : "")
            }
        }
        InBotao { tipo: "quieto"; icone: "voltar"; text: root.t("Voltar aos clipes"); enabled: !mt.rodando; onClicked: mt.voltar() }
    }

    FileDialog {
        id: escolherVideo
        title: root.t("Escolha o vídeo")
        nameFilters: [root.t("Vídeos (*.mp4 *.mov *.mkv *.webm)")]
        fileMode: FileDialog.OpenFiles
        onAccepted: {
            for (const u of selectedFiles) {
                const r = Edicao.adicionarVideo(u);
                if (r.erro) { mt.aviso = root.t(r.erro); continue; }
                mt.adicionar(r);
            }
        }
    }

    // ------------------------------------------------------------ 1. material, descrição e roteiro
    InCartao {
        InTexto { tipo: "titulo"; text: root.t("1. O que vai pra edição"); Layout.bottomMargin: -8 }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            text: mt.trechos.length === 0 ? root.t("Nenhum vídeo ainda. Traga clipes do Play ou um vídeo do PC.")
                : mt.trechos.length === 1 ? root.t("1 vídeo.") : root.t("%1 vídeos.").arg(mt.trechos.length)
        }
        Flow {
            Layout.fillWidth: true
            spacing: 12
            InBotao {
                icone: "video"
                enabled: !mt.rodando
                text: mt.escolhendoClipes ? root.t("Fechar a lista de clipes") : root.t("Trazer clipes do Play")
                onClicked: { mt.escolhendoClipes = !mt.escolhendoClipes; if (mt.escolhendoClipes) mt.biblioteca = Clips.library(); }
            }
            InBotao { icone: "mais"; text: root.t("Adicionar vídeo do PC"); enabled: !mt.rodando; onClicked: escolherVideo.open() }
        }
        // todos os clipes salvos no Play aparecem aqui pra escolher
        ColumnLayout {
            visible: mt.escolhendoClipes
            Layout.fillWidth: true
            Layout.topMargin: 4
            Layout.bottomMargin: 16
            spacing: 20
            Repeater {
                model: mt.escolhendoClipes ? mt.biblioteca.slice(0, 6) : []
                delegate: ColumnLayout {
                    id: ses
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 8
                    visible: (ses.modelData.clipes || []).length > 0
                    InTexto { tipo: "rotulo"; text: mt.nomeSessao(ses.modelData.nome) }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 8
                        Repeater {
                            model: (ses.modelData.clipes || []).slice(0, 24)
                            delegate: InBotao {
                                id: bc
                                required property var modelData
                                readonly property bool dentro: { mt.trechos; return mt.trechos.some(t => mt.chave(t.clipe) === mt.chave(bc.modelData.caminho)); }
                                compacto: true
                                tipo: dentro ? "forte" : "normal"
                                text: Qt.formatDateTime(bc.modelData.criado, "HH:mm") + " · " + mt.tempoCurto(bc.modelData.segundos) + (bc.modelData.origem === "auto" ? " · " + root.t("automático") : "")
                                Accessible.name: (dentro ? root.t("Tirar o clipe das %1") : root.t("Trazer o clipe das %1")).arg(Qt.formatDateTime(bc.modelData.criado, "HH:mm"))
                                onClicked: {
                                    if (dentro) mt.trechos = mt.trechos.filter(t => mt.chave(t.clipe) !== mt.chave(bc.modelData.caminho));
                                    else mt.adicionar(bc.modelData);
                                }
                            }
                        }
                    }
                }
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6
            InTexto { text: root.t("Descreva o que você quer"); font.weight: Font.DemiBold }
            B.TextArea {
                id: campoPedido
                Layout.fillWidth: true
                Layout.maximumWidth: 760
                Layout.preferredHeight: 72
                wrapMode: TextEdit.Wrap
                leftPadding: 14; rightPadding: 14; topPadding: 12; bottomPadding: 12
                font.family: root.tema.sans; font.pixelSize: 16
                color: root.tema.texto
                placeholderText: root.t("Ex.: as fugas da noite, uns 40 segundos, começando pela mais tensa")
                placeholderTextColor: root.tema.texto2
                selectionColor: root.tema.destaque
                selectedTextColor: root.tema.sobreDestaque
                Accessible.name: root.t("Descreva o que você quer")
                text: mt.pedido
                onTextChanged: { if (length > 2000) remove(2000, length); mt.pedido = text; }
                background: Rectangle { color: root.tema.fundo; border.width: campoPedido.activeFocus ? 2 : 1; border.color: campoPedido.activeFocus ? root.tema.texto : root.tema.borda }
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6
            InTexto { text: root.t("Roteiro (opcional)"); font.weight: Font.DemiBold }
            B.TextArea {
                id: campoRoteiro
                Layout.fillWidth: true
                Layout.maximumWidth: 760
                Layout.preferredHeight: 120
                wrapMode: TextEdit.Wrap
                leftPadding: 14; rightPadding: 14; topPadding: 12; bottomPadding: 12
                font.family: root.tema.sans; font.pixelSize: 16
                color: root.tema.texto
                placeholderText: root.t("Cole aqui o roteiro, se tiver.")
                placeholderTextColor: root.tema.texto2
                selectionColor: root.tema.destaque
                selectedTextColor: root.tema.sobreDestaque
                Accessible.name: root.t("Roteiro")
                text: mt.roteiro
                onTextChanged: { if (length > 20000) remove(20000, length); mt.roteiro = text; }
                background: Rectangle { color: root.tema.fundo; border.width: campoRoteiro.activeFocus ? 2 : 1; border.color: campoRoteiro.activeFocus ? root.tema.texto : root.tema.borda }
            }
            InTexto { Layout.fillWidth: true; tipo: "pequeno"; text: root.t("Quanto mais detalhado o roteiro, mais precisa fica a edição: o Claude segue a ordem dele e procura cada parte na fala.") }
        }
        Flow {
            Layout.fillWidth: true
            spacing: 12
            InOpcao { texto: root.t("Horizontal (YouTube)"); marcada: mt.formato === "horizontal"; onClicked: mt.formato = "horizontal" }
            InOpcao { texto: root.t("Vertical (Reels, TikTok, Shorts)"); marcada: mt.formato === "vertical"; onClicked: mt.formato = "vertical" }
        }
        Flow {
            Layout.fillWidth: true
            spacing: 12
            InBotao {
                tipo: "forte"
                icone: "busca"
                enabled: !mt.rodando && !mt.ocupadaPorOutra && mt.trechos.length > 0
                text: mt.rodando && Edicao.modo === "sugerir" && !mt.automatico ? root.t("Pesquisando...") : root.t("Pesquisar e mostrar as opções")
                onClicked: mt.sugerir(false)
            }
            InBotao {
                icone: "video"
                enabled: !mt.rodando && !mt.ocupadaPorOutra && mt.trechos.length > 0
                text: mt.rodando && mt.automatico ? root.t("Gerando...") : root.t("Gerar automático")
                onClicked: mt.gerarAutomatico()
            }
            InBotao {
                visible: !Edicao.claudeConectado
                tipo: "quieto"
                icone: "chave"
                text: root.t("Conectar o Claude")
                onClicked: root.irParaConfig("contas")
            }
        }
        InTexto {
            Layout.fillWidth: true
            tipo: "pequeno"
            text: root.t("Gerar automático é mais prático: escolhe e já monta, sem passar pela sua aprovação. Perde um pouco de precisão.")
                  + " " + (Edicao.claudeConectado ? root.t("A escolha usa o Claude da sua conta.") : root.t("Sem o Claude conectado, o Play escolhe pelo volume e pela imagem, e o roteiro fica de fora."))
        }
        InTexto {
            Layout.fillWidth: true
            visible: mt.ocupadaPorOutra
            tipo: "pequeno"
            color: root.tema.alerta
            text: root.t("Tem um clipe na edição agora. O Edita Como Eu começa quando ele terminar.")
        }
        InTexto {
            Layout.fillWidth: true
            visible: mt.aviso !== ""
            tipo: "pequeno"
            color: root.tema.alerta
            text: mt.aviso
        }
    }

    // ------------------------------------------------------------ andamento (sugerir ou montar)
    InCartao {
        visible: mt.rodando || (mt.minha && Edicao.estado === "erro")
        marcado: mt.rodando
        InTexto {
            tipo: "titulo"
            text: Edicao.estado === "erro" ? root.t("Não deu certo")
                : Edicao.estado === "fila" ? root.t("Esperando o jogo fechar")
                : Edicao.modo === "montar" ? root.t("Gerando a edição")
                : mt.automatico ? root.t("Escolhendo e já montando") : root.t("Pesquisando as opções")
        }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            color: Edicao.estado === "erro" ? root.tema.alerta : root.tema.texto2
            text: Edicao.estado === "erro" ? root.t(Edicao.motivo) : root.t(Edicao.etapa)
        }
        Rectangle {
            visible: mt.rodando && Edicao.estado !== "fila"
            Layout.fillWidth: true
            Layout.maximumWidth: 560
            height: 6
            color: root.tema.sup3
            Rectangle { width: parent.width * Math.max(0.02, Edicao.pct / 100); height: parent.height; color: root.tema.destaque }
        }
        RowLayout {
            spacing: 12
            InBotao { visible: Edicao.estado === "fila"; text: root.t("Fazer agora"); onClicked: Edicao.editarAgora() }
            InBotao { visible: mt.rodando; tipo: "quieto"; text: root.t("Cancelar"); onClicked: Edicao.cancelar() }
            InBotao { visible: Edicao.estado === "erro"; text: root.t("Fechar"); onClicked: Edicao.fechar() }
        }
    }

    // ------------------------------------------------------------ pronto
    InCartao {
        visible: mt.minha && Edicao.modo === "montar" && Edicao.estado === "pronto"
        marcado: true
        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            Rectangle {
                Layout.preferredWidth: mt.formato === "vertical" ? 90 : 213
                Layout.preferredHeight: mt.formato === "vertical" ? 160 : 120
                color: "black"
                Image { anchors.fill: parent; source: Edicao.resultado.miniaturaUrl || ""; fillMode: Image.PreserveAspectFit; asynchronous: true }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                InTexto { tipo: "titulo"; text: root.t("Edição pronta") }
                InTexto {
                    Layout.fillWidth: true
                    tipo: "apoio"
                    text: mt.tempoCurto(Edicao.resultado.duracao) + " · " + (Edicao.resultado.formato === "vertical" ? root.t("vertical") : root.t("horizontal"))
                          + " · " + root.t("salvo em Editados, na pasta dos clipes")
                }
                RowLayout {
                    Layout.topMargin: 8
                    spacing: 12
                    InBotao { tipo: "forte"; icone: "jogar"; text: root.t("Assistir"); onClicked: Edicao.abrirVideo(Edicao.resultado.arquivo) }
                    InBotao { icone: "externo"; text: root.t("Mostrar na pasta"); onClicked: Edicao.mostrarNaPasta(Edicao.resultado.arquivo) }
                    InBotao { tipo: "quieto"; text: root.t("Fechar"); onClicked: Edicao.fechar() }
                }
            }
        }
    }

    // ------------------------------------------------------------ trechos
    InCartao {
        color: "transparent"
        Layout.topMargin: 8
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: Number.POSITIVE_INFINITY
                spacing: 2
                InTexto { tipo: "titulo"; text: root.t("2. Opções pra aprovar, na ordem do vídeo") }
                InTexto {
                    Layout.fillWidth: true
                    tipo: "apoio"
                    text: mt.quem === "claude" ? root.t("Trechos escolhidos pelo Claude da sua conta.") + (mt.explicacao !== "" ? " " + mt.explicacao : "")
                        : mt.quem === "local" ? root.t("Trechos escolhidos pelo Play.")
                        : root.t("Por enquanto cada vídeo entra inteiro. Pesquise as opções pra receber os trechos.")
                }
            }
            InBotao {
                visible: mt.nNotas > 0 && Edicao.claudeConectado
                tipo: "forte"
                enabled: !mt.rodando && !mt.ocupadaPorOutra
                text: mt.nNotas === 1 ? root.t("Refazer com 1 mudança") : root.t("Refazer com %1 mudanças").arg(mt.nNotas)
                onClicked: mt.sugerir(true)
            }
        }
        // sem o Claude, o pedido escrito não tem quem leia: diz isso com calma e põe o botão que resolve
        RowLayout {
            visible: mt.nNotas > 0 && !Edicao.claudeConectado
            Layout.fillWidth: true
            spacing: 12
            InTexto {
                Layout.fillWidth: true
                Layout.maximumWidth: Number.POSITIVE_INFINITY
                tipo: "pequeno"
                text: root.t("Pedido de mudança escrito precisa do Claude da sua conta. Sem ele, ajuste o começo e o fim na mão.")
            }
            InBotao { tipo: "quieto"; icone: "chave"; text: root.t("Conectar o Claude"); onClicked: root.irParaConfig("contas") }
        }
    }
    Repeater {
        model: mt.trechos
        delegate: Rectangle {
            id: linha
            required property var modelData
            required property int index
            Layout.fillWidth: true
            implicitHeight: conteudo.implicitHeight + 48
            color: root.tema.sup
            opacity: modelData.entra ? 1.0 : 0.62
            readonly property bool estreito: mt.largura < 980

            GridLayout {
                id: conteudo
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 24 }
                columns: linha.estreito ? 2 : 4
                columnSpacing: 16
                rowSpacing: 12

                // miniatura com o número da ordem
                Rectangle {
                    Layout.preferredWidth: 160
                    Layout.preferredHeight: 90
                    Layout.alignment: Qt.AlignTop
                    color: "black"
                    Image { anchors.fill: parent; source: linha.modelData.miniatura; fillMode: Image.PreserveAspectCrop; asynchronous: true; sourceSize.width: 320 }
                    Rectangle {
                        anchors { left: parent.left; top: parent.top }
                        width: Math.max(28, numeroOrdem.implicitWidth + 12); height: 28
                        color: linha.modelData.entra ? root.tema.destaque : Qt.rgba(0, 0, 0, 0.7)
                        Text { id: numeroOrdem; anchors.centerIn: parent; color: linha.modelData.entra ? root.tema.sobreForte : "white"; font.family: root.tema.mono; font.pixelSize: 14; font.weight: Font.DemiBold
                               text: linha.modelData.entra ? String(mt.trechos.slice(0, linha.index + 1).filter(t => t.entra).length) : "·" }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    spacing: 4
                    RowLayout {
                        spacing: 8
                        InTexto { text: Qt.formatDateTime(linha.modelData.criado, "HH:mm"); font.family: root.tema.mono; wrapMode: Text.NoWrap }
                        InTexto {
                            visible: linha.modelData.origem === "auto"
                            tipo: "pequeno"; wrapMode: Text.NoWrap
                            text: "· " + root.t("automático")
                        }
                        InTexto { tipo: "pequeno"; font.family: root.tema.mono; wrapMode: Text.NoWrap
                                  text: linha.modelData.origem === "pc" ? "· " + root.t("vídeo do PC") + (linha.modelData.duracao > 0 ? " · " + mt.tempoCurto(linha.modelData.duracao) : "")
                                      : "· " + root.t("clipe de %1").arg(mt.tempoCurto(linha.modelData.duracao)) }
                    }
                    InTexto {
                        Layout.fillWidth: true
                        visible: linha.modelData.motivo !== ""
                        tipo: "apoio"
                        text: linha.modelData.motivo
                    }
                    RowLayout {
                        spacing: 8
                        InOpcao { Layout.alignment: Qt.AlignVCenter; texto: root.t("Aprovar"); marcada: linha.modelData.entra; onClicked: mt.mudar(linha.index, "entra", true) }
                        InOpcao { Layout.alignment: Qt.AlignVCenter; texto: root.t("Negar"); marcada: !linha.modelData.entra; onClicked: mt.mudar(linha.index, "entra", false) }
                        InBotao {
                            Layout.alignment: Qt.AlignVCenter
                            compacto: true
                            tipo: "quieto"
                            enabled: !mt.rodando
                            text: linha.modelData.alterando ? root.t("Fechar") : mt.temNota(mt.notas, linha.modelData) ? root.t("Mudança pedida") : root.t("Pedir alteração")
                            onClicked: mt.mudar(linha.index, "alterando", !linha.modelData.alterando)
                        }
                    }
                    InCampo {
                        visible: linha.modelData.alterando
                        Layout.fillWidth: true
                        Layout.maximumWidth: 520
                        rotulo: root.t("O que mudar neste trecho")
                        placeholderText: root.t("Ex.: começa 3 segundos antes, pega a risada no fim")
                        maximumLength: 400
                        Component.onCompleted: text = mt.notas[mt.chaveTrecho(linha.modelData)] || ""
                        onMudou: { const n = Object.assign({}, mt.notas); n[mt.chaveTrecho(linha.modelData)] = text; mt.notas = n; }
                    }
                }


                // começo e fim do trecho
                GridLayout {
                    Layout.columnSpan: linha.estreito ? 2 : 1
                    Layout.alignment: Qt.AlignTop
                    columns: 4
                    columnSpacing: 8
                    rowSpacing: 8
                    enabled: linha.modelData.entra && !mt.rodando
                    InTexto { text: root.t("Começa"); tipo: "pequeno"; Layout.preferredWidth: 64 }
                    InBotao { compacto: true; text: "−"; Accessible.name: root.t("Começar meio segundo antes"); onClicked: mt.mudar(linha.index, "inicio", Math.round((linha.modelData.inicio - 0.5) * 10) / 10) }
                    InTexto { text: mt.tempo(linha.modelData.inicio); font.family: root.tema.mono; horizontalAlignment: Text.AlignHCenter; Layout.preferredWidth: 72; wrapMode: Text.NoWrap }
                    InBotao { compacto: true; text: "+"; Accessible.name: root.t("Começar meio segundo depois"); onClicked: mt.mudar(linha.index, "inicio", Math.round((linha.modelData.inicio + 0.5) * 10) / 10) }
                    InTexto { text: root.t("Termina"); tipo: "pequeno"; Layout.preferredWidth: 64 }
                    InBotao { compacto: true; text: "−"; Accessible.name: root.t("Terminar meio segundo antes"); onClicked: mt.mudar(linha.index, "fim", Math.round((linha.modelData.fim - 0.5) * 10) / 10) }
                    InTexto { text: linha.modelData.fim < 36000 ? mt.tempo(linha.modelData.fim) : root.t("fim"); font.family: root.tema.mono; horizontalAlignment: Text.AlignHCenter; Layout.preferredWidth: 72; wrapMode: Text.NoWrap }
                    InBotao { compacto: true; text: "+"; Accessible.name: root.t("Terminar meio segundo depois"); onClicked: mt.mudar(linha.index, "fim", Math.round((linha.modelData.fim + 0.5) * 10) / 10) }
                }

                // ordem e assistir
                RowLayout {
                    Layout.alignment: Qt.AlignTop | Qt.AlignRight
                    spacing: 4
                    InBotao { tipo: "quieto"; icone: "jogar"; dica: root.t("Assistir o clipe"); Accessible.name: root.t("Assistir o clipe"); onClicked: Edicao.abrirVideo(linha.modelData.clipe) }
                    InBotao { tipo: "quieto"; text: "↑"; enabled: linha.index > 0 && !mt.rodando; dica: root.t("Subir"); Accessible.name: root.t("Subir na ordem"); onClicked: mt.mover(linha.index, -1) }
                    InBotao { tipo: "quieto"; text: "↓"; enabled: linha.index < mt.trechos.length - 1 && !mt.rodando; dica: root.t("Descer"); Accessible.name: root.t("Descer na ordem"); onClicked: mt.mover(linha.index, 1) }
                    InBotao { tipo: "quieto"; icone: "fechar"; enabled: !mt.rodando; dica: root.t("Tirar da lista"); Accessible.name: root.t("Tirar da lista"); onClicked: mt.trechos = mt.trechos.filter((t, k) => k !== linha.index) }
                }
            }
        }
    }

    // ------------------------------------------------------------ 3. gerar
    InCartao {
        Layout.topMargin: 8
        InTexto { tipo: "titulo"; text: root.t("3. Gerar a edição") }

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            InCampo {
                id: nome
                Layout.fillWidth: true
                Layout.maximumWidth: 420
                rotulo: root.t("Nome do vídeo")
                placeholderText: "Edita Como Eu"
                maximumLength: 60
            }
            Item { Layout.fillWidth: true }
            InBotao {
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 2
                tipo: "forte"
                icone: "video"
                enabled: mt.entram.length > 0 && !mt.rodando && !mt.ocupadaPorOutra
                text: root.t("Gerar a edição") + (mt.temDoPc ? "" : " · " + mt.tempoCurto(mt.total))
                onClicked: mt.gerar()
            }
        }
        InTexto {
            Layout.fillWidth: true
            tipo: "pequeno"
            text: root.t("Sai em %1, no volume das redes, na pasta Editados. O vídeo não sai do seu PC.").arg(mt.formato === "vertical" ? "1080x1920" : "1920x1080")
        }
    }

    // ------------------------------------------------------------ o que ainda não existe, dito com honestidade
    InCartao {
        Layout.topMargin: 24
        RowLayout {
            spacing: 10
            InTexto { tipo: "rotulo"; text: root.t("Música, efeitos sonoros e imagens") }
            Rectangle {
                implicitWidth: seloBreve.implicitWidth + 14
                implicitHeight: 22
                color: root.tema.destaqueFraco
                border.width: 1
                border.color: root.tema.destaque
                Text { id: seloBreve; anchors.centerIn: parent; text: root.t("Em breve"); color: root.tema.texto; font.family: root.tema.sans; font.pixelSize: 13; font.weight: Font.DemiBold }
            }
        }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            text: root.t("A pesquisa vai trazer música, efeito sonoro e imagem pra você aprovar, negar e pôr na ordem, um por um. Por enquanto a edição sai com o som do próprio vídeo.")
        }
    }
}
