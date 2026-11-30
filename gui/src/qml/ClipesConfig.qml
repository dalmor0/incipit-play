// Preferências dos clipes, guardadas no app e aplicadas ao gravador assim que o Incipit Play abre.
import QtQuick
import QtCore

import org.streetpea.chiaking

QtObject {
    id: c
    property Settings guardado: Settings {
        category: "clipes"
        property bool ligado: true
        property int segundos: 90
        property string atalho: "Alt+F10"
        property bool escolhido: false
        property string pasta: ""
        property string pastaEdicao: ""
        property string edLayout: "auto"
        property string edEstilo: "creme"
        property string edCamera: ""       // "x,y,w,h" em fração do quadro; vazio = o Play procura sozinho
        property string edMusica: ""       // pasta de música da pessoa (desligada por padrão)
        property bool obs: false
        property int obsPorta: 4455
        // clipe automático: o Play salva sozinho quando o som do jogo (e, se a pessoa quiser, o microfone) explode
        property bool autoLigado: false   // em teste (bancada de 30/11): a pessoa liga
        property int autoSegundos: 30
        property int autoSensibilidade: 1   // 0 baixa, 1 média, 2 alta
        property bool autoMic: false
        // "Mandar todo clipe novo pro Edita Como Eu": quem manda é o ClipRecorder (lê clipes/editaAuto ao salvar)
        property bool editaAuto: false
    }
    readonly property bool ligado: guardado.ligado
    readonly property int segundos: guardado.segundos
    readonly property string atalho: guardado.atalho
    readonly property string pastaEdicao: guardado.pastaEdicao
    readonly property var camera: guardado.edCamera === "" ? [] : guardado.edCamera.split(",").map(Number)
    readonly property var atalhos: ["Alt+F10", "Alt+F8", "Ctrl+Alt+C", "Alt+F9", "F8"]
    readonly property var duracoes: [30, 60, 90, 120, 180, 300]
    readonly property var duracoesAuto: [20, 30, 45, 60]
    readonly property bool autoLigado: guardado.autoLigado

    function aplicar() {
        Clips.setSeconds(guardado.segundos);
        Clips.setAuto(guardado.ligado && guardado.autoLigado, guardado.autoSegundos, guardado.autoSensibilidade, guardado.autoMic);
        if (guardado.pasta !== "") Clips.setClipsDir(guardado.pasta);
        Clips.setObs(guardado.obs, guardado.obsPorta, Clips.obsPassword());
        if (!guardado.ligado) { Clips.setHotkey(""); return; }
        if (Clips.setHotkey(guardado.atalho)) return;
        // o padrão (Alt+F10) costuma ser do replay da NVIDIA: se a pessoa nunca escolheu, cai no próximo livre
        if (!guardado.escolhido) {
            for (let i = 0; i < atalhos.length; i++) {
                if (atalhos[i] !== guardado.atalho && Clips.setHotkey(atalhos[i])) { guardado.atalho = atalhos[i]; return; }
            }
        }
    }
    function ligar(v) { guardado.ligado = v; aplicar(); }
    function mudarAuto(ligado, segundos, sensibilidade, mic) {
        guardado.autoLigado = ligado; guardado.autoSegundos = segundos; guardado.autoSensibilidade = sensibilidade; guardado.autoMic = mic;
        Clips.setAuto(guardado.ligado && ligado, segundos, sensibilidade, mic);
    }
    function mudarSegundos(s) { guardado.segundos = s; Clips.setSeconds(s); }
    function mudarAtalho(a) { guardado.atalho = a; guardado.escolhido = true; return Clips.setHotkey(guardado.ligado ? a : ""); }
    function mudarPasta(p) { guardado.pasta = p; Clips.setClipsDir(p); }
    function mudarPastaEdicao(p) { guardado.pastaEdicao = p; }
    function marcarCamera(c) { guardado.edCamera = c.length === 4 ? c.map(v => v.toFixed(4)).join(",") : ""; }
    function mudarObs(ligar, porta, senha) { guardado.obs = ligar; guardado.obsPorta = porta; Clips.setObs(ligar, porta, senha); }

    Component.onCompleted: aplicar()
}
