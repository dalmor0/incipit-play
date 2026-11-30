// Aba Xbox: Remote Play oficial da Microsoft (xbox.com/play/consoles) numa janela própria, sem barra de navegador.
// A Microsoft tirou o Remote Play do app do Xbox no PC e deixou só na web; o login e a senha ficam na página dela.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

import org.streetpea.chiaking

InPagina {
    id: xb
    titulo: "Xbox"
    apoio: root.t("Jogue no Xbox da sua casa pelo Remote Play oficial da Microsoft, numa janela própria.")

    readonly property string endereco: "https://www.xbox.com/pt-BR/play/consoles"
    readonly property string perfil: Chiaki.localDataPath() + "/xbox-web"
    readonly property string edge: {
        const c = ["C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe", "C:/Program Files/Microsoft/Edge/Application/msedge.exe"];
        for (let i = 0; i < c.length; i++) if (Chiaki.pathExists(c[i])) return c[i];
        return "";
    }
    readonly property bool jaEntrou: Chiaki.pathExists(perfil + "/Default")
    property string aviso: ""

    function abrir(url) {
        if (edge !== "" && Chiaki.launchDetached(edge, ["--app=" + url, "--user-data-dir=" + perfil, "--no-first-run",
                "--no-default-browser-check", "--window-size=1280,800"])) {
            aviso = root.t("Abriu numa janela nova. Se pedir, entre com a conta Microsoft do Xbox.");
            return;
        }
        Qt.openUrlExternally(url);
        aviso = root.t("Abriu no navegador padrão (o Edge não foi achado neste PC).");
    }

    acoes: [
        InBotao {
            text: root.t("Abrir no navegador")
            icone: "externo"
            onClicked: { Qt.openUrlExternally(xb.endereco); xb.aviso = root.t("Abriu no navegador padrão."); }
        },
        InBotao {
            tipo: "forte"
            text: root.t("Abrir Remote Play do Xbox")
            icone: "jogar"
            onClicked: xb.abrir(xb.endereco)
        }
    ]

    InTexto {
        Layout.fillWidth: true
        visible: xb.aviso !== ""
        color: root.tema.destaque
        text: xb.aviso
    }

    InTexto { Layout.topMargin: 4; tipo: "rotulo"; text: root.t("Antes da primeira vez, no console") }

    InCartao {
        Repeater {
            model: [
                ["1", root.t("Ative os recursos remotos"), root.t("No Xbox: Configurações > Dispositivos e conexões > Recursos remotos > Habilitar recursos remotos.")],
                ["2", root.t("Deixe em modo de suspensão"), root.t("Em Configurações > Geral > Modo de energia. Assim o Xbox acorda sozinho quando você abre.")],
                ["3", root.t("Entre com a mesma conta"), root.t("A conta Microsoft do console. Senha só na página da Microsoft; o login fica neste PC.")]
            ]
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Layout.bottomMargin: 6
                spacing: 16
                Rectangle {
                    Layout.preferredWidth: 32; Layout.preferredHeight: 32
                    Layout.alignment: Qt.AlignTop
                    color: "transparent"; border.width: 1; border.color: root.tema.borda
                    InTexto { anchors.centerIn: parent; text: modelData[0]; font.weight: Font.DemiBold }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.maximumWidth: Number.POSITIVE_INFINITY   // a coluna estica mesmo com parágrafo de 680 px; o botão fica na borda
                    spacing: 2
                    InTexto { Layout.fillWidth: true; text: modelData[1]; font.weight: Font.DemiBold }
                    InTexto { Layout.fillWidth: true; tipo: "apoio"; text: modelData[2] }
                }
            }
        }
    }

    InTexto {
        Layout.fillWidth: true
        Layout.topMargin: 4
        tipo: "pequeno"
        text: root.t("Sem Xbox na conta, a página da Microsoft mostra a lista vazia. Controle no USB ou Bluetooth funciona.")
    }

    // clipe no Xbox: a janela é a página da Microsoft, o Play não recebe o vídeo; hoje só pelo OBS
    InCartao {
        Layout.topMargin: 8
        RowLayout {
            spacing: 10
            InTexto { tipo: "titulo"; text: root.t("Clipes do Xbox") }
            Rectangle {
                implicitWidth: seloXbox.implicitWidth + 14
                implicitHeight: 22
                color: root.tema.destaqueFraco
                border.width: 1
                border.color: root.tema.destaque
                Text { id: seloXbox; anchors.centerIn: parent; text: root.t("Em breve"); color: root.tema.texto; font.family: root.tema.sans; font.pixelSize: 13; font.weight: Font.DemiBold }
            }
        }
        InTexto {
            Layout.fillWidth: true
            tipo: "apoio"
            text: root.t("O clipe automático e o atalho ainda não pegam o jogo do Xbox, porque ele roda na página da Microsoft. Enquanto isso, com o OBS gravando a janela, o atalho salva o Replay Buffer dele (Clipes > Opções > Lives no OBS).")
        }
    }
}
