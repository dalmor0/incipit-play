// Incipit Play · clipes: guarda os últimos segundos do Remote Play (vídeo e áudio como chegam do console, sem
// recodificar) e grava um .mp4 quando a pessoa aperta o atalho. Também corta o fim dos arquivos da placa de
// captura (aba Switch) e manda o Replay Buffer do OBS salvar.
#ifndef INCIPIT_CLIPRECORDER_H
#define INCIPIT_CLIPRECORDER_H

#include <QObject>
#include <QMutex>
#include <QByteArray>
#include <QElapsedTimer>
#include <QVariantList>
#include <QAbstractNativeEventFilter>
#include <deque>
#include <atomic>

class QWebSocket;
class QAudioSource;
class QIODevice;

// Clipe automático: acha os momentos fortes pelo som. Quadros de 100 ms; "base" é o percentil dos últimos 60 s e
// "curto" a média de potência dos últimos 2 s. Passou do limiar acima da base, segue o pico e salva o clipe uns
// segundos depois. A mesma conta, em Python, está em ferramentas/clipe_auto.py (é lá que se mede antes e depois).
class DetectorMomento
{
public:
	struct Params { double limiar_db = 12.0; double base_s = 60.0; double percentil = 0.85; double curto_s = 2.0; double piso_base_db = -50.0; };
	Params p;
	void zerar();
	void quadro(double db);                        // um quadro de 100 ms
	double excesso() const { return exc; }         // dB acima da base agora
	bool pronto() const { return hist.size() >= 100; }   // 10 s de histórico
private:
	std::deque<double> hist;     // db dos quadros, até base_s
	std::deque<double> pot;      // potência dos quadros, até curto_s
	double exc = 0;
};

class ClipRecorder : public QObject, public QAbstractNativeEventFilter
{
	Q_OBJECT
	Q_PROPERTY(bool streaming READ streaming NOTIFY streamingChanged)
	Q_PROPERTY(bool hotkeyActive READ hotkeyActive NOTIFY hotkeyChanged)
	Q_PROPERTY(QString hotkeyText READ hotkeyText NOTIFY hotkeyChanged)
	Q_PROPERTY(int bufferMegabytes READ bufferMegabytes NOTIFY bufferChanged)
	Q_PROPERTY(bool autoEnabled READ autoEnabled NOTIFY autoChanged)
	Q_PROPERTY(bool micActive READ micActive NOTIFY autoChanged)
	Q_PROPERTY(int autoCount READ autoCount NOTIFY autoChanged)      // clipes automáticos desta transmissão

public:
	static ClipRecorder *instance();

	// chamado pelo StreamSession (thread da sessão)
	void beginStream(bool hevc, const QString &title, int width, int height);
	void endStream();
	void pushVideo(const uint8_t *buf, size_t size);
	void setAudioFormat(int channels, int rate);
	void pushAudio(const uint8_t *buf, size_t size);
	void analyzeAudio(const int16_t *pcm, size_t frames);   // PCM decodificado (thread do áudio): alimenta o clipe automático
	bool wantsKeyframe();      // true quando faz mais de 8 s sem quadro-chave (o StreamSession pede um ao console)

	bool streaming() const { return is_streaming; }
	bool hotkeyActive() const { return hotkey_registered; }
	QString hotkeyText() const { return hotkey_text; }
	int bufferMegabytes() const { return int(buffer_bytes / (1024 * 1024)); }
	bool autoEnabled() const { return auto_enabled; }
	bool micActive() const { return mic_source != nullptr; }
	int autoCount() const { return auto_count; }

	// para a interface
	Q_INVOKABLE int seconds() const { return clip_seconds; }
	Q_INVOKABLE void setSeconds(int s);
	Q_INVOKABLE bool setHotkey(const QString &combo);         // "Alt+F10", "Alt+F9", "Ctrl+Alt+S", "F8"
	Q_INVOKABLE QString clipsDir() const;
	Q_INVOKABLE void setClipsDir(const QString &dir);
	Q_INVOKABLE QString saveNow();                            // salva o fim do Remote Play; caminho ou vazio
	Q_INVOKABLE QString saveNowFrom(const QString &origem);   // "atalho" | "botao": fica escrito no .json do clipe
	// clipe automático: ligado, quantos segundos cada um, sensibilidade (0 baixa, 1 média, 2 alta), microfone
	Q_INVOKABLE void setAuto(bool enabled, int seconds, int sensibilidade, bool usarMic);
	Q_INVOKABLE QString saveTailOfFiles(const QStringList &files, int seconds, const QString &title);
	Q_INVOKABLE QVariantList library() const;                 // sessões (pastas), a atual primeiro, cada uma com seus clipes
	Q_INVOKABLE QString startSession(const QString &title);   // pasta "<data> <jogo>" desta transmissão
	Q_INVOKABLE bool trash(const QString &path);              // vai pra Lixeira, não apaga de vez
	Q_INVOKABLE QString sendToEditing(const QString &path, const QString &inbox, const QString &pedido);
	// Edita Como Eu (app à parte, contrato em EDICAO/EDITA-COMO-EU/CONTRATO-PLAY.md): ele se registra em
	// HKCU\Software\Incipit\Edita Como Eu (entrada, porta, python, script). Um pedido por clipe na pasta "entrada".
	Q_INVOKABLE QVariantMap edita() const;                    // instalado, entrada, porta, url, pendentes
	// manda um clipe da biblioteca: "enviado" (está na caixa do Edita), "guardado" (Edita não instalado: fica na fila
	// do Play e vai sozinho depois), "fora" (caminho fora da pasta de clipes, recusado), "erro"
	Q_INVOKABLE QString mandarProEdita(const QString &path, const QString &pedido, bool automatico);
	// 03/12: o mesmo, com o enquadramento do vertical ("preencher" | "caber" | "desfocado"; vazio = o do Edita). O
	// molde vem do jogo do clipe (moldeDoJogo) e vai no campo "molde" do pedido
	Q_INVOKABLE QString mandarProEditaCom(const QString &path, const QString &pedido, bool automatico, const QString &enquadramento);
	// molde por jogo (slug de um molde do Edita; vazio = o padrão dele) e o último enquadramento usado no jogo
	Q_INVOKABLE QString moldeDoJogo(const QString &jogo) const;
	Q_INVOKABLE bool setMoldeDoJogo(const QString &jogo, const QString &molde);
	Q_INVOKABLE QString enquadramentoDoJogo(const QString &jogo) const;
	Q_INVOKABLE QVariantList moldesDoEdita() const;           // [{slug, nome}] que o Edita registrou (valor "moldes")
	// sugestão de momentos no fim da sessão (03/12): desligada por padrão; ligada, grava a sessão inteira em partes de
	// ~1 min numa pasta temporária, e a pessoa escolhe os trechos no fim. Nada é cortado nem enviado sem o clique dela
	Q_INVOKABLE bool sugestaoLigada() const;
	Q_INVOKABLE void setSugestao(bool ligada);
	Q_INVOKABLE QVariantMap espacoSessao() const;             // livreGb, gbPorHora (medido ou estimado), pasta
	Q_INVOKABLE QString pastaSessoes() const;                 // onde ficam as gravações de sessão
	Q_INVOKABLE bool apagarGravacaoSessao(const QString &pasta);   // só pasta dentro de pastaSessoes()
	Q_INVOKABLE int entregarPendentes();                      // fila guardada -> caixa do Edita, quando ele existir
	Q_INVOKABLE bool abrirEdita();                            // sobe o servidor do Edita (se fechado) e abre a página
	Q_INVOKABLE QString defaultEditingInbox() const;
	Q_INVOKABLE QString tempCaptureDir() const;
	Q_INVOKABLE bool removeTemp(const QString &path);
	Q_INVOKABLE void setObs(bool enabled, int port, const QString &password);
	Q_INVOKABLE void testObs();
	Q_INVOKABLE QString obsPassword() const;

	bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

signals:
	void streamingChanged();
	void hotkeyChanged();
	void bufferChanged();
	void clipRequested();                                     // o atalho foi apertado (a aba Switch escuta)
	void clipSaved(const QString &path, const QString &title, double seconds);
	void autoChanged();
	void autoClipSaved(const QString &path, double score);
	void clipFailed(const QString &reason);
	void libraryChanged();
	void obsStatus(const QString &text, bool ok);
	void editaMudou(const QString &path, const QString &estado);   // estado de um clipe no Edita (enviado, guardado, erro)
	void sugestaoMudou();
	// a transmissão acabou com a sugestão ligada: pasta com parte-0001.mp4..., jogo e segundos gravados
	void sessaoGravada(const QString &pasta, const QString &jogo, double segundos);
	void sessaoSemEspaco(double livreGb);                     // não gravou a sessão: pouco espaço no disco

private:
	explicit ClipRecorder(QObject *parent = nullptr);
	void onHotkey();
	void trimLocked();
	void writeSidecar(const QString &mp4, const QString &title, double seconds, const QString &origem = QString(), double score = 0);
	QString saveRange(int secs, const QString &origem, double score);
	void autoFrame(double db_jogo);
	void startMic();
	void stopMic();
	void makeThumbnail(const QString &mp4);
	void obsSave();
	QString entregarProEdita(const QString &path, const QString &pedido, bool automatico, const QString &entrada,
		const QString &molde = QString(), const QString &enquadramento = QString());
	void sessaoParteLocked(qint64 ate_us, bool fim);           // grava a parte [sessao_ini_us, ate_us) (mutex preso)
	// gravação da sessão (sugestão ligada)
	bool sessao_gravando = false;
	bool sessao_cheio = false;       // o disco encheu no meio: parou de gravar partes novas
	std::atomic<int> sessao_escrevendo{0};
	QString sessao_pasta;
	qint64 sessao_ini_us = -1;      // começo da parte aberta (um quadro-chave)
	int sessao_partes = 0;
	double sessao_segundos = 0;
	qint64 sessao_bytes = 0;
	void marcarEdita(const QString &path, const QString &estado);

	struct Packet { QByteArray data; qint64 t_us; bool video; bool key; };

	mutable QMutex mutex;
	std::deque<Packet> ring;
	qint64 buffer_bytes = 0;
	QElapsedTimer clock;
	qint64 last_key_us = -1;
	QByteArray params_latest;   // VPS/SPS/PPS mais recentes: o PS5 só manda no começo da sessão
	qint64 last_key_request_us = -1;
	bool is_streaming = false;
	bool hevc = true;
	int video_w = 1920, video_h = 1080;
	int audio_channels = 2;
	int audio_rate = 48000;
	QString title;
	int clip_seconds = 90;
	QString clips_dir;
	QString session_dir;
	QString session_title;

	bool hotkey_registered = false;
	QString hotkey_text;
	unsigned hotkey_mod = 0, hotkey_vk = 0;

	// clipe automático (detector e acumuladores mexidos só na thread do áudio; o resto, na principal)
	bool auto_enabled = false;
	int auto_seconds = 30;
	bool auto_mic = false;
	int auto_count = 0;
	double auto_limiar = 12.0;
	std::deque<double> auto_disparos;   // hora (t_audio) dos gatilhos da última hora: teto de AUTO_TETO_HORA
	DetectorMomento det_jogo, det_mic;
	std::atomic<double> mic_exc{0.0};
	double acc_pot = 0; size_t acc_n = 0; double t_audio = 0;
	bool seguindo = false; double pico_t = 0, pico_score = 0, inicio_t = 0, ultimo_t = -1e9;
	QAudioSource *mic_source = nullptr;
	QIODevice *mic_io = nullptr;
	double mic_acc = 0; size_t mic_n = 0;

	bool obs_enabled = false;
	int obs_port = 4455;
	QString obs_password;
	QWebSocket *obs_socket = nullptr;
};

#endif
