// Montagem: os clipes marcados viram um vídeo só. Cada clipe vira um trecho com começo e fim; a pessoa decide o que
// entra e o que sai, muda a ordem e exporta. "Escolher os trechos" pede a sugestão ao motor (ou ao Claude da conta
// da pessoa, quando ela conectou a chave em Configurações > Contas conectadas).
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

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
    signal voltar()
    spacing: 16

    readonly property bool minha: Edicao.modo === "sugerir" || Edicao.modo === "montar"
    readonly property bool rodando: minha && (Edicao.estado === "editando" || Edicao.estado === "baixando" || Edicao.estado === "fila")
    readonly property bool ocupadaPorOutra: !minha && (Edicao.estado === "editando" || Edicao.estado === "baixando" || Edicao.estado === "fila")
    readonly property var entram: trechos.filter(t => t.entra)
    readonly property real total: entram.reduce((a, t) => a + Math.max(0, t.fim - t.inicio), 0)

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
                                     motivo: "", entra: true }));
        quem = ""; explicacao = ""; aviso = "";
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
    function sugerir() {
        const vistos = {}, lista = [];
        for (const t of trechos) { const k = chave(t.clipe); if (!vistos[k]) { vistos[k] = true; lista.push(t.clipe); } }
        aviso = "";
        Edicao.sugerirMontagem(lista, pedido, formato);
    }
    function aplicarSugestao(r) {
        const base = {};
        for (const t of trechos) if (!base[chave(t.clipe)]) base[chave(t.clipe)] = t;
        const usados = {}, novos = [];
        for (const s of (r.trechos || [])) {
            const b = base[chave(s.clipe)];
            if (!b) continue;
            usados[chave(s.clipe)] = true;
            novos.push(Object.assign({}, b, { inicio: s.inicio, fim: s.fim, motivo: s.motivo || "", entra: true }));
        }
        // o que ficou de fora continua na lista, desmarcado: a pessoa pode pôr de volta
        for (const k in base) if (!usados[k]) novos.push(Object.assign({}, base[k], { inicio: 0, fim: base[k].duracao, motivo: root.t("Ficou de fora da sugestão."), entra: false }));
        trechos = novos;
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
            }
        }
    }

    // ------------------------------------------------------------ cabeçalho
    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2
            InTexto { tipo: "secao"; text: root.t("Montagem") }
            InTexto {
                tipo: "apoio"
                text: (mt.entram.length === 1 ? root.t("1 trecho entra") : root.t("%1 trechos entram").arg(mt.entram.length))
                      + " · " + mt.tempoCurto(mt.total) + (mt.trechos.length > mt.entram.length ? " · " + root.t("%1 fora").arg(mt.trechos.length - mt.entram.length) : "")
            }
        }
        InBotao { tipo: "quieto"; icone: "voltar"; text: root.t("Voltar aos clipes"); enabled: !mt.rodando; onClicked: mt.voltar() }
    }

    // ------------------------------------------------------------ quem escolhe
    InCartao {
        InTexto { tipo: "titulo"; text: root.t("Escolher os trechos"); Layout.bottomMargin: -8 }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            text: Edicao.claudeConectado
                ? root.t("O Claude da sua conta assiste a fala e os lances de cada clipe e escolhe o que entra. Depois você muda o que quiser.")
                : root.t("O Play escolhe o trecho mais forte de cada clipe. Com o Claude da sua conta conectado, a escolha segue a fala e o seu pedido.")
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            InCampo {
                id: campoPedido
                Layout.fillWidth: true
                Layout.maximumWidth: 560
                rotulo: root.t("O que você quer nesse vídeo (opcional)")
                placeholderText: root.t("ex.: só as fugas, uns 40 segundos")
                maximumLength: 500
                text: mt.pedido
                onMudou: mt.pedido = text
            }
        }
        Flow {
            Layout.fillWidth: true
            spacing: 12
            InOpcao { texto: root.t("Horizontal (YouTube)"); marcada: mt.formato === "horizontal"; onClicked: mt.formato = "horizontal" }
            InOpcao { texto: root.t("Vertical (Reels, TikTok, Shorts)"); marcada: mt.formato === "vertical"; onClicked: mt.formato = "vertical" }
        }
        RowLayout {
            spacing: 12
            InBotao {
                tipo: mt.quem === "" ? "forte" : "normal"
                icone: "busca"
                enabled: !mt.rodando && !mt.ocupadaPorOutra && mt.trechos.length > 0
                text: Edicao.claudeConectado ? root.t("Escolher com o Claude") : root.t("Escolher os trechos")
                onClicked: mt.sugerir()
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
            visible: mt.ocupadaPorOutra
            tipo: "pequeno"
            color: root.tema.alerta
            text: root.t("Tem um clipe na edição agora. A montagem começa quando ele terminar.")
        }
        InTexto {
            Layout.fillWidth: true
            visible: mt.quem !== "" && !mt.rodando
            tipo: "pequeno"
            text: (mt.quem === "claude" ? root.t("Trechos escolhidos pelo Claude da sua conta.") : root.t("Trechos escolhidos pelo Play."))
                  + (mt.explicacao !== "" ? " " + mt.explicacao : "")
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
                : Edicao.modo === "montar" ? root.t("Montando o vídeo") : root.t("Escolhendo os trechos")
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
                InTexto { tipo: "titulo"; text: root.t("Vídeo pronto") }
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
    InTexto { tipo: "rotulo"; text: root.t("O que entra, na ordem"); Layout.topMargin: 8 }

    Repeater {
        model: mt.trechos
        delegate: Rectangle {
            id: linha
            required property var modelData
            required property int index
            Layout.fillWidth: true
            implicitHeight: conteudo.implicitHeight + 32
            color: root.tema.sup
            opacity: modelData.entra ? 1.0 : 0.62
            readonly property bool estreito: mt.largura < 980

            GridLayout {
                id: conteudo
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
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
                        width: 28; height: 28
                        color: linha.modelData.entra ? root.tema.destaque : Qt.rgba(0, 0, 0, 0.7)
                        Text { anchors.centerIn: parent; color: linha.modelData.entra ? root.tema.sobreForte : "white"; font.family: root.tema.mono; font.pixelSize: 14; font.weight: Font.DemiBold
                               text: linha.modelData.entra ? String(mt.entram.indexOf(linha.modelData) + 1) : "·" }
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
                        InTexto { tipo: "pequeno"; font.family: root.tema.mono; wrapMode: Text.NoWrap; text: "· " + root.t("clipe de %1").arg(mt.tempoCurto(linha.modelData.duracao)) }
                    }
                    InTexto {
                        Layout.fillWidth: true
                        visible: linha.modelData.motivo !== ""
                        tipo: "apoio"
                        text: linha.modelData.motivo
                    }
                    InOpcao {
                        caixa: true
                        texto: linha.modelData.entra ? root.t("Entra no vídeo") : root.t("Fora do vídeo")
                        marcada: linha.modelData.entra
                        onClicked: mt.mudar(linha.index, "entra", !linha.modelData.entra)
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
                    InTexto { text: mt.tempo(linha.modelData.fim); font.family: root.tema.mono; horizontalAlignment: Text.AlignHCenter; Layout.preferredWidth: 72; wrapMode: Text.NoWrap }
                    InBotao { compacto: true; text: "+"; Accessible.name: root.t("Terminar meio segundo depois"); onClicked: mt.mudar(linha.index, "fim", Math.round((linha.modelData.fim + 0.5) * 10) / 10) }
                }

                // ordem e assistir
                RowLayout {
                    Layout.alignment: Qt.AlignTop | Qt.AlignRight
                    spacing: 4
                    InBotao { tipo: "quieto"; icone: "jogar"; dica: root.t("Assistir o clipe"); Accessible.name: root.t("Assistir o clipe"); onClicked: Edicao.abrirVideo(linha.modelData.clipe) }
                    InBotao { tipo: "quieto"; text: "↑"; enabled: linha.index > 0 && !mt.rodando; dica: root.t("Subir"); Accessible.name: root.t("Subir na ordem"); onClicked: mt.mover(linha.index, -1) }
                    InBotao { tipo: "quieto"; text: "↓"; enabled: linha.index < mt.trechos.length - 1 && !mt.rodando; dica: root.t("Descer"); Accessible.name: root.t("Descer na ordem"); onClicked: mt.mover(linha.index, 1) }
                }
            }
        }
    }

    // ------------------------------------------------------------ exportar
    InCartao {
        Layout.topMargin: 8
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            InCampo {
                id: nome
                Layout.fillWidth: true
                Layout.maximumWidth: 420
                rotulo: root.t("Nome do vídeo")
                placeholderText: root.t("Montagem")
                maximumLength: 60
            }
            Item { Layout.fillWidth: true }
            InBotao {
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 2
                tipo: "forte"
                icone: "video"
                enabled: mt.entram.length > 0 && !mt.rodando && !mt.ocupadaPorOutra
                text: root.t("Exportar vídeo") + " · " + mt.tempoCurto(mt.total)
                onClicked: Edicao.montar(mt.entram, mt.formato, nome.text)
            }
        }
        InTexto {
            Layout.fillWidth: true
            tipo: "pequeno"
            text: root.t("Sai em %1, no volume das redes, na pasta Editados. Nada sai do seu PC.").arg(mt.formato === "vertical" ? "1080x1920" : "1920x1080")
        }
    }
}
