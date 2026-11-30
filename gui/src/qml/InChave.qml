// Chave de liga e desliga: trilho de 40x22 com a bolinha, o rótulo ao lado e a linha de apoio embaixo.
// Inteira clicável (44 px de altura no mínimo), com foco de teclado e papel de chave pra leitor de tela.
import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T

T.AbstractButton {
    id: k
    property string texto
    property string apoio: ""
    property bool ligada: false
    readonly property var tema: root.tema
    focusPolicy: Qt.StrongFocus
    hoverEnabled: true
    implicitHeight: Math.max(44, col.implicitHeight + 8)
    implicitWidth: 40 + 14 + col.implicitWidth
    Accessible.role: Accessible.CheckBox
    Accessible.name: texto
    Accessible.checked: ligada
    Keys.onReturnPressed: clicked()
    Keys.onEnterPressed: clicked()

    background: Rectangle {
        color: "transparent"
        Rectangle { visible: k.visualFocus; anchors.fill: parent; anchors.margins: -4; color: "transparent"; border.width: 2; border.color: k.tema.texto }
    }
    contentItem: Item {
        Rectangle {
            id: trilho
            y: 3
            width: 40; height: 22; radius: 11
            color: k.ligada ? k.tema.forte2 : k.tema.sup3
            border.width: k.ligada ? 0 : 1
            border.color: k.hovered ? k.tema.texto2 : k.tema.borda
            Rectangle {
                width: 16; height: 16; radius: 8
                anchors.verticalCenter: parent.verticalCenter
                x: k.ligada ? parent.width - width - 3 : 3
                color: k.ligada ? k.tema.sobreForte : k.tema.texto2
                Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }
        }
        ColumnLayout {
            id: col
            x: 54
            width: k.width - 54
            spacing: 4
            InTexto { Layout.fillWidth: true; text: k.texto; font.weight: Font.DemiBold }
            InTexto { Layout.fillWidth: true; visible: k.apoio !== ""; tipo: "pequeno"; text: k.apoio }
        }
    }
}
