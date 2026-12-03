// Incipit Play · clipes. Ver cliprecorder.h.
#include "cliprecorder.h"
#include "incipitcofre.h"
#include <QSettings>

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QUrl>
#include <QImage>
#include <QTimer>
#include <QMediaPlayer>
#include <QVideoSink>
#include <QVideoFrame>
#include <QWebSocket>
#include <QAudioSource>
#include <QAudioFormat>
#include <QMediaDevices>
#include <QAudioDevice>
#include <algorithm>
#include <cmath>
#include <QtConcurrent/QtConcurrentRun>
#include <QRegularExpression>
#include <QDesktopServices>
#include <QProcess>
#include <QSaveFile>
#include <QStorageInfo>
#include <QThread>
#include <functional>
#include <memory>
#include <vector>

extern "C" {
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
}

#ifdef Q_OS_WIN
#include <windows.h>
#endif

static const int HOTKEY_ID = 0x1C1B;
static const int SESSAO_PARTE_S = 60;          // a sessão gravada vai em partes de ~1 min (fecha no quadro-chave seguinte)
static const double SESSAO_PISO_GB = 10.0;     // com menos que isto livre no disco dos clipes, não grava a sessão
static const double SESSAO_PARA_GB = 3.0;      // no meio do jogo, para de gravar abaixo disto
static const double SESSAO_GB_HORA = 9.0;      // estimativa antes de medir: PS5 em 1080p manda uns 20 Mbps

ClipRecorder *ClipRecorder::instance()
{
	static ClipRecorder *r = nullptr;
	if(!r)
		r = new ClipRecorder(QCoreApplication::instance());
	return r;
}

ClipRecorder::ClipRecorder(QObject *parent) : QObject(parent)
{
	clock.start();
	clips_dir = QStandardPaths::writableLocation(QStandardPaths::MoviesLocation) + QStringLiteral("/Incipit Play");
	// senha do OBS: a versão anterior guardava em texto aberto (clipes/obsSenha); passa pro cofre e apaga a aberta
	QSettings s;
	const QString aberta = s.value(QStringLiteral("clipes/obsSenha")).toString();
	if(s.contains(QStringLiteral("clipes/obsSenha")))
	{
		if(!aberta.isEmpty())
			s.setValue(QStringLiteral("clipes/obsSenhaCofre"), IncipitCofre::Proteger(aberta));
		s.remove(QStringLiteral("clipes/obsSenha"));
	}
	QCoreApplication::instance()->installNativeEventFilter(this);
	// "Mandar todo clipe novo pro Edita Como Eu" (Clipes): a chave mora em clipes/editaAuto, desligada por padrão
	connect(this, &ClipRecorder::clipSaved, this, [this](const QString &path, const QString &, double) {
		if(QSettings().value(QStringLiteral("clipes/editaAuto"), false).toBool())
			mandarProEdita(path, QString(), true);
	});
}

// ---------------------------------------------------------------- análise dos pacotes

// quadro-chave: H.264 NAL 5 (IDR); HEVC NAL 16 a 21 (IRAP). Só olha o começo do pacote, onde ficam os
// conjuntos de parâmetros e a primeira fatia.
static bool IsKeyframe(const uint8_t *b, size_t n, bool hevc)
{
	const size_t lim = n < 1024 ? n : 1024;
	for(size_t i = 0; i + 3 < lim; i++)
	{
		if(b[i] != 0 || b[i + 1] != 0)
			continue;
		size_t h;
		if(b[i + 2] == 1)
			h = i + 3;
		else if(b[i + 2] == 0 && b[i + 3] == 1)
			h = i + 4;
		else
			continue;
		if(h >= n)
			break;
		const int t = hevc ? (b[h] >> 1) & 0x3F : b[h] & 0x1F;
		if(hevc ? (t >= 16 && t <= 21) : t == 5)
			return true;
		if(hevc ? (t < 32) : (t >= 1 && t <= 5))
			return false;   // primeira fatia não é chave
		i = h;
	}
	return false;
}

// parâmetros (VPS/SPS/PPS) no começo de um quadro-chave, em Annex B, até a primeira fatia
static QByteArray ParameterSets(const QByteArray &pkt, bool hevc)
{
	const uint8_t *b = reinterpret_cast<const uint8_t *>(pkt.constData());
	const size_t n = size_t(pkt.size());
	for(size_t i = 0; i + 3 < n; i++)
	{
		if(b[i] != 0 || b[i + 1] != 0)
			continue;
		size_t start = i, h;
		if(b[i + 2] == 1)
			h = i + 3;
		else if(b[i + 2] == 0 && b[i + 3] == 1)
			h = i + 4;
		else
			continue;
		if(h >= n)
			break;
		const int t = hevc ? (b[h] >> 1) & 0x3F : b[h] & 0x1F;
		const bool slice = hevc ? t < 32 : (t >= 1 && t <= 5);
		if(slice)
			return pkt.left(int(start));
		i = h;
	}
	return pkt;   // sem fatia nenhuma: o pacote inteiro é cabeçalho (é assim que o chiaki manda o do perfil)
}

// o pacote é só cabeçalho (VPS/SPS/PPS ou SPS/PPS), sem imagem
static bool SoCabecalho(const uint8_t *b, size_t n, bool hevc)
{
	const size_t lim = n < 64 ? n : 64;
	for(size_t i = 0; i + 3 < lim; i++)
	{
		if(b[i] != 0 || b[i + 1] != 0)
			continue;
		size_t h;
		if(b[i + 2] == 1) h = i + 3;
		else if(b[i + 2] == 0 && b[i + 3] == 1) h = i + 4;
		else continue;
		if(h >= n)
			return false;
		const int t = hevc ? (b[h] >> 1) & 0x3F : b[h] & 0x1F;
		return hevc ? (t >= 32 && t <= 34) : (t == 7 || t == 8);
	}
	return false;
}

// amostras (a 48 kHz) de um pacote Opus, pela TOC
static int OpusSamples(const uint8_t *b, size_t n)
{
	if(n < 1)
		return 960;
	const int config = b[0] >> 3;
	static const int silk[4] = {10000, 20000, 40000, 60000};
	static const int celt[4] = {2500, 5000, 10000, 20000};
	int us;
	if(config < 12)
		us = silk[config % 4];
	else if(config < 16)
		us = (config % 2) ? 20000 : 10000;
	else
		us = celt[config % 4];
	int frames = 1;
	switch(b[0] & 3)
	{
		case 0: frames = 1; break;
		case 1:
		case 2: frames = 2; break;
		default: frames = n > 1 ? (b[1] & 0x3F) : 1; break;
	}
	return frames * us * 48 / 1000;
}

// ---------------------------------------------------------------- clipe automático

// tempos do gatilho (os mesmos de ferramentas/clipe_auto.py)
static const double AUTO_AQUECIMENTO_S = 20.0;   // começo da transmissão: a base ainda não sabe o normal do jogo
static const double AUTO_INTERVALO_S = 45.0;     // um clipe automático no máximo a cada 45 s
static const double AUTO_SEGUE_S = 8.0;          // segue o pico até 8 s
static const double AUTO_DEPOIS_S = 6.0;         // o clipe termina 6 s depois do pico (a reação entra)
static const int AUTO_TETO_HORA = 10;           // no máximo 10 clipes automáticos por hora corrida
// Bancada de 30/11 (2,7 h de live, ferramentas/clipe_auto.py): com base no percentil 50 e média de 1 s o detector
// disparava 61 a 70 vezes por hora. Percentil 85, média de 2 s, limiar 12 e piso de -50 dBFS deixam 6 a 9 por hora.

void DetectorMomento::zerar()
{
	hist.clear();
	pot.clear();
	exc = 0;
}

void DetectorMomento::quadro(double db)
{
	hist.push_back(db);
	const size_t max_hist = size_t(p.base_s * 10);
	while(hist.size() > max_hist)
		hist.pop_front();
	pot.push_back(std::pow(10.0, db / 10.0));
	const size_t max_pot = std::max<size_t>(1, size_t(p.curto_s * 10 + 0.5));
	while(pot.size() > max_pot)
		pot.pop_front();
	if(hist.size() < 100)
	{
		exc = 0;
		return;
	}
	std::vector<double> v(hist.begin(), hist.end());
	const size_t k = std::min(v.size() - 1, size_t(p.percentil * double(v.size() - 1) + 0.5));
	std::nth_element(v.begin(), v.begin() + long(k), v.end());
	const double base = std::max(v[k], p.piso_base_db);   // silêncio digital não vira base de -100 dB
	double soma = 0;
	for(double x : pot)
		soma += x;
	const double curto = 10.0 * std::log10(soma / double(pot.size()) + 1e-10);
	exc = std::max(0.0, curto - base);
}

void ClipRecorder::setAuto(bool enabled, int seconds, int sensibilidade, bool usarMic)
{
	const bool micAntes = auto_enabled && auto_mic;
	{
		QMutexLocker l(&mutex);
		auto_enabled = enabled;
		auto_seconds = qBound(15, seconds, 120);
		auto_mic = usarMic;
		auto_limiar = sensibilidade <= 0 ? 14.0 : sensibilidade >= 2 ? 9.0 : 12.0;
		det_jogo.p.limiar_db = det_mic.p.limiar_db = auto_limiar;
	}
	const bool micAgora = enabled && usarMic;
	if(is_streaming && micAgora != micAntes)
	{
		if(micAgora) startMic(); else stopMic();
	}
	emit autoChanged();
}

// PCM do jogo, já decodificado (thread do áudio da sessão)
void ClipRecorder::analyzeAudio(const int16_t *pcm, size_t frames)
{
	if(!auto_enabled || !pcm)
		return;
	const int ch = qMax(1, audio_channels);
	const size_t alvo = size_t(qMax(8000, audio_rate) / 10);
	for(size_t i = 0; i < frames; i++)
	{
		double m = 0;
		for(int c = 0; c < ch; c++)
			m += pcm[i * size_t(ch) + size_t(c)];
		m /= double(ch) * 32768.0;
		acc_pot += m * m;
		if(++acc_n >= alvo)
		{
			autoFrame(10.0 * std::log10(acc_pot / double(acc_n) + 1e-10));
			acc_pot = 0;
			acc_n = 0;
		}
	}
}

void ClipRecorder::autoFrame(double db_jogo)
{
	t_audio += 0.1;
	det_jogo.quadro(db_jogo);
	const double score = std::max(det_jogo.excesso(), mic_exc.load());
	const double limiar = auto_limiar;
	if(seguindo)
	{
		if(score > pico_score)
		{
			pico_score = score;
			pico_t = t_audio;
		}
		if(score < limiar - 3.0 || t_audio - inicio_t >= AUTO_SEGUE_S)
		{
			seguindo = false;
			ultimo_t = t_audio;
			const int espera = int(std::max(0.0, pico_t + AUTO_DEPOIS_S - t_audio) * 1000);
			const double sc = pico_score;
			QMetaObject::invokeMethod(this, [this, espera, sc]() {
				QTimer::singleShot(espera, this, [this, sc]() {
					if(!is_streaming || !auto_enabled)
						return;
					const QString out = saveRange(auto_seconds, QStringLiteral("auto"), sc);
					if(!out.isEmpty())
					{
						auto_count++;
						emit autoChanged();
					}
				});
			}, Qt::QueuedConnection);
		}
		return;
	}
	while(!auto_disparos.empty() && t_audio - auto_disparos.front() >= 3600.0)
		auto_disparos.pop_front();
	if(t_audio >= AUTO_AQUECIMENTO_S && t_audio - ultimo_t >= AUTO_INTERVALO_S && det_jogo.pronto() && score >= limiar
		&& int(auto_disparos.size()) < AUTO_TETO_HORA)
	{
		auto_disparos.push_back(t_audio);
		seguindo = true;
		inicio_t = pico_t = t_audio;
		pico_score = score;
	}
}

// microfone do PC: só a medida do volume (nada é gravado nem sai do PC); grito e risada do jogador contam
void ClipRecorder::startMic()
{
	if(mic_source)
		return;
	const QAudioDevice dev = QMediaDevices::defaultAudioInput();
	if(dev.isNull())
		return;
	QAudioFormat f;
	f.setSampleRate(48000);
	f.setChannelCount(1);
	f.setSampleFormat(QAudioFormat::Int16);
	if(!dev.isFormatSupported(f))
		f = dev.preferredFormat();
	if(f.sampleFormat() != QAudioFormat::Int16 && f.sampleFormat() != QAudioFormat::Float)
		return;
	det_mic.zerar();
	mic_exc = 0;
	mic_acc = 0;
	mic_n = 0;
	mic_source = new QAudioSource(dev, f, this);
	mic_io = mic_source->start();
	if(!mic_io)
	{
		mic_source->deleteLater();
		mic_source = nullptr;
		return;
	}
	const int ch = qMax(1, f.channelCount());
	const bool flt = f.sampleFormat() == QAudioFormat::Float;
	const size_t alvo = size_t(qMax(8000, f.sampleRate()) / 10);
	connect(mic_io, &QIODevice::readyRead, this, [this, ch, flt, alvo]() {
		if(!mic_io)
			return;
		const QByteArray b = mic_io->readAll();
		const size_t passo = size_t(ch) * (flt ? sizeof(float) : sizeof(int16_t));
		const size_t n = size_t(b.size()) / passo;
		for(size_t i = 0; i < n; i++)
		{
			double x = flt ? double(reinterpret_cast<const float *>(b.constData())[i * size_t(ch)])
				: double(reinterpret_cast<const int16_t *>(b.constData())[i * size_t(ch)]) / 32768.0;
			mic_acc += x * x;
			if(++mic_n >= alvo)
			{
				det_mic.quadro(10.0 * std::log10(mic_acc / double(mic_n) + 1e-10));
				mic_exc = det_mic.pronto() ? det_mic.excesso() : 0.0;
				mic_acc = 0;
				mic_n = 0;
			}
		}
	});
	emit autoChanged();
}

void ClipRecorder::stopMic()
{
	if(!mic_source)
		return;
	mic_source->stop();
	mic_source->deleteLater();
	mic_source = nullptr;
	mic_io = nullptr;
	mic_exc = 0;
	emit autoChanged();
}

// ---------------------------------------------------------------- vindo da sessão

void ClipRecorder::beginStream(bool is_hevc, const QString &t, int width, int height)
{
	{
		QMutexLocker l(&mutex);
		ring.clear();
		buffer_bytes = 0;
		hevc = is_hevc;
		title = t;
		video_w = width > 0 ? width : 1920;
		video_h = height > 0 ? height : 1080;
		last_key_us = -1;
		params_latest.clear();
		session_dir.clear();
		last_key_request_us = -1;
		is_streaming = true;
		det_jogo.zerar();
		acc_pot = 0;
		acc_n = 0;
		t_audio = 0;
		seguindo = false;
		ultimo_t = -1e9;
		sessao_gravando = false;
		sessao_cheio = false;
		sessao_pasta.clear();
		sessao_ini_us = -1;
		sessao_partes = 0;
		sessao_segundos = 0;
		sessao_bytes = 0;
	}
	// sugestão de momentos (desligada por padrão): grava a sessão inteira só com ela ligada e com espaço no disco
	if(sugestaoLigada())
	{
		const double livre = espacoSessao().value(QStringLiteral("livreGb")).toDouble();
		if(livre >= SESSAO_PISO_GB)
		{
			QString base = t;
			base.replace(QRegularExpression(QStringLiteral("[^\\w\\- ]")), QString());
			base = base.simplified().left(40);
			const QString pasta = pastaSessoes() + QLatin1Char('/') + QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH-mm-ss"))
				+ (base.isEmpty() ? QString() : QLatin1Char(' ') + base);
			if(QDir().mkpath(pasta))
			{
				QMutexLocker l(&mutex);
				sessao_pasta = pasta;
				sessao_gravando = true;
			}
		}
		else
			QMetaObject::invokeMethod(this, [this, livre]() { emit sessaoSemEspaco(livre); }, Qt::QueuedConnection);
	}
	QMetaObject::invokeMethod(this, [this]() {
		auto_count = 0;
		if(auto_enabled && auto_mic)
			startMic();
		emit autoChanged();
	}, Qt::QueuedConnection);
	emit streamingChanged();
}

void ClipRecorder::endStream()
{
	QString pasta_sessao, jogo_sessao;
	double seg_sessao = 0;
	{
		QMutexLocker l(&mutex);
		if(sessao_gravando)
		{
			if(sessao_ini_us >= 0 && !ring.empty())
				sessaoParteLocked(ring.back().t_us + 1, true);
			sessao_gravando = false;
			pasta_sessao = sessao_pasta;
			jogo_sessao = title;
			seg_sessao = sessao_segundos;
		}
		ring.clear();
		buffer_bytes = 0;
		is_streaming = false;
	}
	QMetaObject::invokeMethod(this, [this]() { stopMic(); }, Qt::QueuedConnection);
	if(!pasta_sessao.isEmpty())
	{
		// as partes são gravadas fora desta thread: espera a última fechar (no máximo 20 s) antes de avisar
		for(int i = 0; i < 400 && sessao_escrevendo.load() > 0; i++)
			QThread::msleep(50);
		if(sessao_partes > 0)
			QMetaObject::invokeMethod(this, [this, pasta_sessao, jogo_sessao, seg_sessao]() { emit sessaoGravada(pasta_sessao, jogo_sessao, seg_sessao); }, Qt::QueuedConnection);
		else
			QDir(pasta_sessao).removeRecursively();   // nada gravado: a pasta vazia não fica pra trás
	}
	emit streamingChanged();
	emit bufferChanged();
}

void ClipRecorder::trimLocked()
{
	if(ring.empty())
		return;
	const qint64 keep_us = qint64(qMax(clip_seconds, auto_enabled ? auto_seconds : 0) + 12) * 1000000;
	const qint64 newest = ring.back().t_us;
	// sugestão ligada: a parte aberta da sessão (desde sessao_ini_us, uns 60 s) fica no anel até ser gravada
	const qint64 segura = (sessao_gravando && sessao_ini_us >= 0) ? sessao_ini_us : newest + 1;
	// teto de 900 MB, só por segurança (90 s de 1080p60 dão uns 170 MB)
	while(!ring.empty() && ((newest - ring.front().t_us > keep_us && ring.front().t_us < segura) || buffer_bytes > 900ll * 1024 * 1024))
	{
		buffer_bytes -= ring.front().data.size();
		ring.pop_front();
	}
}

void ClipRecorder::pushVideo(const uint8_t *buf, size_t size)
{
	const qint64 now = clock.nsecsElapsed() / 1000;
	if(SoCabecalho(buf, size, hevc))
	{
		QByteArray cab(reinterpret_cast<const char *>(buf), int(size));
		const QByteArray ps = ParameterSets(cab, hevc);
		QMutexLocker l(&mutex);
		params_latest = ps;
		return;   // não vira amostra do vídeo: só guarda pro cabeçalho do mp4
	}
	const bool key = IsKeyframe(buf, size, hevc);
	bool sinal = false;
	{
		QMutexLocker l(&mutex);
		if(!is_streaming)
			return;
		ring.push_back({QByteArray(reinterpret_cast<const char *>(buf), int(size)), now, true, key});
		if(key)
		{
			const QByteArray ps = ParameterSets(ring.back().data, hevc);
			if(ps.size() > 8)
				params_latest = ps;
		}
		buffer_bytes += qint64(size);
		if(key)
			last_key_us = now;
		if(key && sessao_gravando && !sessao_cheio)
		{
			if(sessao_ini_us < 0)
				sessao_ini_us = now;
			else if(now - sessao_ini_us >= qint64(SESSAO_PARTE_S) * 1000000)
				sessaoParteLocked(now, false);
		}
		const qint64 antes = buffer_bytes / (1024 * 1024);
		trimLocked();
		sinal = (buffer_bytes / (1024 * 1024)) != antes;
	}
	if(sinal)
		emit bufferChanged();
}

void ClipRecorder::setAudioFormat(int channels, int rate)
{
	QMutexLocker l(&mutex);
	audio_channels = channels > 0 ? channels : 2;
	audio_rate = rate > 0 ? rate : 48000;
}

void ClipRecorder::pushAudio(const uint8_t *buf, size_t size)
{
	const qint64 now = clock.nsecsElapsed() / 1000;
	QMutexLocker l(&mutex);
	if(!is_streaming)
		return;
	ring.push_back({QByteArray(reinterpret_cast<const char *>(buf), int(size)), now, false, false});
	buffer_bytes += qint64(size);
}

bool ClipRecorder::wantsKeyframe()
{
	const qint64 now = clock.nsecsElapsed() / 1000;
	QMutexLocker l(&mutex);
	if(!is_streaming)
		return false;
	if(last_key_us >= 0 && now - last_key_us < 8000000)
		return false;
	if(last_key_request_us >= 0 && now - last_key_request_us < 3000000)
		return false;
	last_key_request_us = now;
	return true;
}

// ---------------------------------------------------------------- preferências

void ClipRecorder::setSeconds(int s)
{
	QMutexLocker l(&mutex);
	clip_seconds = qBound(30, s, 300);
}

// uma pasta por transmissão: criada no primeiro clipe, "<data hora> <jogo>"
QString ClipRecorder::startSession(const QString &t)
{
	QString base = t;
	base.replace(QRegularExpression(QStringLiteral("[^\\w\\- ]")), QString());
	base = base.simplified();
	if(base.isEmpty())
		base = QStringLiteral("Jogo");
	session_title = t;
	session_dir = clips_dir + QLatin1Char('/') + QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH-mm")) + QLatin1Char(' ') + base;
	QDir().mkpath(session_dir);
	emit libraryChanged();
	return session_dir;
}

QString ClipRecorder::clipsDir() const
{
	return clips_dir;
}

void ClipRecorder::setClipsDir(const QString &dir)
{
	if(!dir.isEmpty())
		clips_dir = dir;
	emit libraryChanged();
}

QString ClipRecorder::tempCaptureDir() const
{
	const QString d = QStandardPaths::writableLocation(QStandardPaths::TempLocation) + QStringLiteral("/IncipitPlay-captura");
	QDir().mkpath(d);
	return d;
}

bool ClipRecorder::removeTemp(const QString &path)
{
	const QFileInfo fi(path);
	if(QDir(fi.absolutePath()) != QDir(tempCaptureDir()) || fi.suffix() != QLatin1String("mkv"))
		return false;
	return QFile::remove(path);
}

static QString CaminhoReal(const QString &p);

// ---------------------------------------------------------------- sugestão de momentos (03/12)
// A chave mora em clipes/sugestao e nasce desligada: instalação nova não tem a chave e a atualizada também não (nenhuma
// versão antes desta gravou esse nome), então as duas leem "não". Só o clique na chave liga.
bool ClipRecorder::sugestaoLigada() const
{
	return QSettings().value(QStringLiteral("clipes/sugestao"), false).toBool();
}

void ClipRecorder::setSugestao(bool ligada)
{
	QSettings().setValue(QStringLiteral("clipes/sugestao"), ligada);
	emit sugestaoMudou();
}

QString ClipRecorder::pastaSessoes() const
{
	// no mesmo disco dos clipes (a sessão é grande), numa pasta que a biblioteca não lista
	return clips_dir + QStringLiteral("/_Sessões gravadas");
}

QVariantMap ClipRecorder::espacoSessao() const
{
	QDir().mkpath(clips_dir);
	const double livre = QStorageInfo(clips_dir).bytesAvailable() / 1073741824.0;
	double porHora = SESSAO_GB_HORA;
	bool medido = false;
	{
		QMutexLocker l(&mutex);
		if(sessao_segundos >= 60)
		{
			porHora = sessao_bytes / sessao_segundos * 3600 / 1073741824.0;
			medido = true;
		}
	}
	QVariantMap m;
	m[QStringLiteral("livreGb")] = qRound(livre * 10) / 10.0;
	m[QStringLiteral("gbPorHora")] = qRound(porHora * 10) / 10.0;
	m[QStringLiteral("medido")] = medido;
	m[QStringLiteral("pisoGb")] = SESSAO_PISO_GB;
	m[QStringLiteral("pasta")] = pastaSessoes();
	return m;
}

bool ClipRecorder::apagarGravacaoSessao(const QString &pasta)
{
	// só uma pasta que mora direto dentro de "_Sessões gravadas" e só com as partes dela (parte-0001.mp4, momentos.json)
	const QString raiz = CaminhoReal(pastaSessoes());
	const QString alvo = CaminhoReal(pasta);
	if(raiz.isEmpty() || alvo.isEmpty() || QFileInfo(alvo).absolutePath().compare(raiz, Qt::CaseInsensitive) != 0)
		return false;
	{
		QMutexLocker l(&mutex);
		if(sessao_gravando && CaminhoReal(sessao_pasta).compare(alvo, Qt::CaseInsensitive) == 0)
			return false;      // a sessão ainda está gravando nela
	}
	static const QRegularExpression permitido(QStringLiteral("^(parte-\\d{4}\\.mp4|momentos\\.json|audio\\.wav|lista\\.txt|[\\w\\- ]+\\.jpg)$"));
	const QFileInfoList itens = QDir(alvo).entryInfoList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
	for(const QFileInfo &f : itens)
		if(!f.isFile() || f.isSymLink() || !permitido.match(f.fileName()).hasMatch())
			return false;   // tem coisa que não é da gravação: não apaga nada
	for(const QFileInfo &f : itens)
		QFile::remove(f.absoluteFilePath());
	return QDir().rmdir(alvo);
}

QString ClipRecorder::defaultEditingInbox() const
{
	return QString();
}

// ---------------------------------------------------------------- atalho global

bool ClipRecorder::setHotkey(const QString &combo)
{
#ifdef Q_OS_WIN
	if(hotkey_registered)
		UnregisterHotKey(nullptr, HOTKEY_ID);
	hotkey_registered = false;
	unsigned mod = MOD_NOREPEAT, vk = 0;
	const QStringList partes = combo.split(QLatin1Char('+'), Qt::SkipEmptyParts);
	for(QString p : partes)
	{
		p = p.trimmed().toUpper();
		if(p == QLatin1String("ALT")) mod |= MOD_ALT;
		else if(p == QLatin1String("CTRL")) mod |= MOD_CONTROL;
		else if(p == QLatin1String("SHIFT")) mod |= MOD_SHIFT;
		else if(p.startsWith(QLatin1Char('F')) && p.size() > 1) vk = VK_F1 + p.mid(1).toUInt() - 1;
		else if(p.size() == 1) vk = p.at(0).unicode();
	}
	hotkey_text = combo;
	if(vk)
		hotkey_registered = RegisterHotKey(nullptr, HOTKEY_ID, mod, vk);
	hotkey_mod = mod;
	hotkey_vk = vk;
#endif
	emit hotkeyChanged();
	return hotkey_registered;
}

bool ClipRecorder::nativeEventFilter(const QByteArray &type, void *message, qintptr *)
{
#ifdef Q_OS_WIN
	if(type == "windows_dispatcher_MSG" || type == "windows_generic_MSG")
	{
		MSG *msg = static_cast<MSG *>(message);
		if(msg->message == WM_HOTKEY && msg->wParam == HOTKEY_ID)
		{
			QTimer::singleShot(0, this, &ClipRecorder::onHotkey);
			return true;
		}
	}
#endif
	return false;
}

void ClipRecorder::onHotkey()
{
	emit clipRequested();
	if(is_streaming)
		saveRange(clip_seconds, QStringLiteral("atalho"), 0);
	if(obs_enabled)
		obsSave();
}

// ---------------------------------------------------------------- gravar o mp4

static QString NovoNome(const QString &dir, const QString &title)
{
	QString base = title;
	base.replace(QRegularExpression(QStringLiteral("[^\\w\\- ]")), QString());
	base = base.simplified();
	if(base.isEmpty())
		base = QStringLiteral("Clipe");
	return dir + QLatin1Char('/') + base + QLatin1Char(' ') + QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH-mm-ss")) + QStringLiteral(".mp4");
}

struct Recorte { std::vector<QByteArray> data; std::vector<qint64> t; std::vector<char> video; std::vector<char> key; QByteArray params; };

static QString EscreverMp4(const QString &out, const Recorte &r, bool hevc, int w, int h, int channels, int rate, double *dur)
{
	AVFormatContext *fmt = nullptr;
	const QByteArray out8 = QFile::encodeName(out);
	if(avformat_alloc_output_context2(&fmt, nullptr, "mp4", out8.constData()) < 0 || !fmt)
		return QStringLiteral("não deu pra criar o arquivo");

	// vídeo: parâmetros tirados do primeiro quadro-chave, Annex B (o muxer converte)
	QByteArray params;
	size_t first = 0;
	for(; first < r.data.size(); first++)
		if(r.video[first] && r.key[first]) { params = ParameterSets(r.data[first], hevc); break; }
	const bool sem_params_no_quadro = params.size() <= 8;
	if(sem_params_no_quadro)
		params = r.params;       // o quadro-chave do meio da sessão vem sem eles
	AVStream *vs = avformat_new_stream(fmt, nullptr);
	vs->codecpar->codec_type = AVMEDIA_TYPE_VIDEO;
	vs->codecpar->codec_id = hevc ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264;
	vs->codecpar->width = w;
	vs->codecpar->height = h;
	vs->codecpar->extradata = static_cast<uint8_t *>(av_mallocz(size_t(params.size()) + AV_INPUT_BUFFER_PADDING_SIZE));
	memcpy(vs->codecpar->extradata, params.constData(), size_t(params.size()));
	vs->codecpar->extradata_size = params.size();
	vs->time_base = AVRational{1, 90000};
	vs->avg_frame_rate = AVRational{60, 1};

	// áudio: Opus como veio, com o cabeçalho OpusHead
	AVStream *as = avformat_new_stream(fmt, nullptr);
	as->codecpar->codec_type = AVMEDIA_TYPE_AUDIO;
	as->codecpar->codec_id = AV_CODEC_ID_OPUS;
	as->codecpar->sample_rate = 48000;
	av_channel_layout_default(&as->codecpar->ch_layout, channels);
	uint8_t head[19] = {'O', 'p', 'u', 's', 'H', 'e', 'a', 'd', 1, uint8_t(channels), 0x38, 0x01,
		uint8_t(rate & 0xFF), uint8_t((rate >> 8) & 0xFF), uint8_t((rate >> 16) & 0xFF), uint8_t((rate >> 24) & 0xFF), 0, 0, 0};
	as->codecpar->extradata = static_cast<uint8_t *>(av_mallocz(sizeof(head) + AV_INPUT_BUFFER_PADDING_SIZE));
	memcpy(as->codecpar->extradata, head, sizeof(head));
	as->codecpar->extradata_size = sizeof(head);
	as->codecpar->initial_padding = 312;
	as->time_base = AVRational{1, 48000};

	if(avio_open(&fmt->pb, out8.constData(), AVIO_FLAG_WRITE) < 0)
	{
		avformat_free_context(fmt);
		return QStringLiteral("não deu pra escrever na pasta de clipes");
	}
	AVDictionary *opts = nullptr;
	av_dict_set(&opts, "movflags", "+faststart", 0);
	if(avformat_write_header(fmt, &opts) < 0)
	{
		av_dict_free(&opts);
		avio_closep(&fmt->pb);
		avformat_free_context(fmt);
		QFile::remove(out);
		return QStringLiteral("o formato do vídeo não fechou");
	}
	av_dict_free(&opts);

	const qint64 t0 = r.t[first];
	qint64 last_v = -1, audio_pts = -1, fim = t0;
	AVPacket *pkt = av_packet_alloc();
	for(size_t i = first; i < r.data.size(); i++)
	{
		const qint64 rel = r.t[i] - t0;
		if(rel < 0)
			continue;
		av_packet_unref(pkt);
		// o primeiro quadro leva os parâmetros na frente, pra qualquer player abrir sem depender do cabeçalho
		const QByteArray &dado = (i == first && sem_params_no_quadro) ? (params + r.data[i]) : r.data[i];
		if(av_new_packet(pkt, dado.size()) < 0)
			break;
		memcpy(pkt->data, dado.constData(), size_t(dado.size()));
		if(r.video[i])
		{
			qint64 pts = av_rescale_q(rel, AVRational{1, 1000000}, vs->time_base);
			if(pts <= last_v)
				pts = last_v + 1;
			last_v = pts;
			pkt->stream_index = vs->index;
			pkt->pts = pkt->dts = pts;
			if(r.key[i])
				pkt->flags |= AV_PKT_FLAG_KEY;
		}
		else
		{
			const int n = OpusSamples(reinterpret_cast<const uint8_t *>(r.data[i].constData()), size_t(r.data[i].size()));
			if(audio_pts < 0)
				audio_pts = av_rescale_q(rel, AVRational{1, 1000000}, as->time_base);
			pkt->stream_index = as->index;
			pkt->pts = pkt->dts = audio_pts;
			pkt->duration = n;
			audio_pts += n;
		}
		fim = r.t[i];
		if(av_interleaved_write_frame(fmt, pkt) < 0)
			break;
	}
	av_packet_free(&pkt);
	av_write_trailer(fmt);
	avio_closep(&fmt->pb);
	avformat_free_context(fmt);
	if(dur)
		*dur = double(fim - t0) / 1e6;
	return QString();
}

// uma parte da sessão: do quadro-chave sessao_ini_us até ate_us (sem ele), copiada sem recodificar como o clipe
void ClipRecorder::sessaoParteLocked(qint64 ate_us, bool fim)
{
	Recorte r;
	qint64 bytes = 0;
	for(const Packet &p : ring)
	{
		if(p.t_us < sessao_ini_us || p.t_us >= ate_us)
			continue;
		r.data.push_back(p.data);
		r.t.push_back(p.t_us);
		r.video.push_back(p.video);
		r.key.push_back(p.key);
		bytes += p.data.size();
	}
	const qint64 ini = sessao_ini_us;
	sessao_ini_us = fim ? -1 : ate_us;
	// o disco encheu no meio do jogo: para de gravar (as partes que já estão lá ficam) e avisa
	if(!fim)
	{
		const double livre = QStorageInfo(sessao_pasta).bytesAvailable() / 1073741824.0;
		if(livre < SESSAO_PARA_GB)
		{
			sessao_cheio = true;
			sessao_ini_us = -1;
			QMetaObject::invokeMethod(this, [this, livre]() { emit sessaoSemEspaco(livre); }, Qt::QueuedConnection);
		}
	}
	if(r.data.empty())
		return;
	r.params = params_latest;
	sessao_partes++;
	sessao_bytes += bytes;
	sessao_segundos += double((fim ? r.t.back() : ate_us) - ini) / 1e6;
	const QString out = sessao_pasta + QStringLiteral("/parte-%1.mp4").arg(sessao_partes, 4, 10, QLatin1Char('0'));
	const bool is_hevc = hevc;
	const int w = video_w, h = video_h, ch = audio_channels, rate = audio_rate;
	sessao_escrevendo++;
	(void)QtConcurrent::run([this, out, r = std::move(r), is_hevc, w, h, ch, rate]() {
		double dur = 0;
		EscreverMp4(out, r, is_hevc, w, h, ch, rate, &dur);
		sessao_escrevendo--;
	});
}

QString ClipRecorder::saveNow()
{
	return saveRange(clip_seconds, QStringLiteral("botao"), 0);
}

QString ClipRecorder::saveNowFrom(const QString &origem)
{
	return saveRange(clip_seconds, origem == QLatin1String("atalho") ? origem : QStringLiteral("botao"), 0);
}

QString ClipRecorder::saveRange(int pedidos, const QString &origem, double score)
{
	Recorte r;
	bool is_hevc;
	int ch, rate, secs, w, h;
	QString t;
	const bool automatico = origem == QLatin1String("auto");
	{
		QMutexLocker l(&mutex);
		if(!is_streaming || ring.empty())
		{
			if(!automatico)
				emit clipFailed(QStringLiteral("Não tem jogo rodando agora."));
			return QString();
		}
		secs = qBound(5, pedidos, 300);
		const qint64 corte = ring.back().t_us - qint64(secs) * 1000000;
		// começa no último quadro-chave antes do corte (ou no primeiro depois, se não houver)
		size_t inicio = 0;
		bool achou = false;
		for(size_t i = 0; i < ring.size(); i++)
		{
			if(ring[i].video && ring[i].key)
			{
				if(ring[i].t_us <= corte || !achou)
				{
					inicio = i;
					achou = true;
				}
				if(ring[i].t_us > corte)
					break;
			}
		}
		if(!achou)
		{
			if(!automatico)
				emit clipFailed(QStringLiteral("Ainda sem quadro-chave do console. Tente de novo em alguns segundos."));
			return QString();
		}
		for(size_t i = inicio; i < ring.size(); i++)
		{
			r.data.push_back(ring[i].data);
			r.t.push_back(ring[i].t_us);
			r.video.push_back(ring[i].video);
			r.key.push_back(ring[i].key);
		}
		r.params = params_latest;
		is_hevc = hevc;
		ch = audio_channels;
		rate = audio_rate;
		w = video_w;
		h = video_h;
		t = title;
	}
	if(session_dir.isEmpty() || session_title != t)
		startSession(t);
	const QString out = NovoNome(session_dir, automatico ? t + QStringLiteral(" auto") : t);
	(void)QtConcurrent::run([this, out, r = std::move(r), is_hevc, w, h, ch, rate, t, origem, score, automatico]() {
		double dur = 0;
		const QString erro = EscreverMp4(out, r, is_hevc, w, h, ch, rate, &dur);
		QMetaObject::invokeMethod(this, [this, out, erro, t, dur, origem, score, automatico]() {
			if(!erro.isEmpty())
			{
				if(!automatico)
					emit clipFailed(QStringLiteral("O clipe não salvou: ") + erro + QLatin1Char('.'));
				return;
			}
			writeSidecar(out, t, dur, origem, score);
			makeThumbnail(out);
			emit clipSaved(out, t, dur);
			if(automatico)
				emit autoClipSaved(out, score);
			emit libraryChanged();
		}, Qt::QueuedConnection);
	});
	return out;
}

// fim dos arquivos da placa de captura (gravados em .mkv pela aba Switch): copia sem recodificar
QString ClipRecorder::saveTailOfFiles(const QStringList &files, int seconds, const QString &t)
{
	if(session_dir.isEmpty() || session_title != t)
		startSession(t);
	const QString out = NovoNome(session_dir, t);
	const int secs = qBound(5, seconds, 300);
	(void)QtConcurrent::run([this, files, out, secs, t]() {
		struct P { AVPacket *p; int stream; double t; bool key; };
		std::vector<P> todos;
		AVFormatContext *modelo = nullptr;
		double base = 0, total = 0;
		for(const QString &f : files)
		{
			if(!QFileInfo::exists(f))
				continue;
			AVFormatContext *in = nullptr;
			if(avformat_open_input(&in, QFile::encodeName(f).constData(), nullptr, nullptr) < 0)
				continue;
			avformat_find_stream_info(in, nullptr);
			double fim = base;
			AVPacket *pkt = av_packet_alloc();
			while(av_read_frame(in, pkt) >= 0)
			{
				AVStream *s = in->streams[pkt->stream_index];
				const int64_t ts = pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts;
				if(ts == AV_NOPTS_VALUE) { av_packet_unref(pkt); continue; }
				const double tt = base + ts * av_q2d(s->time_base);
				fim = qMax(fim, tt);
				todos.push_back({av_packet_clone(pkt), pkt->stream_index, tt, (pkt->flags & AV_PKT_FLAG_KEY) && s->codecpar->codec_type == AVMEDIA_TYPE_VIDEO});
				av_packet_unref(pkt);
			}
			av_packet_free(&pkt);
			base = fim + 0.02;
			total = fim;
			if(modelo)
				avformat_close_input(&in);
			else
				modelo = in;
		}
		QString erro;
		double dur = 0;
		if(!modelo || todos.empty())
			erro = QStringLiteral("a gravação da placa ainda não começou");
		else
		{
			const double corte = total - secs;
			size_t inicio = 0;
			for(size_t i = 0; i < todos.size(); i++)
				if(todos[i].key && todos[i].t <= corte) inicio = i;
			AVFormatContext *fmt = nullptr;
			const QByteArray out8 = QFile::encodeName(out);
			avformat_alloc_output_context2(&fmt, nullptr, "mp4", out8.constData());
			for(unsigned s = 0; fmt && s < modelo->nb_streams; s++)
			{
				AVStream *os = avformat_new_stream(fmt, nullptr);
				avcodec_parameters_copy(os->codecpar, modelo->streams[s]->codecpar);
				os->codecpar->codec_tag = 0;
				os->time_base = modelo->streams[s]->time_base;
			}
			if(!fmt || avio_open(&fmt->pb, out8.constData(), AVIO_FLAG_WRITE) < 0 || avformat_write_header(fmt, nullptr) < 0)
				erro = QStringLiteral("não deu pra escrever na pasta de clipes");
			else
			{
				const double t0 = todos[inicio].t;
				for(size_t i = inicio; i < todos.size(); i++)
				{
					AVPacket *p = todos[i].p;
					if(todos[i].stream >= int(fmt->nb_streams) || todos[i].t < t0)
						continue;
					AVStream *os = fmt->streams[todos[i].stream];
					const int64_t ts = int64_t((todos[i].t - t0) / av_q2d(os->time_base));
					p->pts = p->dts = ts;
					p->stream_index = todos[i].stream;
					av_interleaved_write_frame(fmt, p);
					dur = todos[i].t - t0;
				}
				av_write_trailer(fmt);
				avio_closep(&fmt->pb);
			}
			if(fmt)
				avformat_free_context(fmt);
			avformat_close_input(&modelo);
		}
		for(auto &p : todos)
			av_packet_free(&p.p);
		QMetaObject::invokeMethod(this, [this, out, erro, t, dur]() {
			if(!erro.isEmpty())
			{
				emit clipFailed(QStringLiteral("O clipe não salvou: ") + erro + QLatin1Char('.'));
				return;
			}
			writeSidecar(out, t, dur, QStringLiteral("placa"));
			makeThumbnail(out);
			emit clipSaved(out, t, dur);
			emit libraryChanged();
		}, Qt::QueuedConnection);
	});
	return out;
}

void ClipRecorder::writeSidecar(const QString &mp4, const QString &t, double seconds, const QString &origem, double score)
{
	QJsonObject o;
	o[QStringLiteral("jogo")] = t;
	if(!origem.isEmpty())
		o[QStringLiteral("origem")] = origem;              // auto | atalho | botao | placa
	if(score > 0)
		o[QStringLiteral("forca_db")] = qRound(score * 10) / 10.0;
	o[QStringLiteral("segundos")] = qRound(seconds * 10) / 10.0;
	o[QStringLiteral("criado")] = QDateTime::currentDateTime().toString(Qt::ISODate);
	QFile f(mp4.left(mp4.size() - 4) + QStringLiteral(".json"));
	if(f.open(QIODevice::WriteOnly))
		f.write(QJsonDocument(o).toJson());
}

// miniatura: o primeiro quadro do clipe, 480 px de largura
void ClipRecorder::makeThumbnail(const QString &mp4)
{
	auto *player = new QMediaPlayer(this);
	auto *sink = new QVideoSink(player);
	player->setVideoSink(sink);
	const QString jpg = mp4.left(mp4.size() - 4) + QStringLiteral(".jpg");
	connect(sink, &QVideoSink::videoFrameChanged, player, [this, player, jpg](const QVideoFrame &frame) {
		if(!frame.isValid())
			return;
		const QImage img = frame.toImage();
		if(img.isNull())
			return;
		img.scaledToWidth(480, Qt::SmoothTransformation).save(jpg, "JPG", 85);
		player->stop();
		player->deleteLater();
		emit libraryChanged();
	});
	connect(player, &QMediaPlayer::errorOccurred, player, [player]() { player->deleteLater(); });
	QTimer::singleShot(15000, player, [player]() { player->deleteLater(); });
	player->setSource(QUrl::fromLocalFile(mp4));
	player->play();
}

// ---------------------------------------------------------------- biblioteca

static QVariantMap DadosDoClipe(const QFileInfo &fi)
{
	QVariantMap m;
	m[QStringLiteral("caminho")] = fi.absoluteFilePath();
	m[QStringLiteral("nome")] = fi.completeBaseName();
	m[QStringLiteral("criado")] = fi.lastModified();
	m[QStringLiteral("tamanhoMb")] = qRound(fi.size() / 1048576.0 * 10) / 10.0;
	const QString base = fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName();
	QFile js(base + QStringLiteral(".json"));
	if(js.open(QIODevice::ReadOnly))
	{
		const QJsonObject o = QJsonDocument::fromJson(js.readAll()).object();
		m[QStringLiteral("jogo")] = o.value(QStringLiteral("jogo")).toString();
		m[QStringLiteral("segundos")] = o.value(QStringLiteral("segundos")).toDouble();
		m[QStringLiteral("enviado")] = o.value(QStringLiteral("enviado")).toBool();
		m[QStringLiteral("edita")] = o.value(QStringLiteral("edita")).toString();   // "" | enviado | guardado | erro
		m[QStringLiteral("origem")] = o.value(QStringLiteral("origem")).toString();
		m[QStringLiteral("forca")] = o.value(QStringLiteral("forca_db")).toDouble();
	}
	const QString jpg = base + QStringLiteral(".jpg");
	m[QStringLiteral("miniatura")] = QFileInfo::exists(jpg) ? QUrl::fromLocalFile(jpg).toString() + QStringLiteral("?") + QString::number(QFileInfo(jpg).lastModified().toMSecsSinceEpoch()) : QString();
	return m;
}

QVariantList ClipRecorder::library() const
{
	QVariantList sessoes;
	QDir d(clips_dir);
	const QStringList mp4 = {QStringLiteral("*.mp4")};
	const QFileInfoList pastas = d.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name | QDir::Reversed);
	auto juntar = [&](const QFileInfo &pasta, bool atual) {
		QVariantList clipes;
		for(const QFileInfo &fi : QDir(pasta.absoluteFilePath()).entryInfoList(mp4, QDir::Files, QDir::Time))
			clipes.append(DadosDoClipe(fi));
		if(clipes.isEmpty() && !atual)
			return;
		QVariantMap s;
		s[QStringLiteral("pasta")] = pasta.absoluteFilePath();
		s[QStringLiteral("nome")] = pasta.fileName();
		s[QStringLiteral("atual")] = atual;
		s[QStringLiteral("clipes")] = clipes;
		sessoes.append(s);
	};
	if(!session_dir.isEmpty())
		juntar(QFileInfo(session_dir), true);
	for(const QFileInfo &p : pastas)
		// "Editados" é a saída da edição automática (IncipitEdicao), não uma transmissão
		// pasta que é link ou junção pra fora da pasta de clipes não entra na biblioteca (ataque de 30/11)
		// "_Sessões gravadas" é a gravação temporária da sugestão de momentos, não clipe
		if(QDir(p.absoluteFilePath()) != QDir(session_dir) && p.fileName().compare(QStringLiteral("Editados"), Qt::CaseInsensitive) != 0
			&& p.fileName().compare(QStringLiteral("_Sessões gravadas"), Qt::CaseInsensitive) != 0
			&& !p.isSymLink() && !p.isJunction())
			juntar(p, false);
	// clipes soltos na raiz (versão antiga ou copiados à mão)
	QVariantList soltos;
	for(const QFileInfo &fi : d.entryInfoList(mp4, QDir::Files, QDir::Time))
		soltos.append(DadosDoClipe(fi));
	if(!soltos.isEmpty())
		sessoes.append(QVariantMap{{QStringLiteral("pasta"), clips_dir}, {QStringLiteral("nome"), QStringLiteral("Outros clipes")}, {QStringLiteral("atual"), false}, {QStringLiteral("clipes"), soltos}});
	return sessoes;
}

bool ClipRecorder::trash(const QString &path)
{
	const QFileInfo fi(path);
	const QString raiz = QDir(clips_dir).canonicalPath() + QLatin1Char('/');
	if(!fi.exists() || !fi.canonicalFilePath().startsWith(raiz, Qt::CaseInsensitive) || fi.suffix().compare(QStringLiteral("mp4"), Qt::CaseInsensitive) != 0)
		return false;
	const QString base = fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName();
	const bool ok = QFile::moveToTrash(path);
	QFile::moveToTrash(base + QStringLiteral(".json"));
	QFile::moveToTrash(base + QStringLiteral(".jpg"));
	emit libraryChanged();
	return ok;
}

static bool DentroDaPasta(const QString &arquivo, const QString &pasta);

QString ClipRecorder::sendToEditing(const QString &path, const QString &inbox, const QString &pedido)
{
	const QFileInfo fi(path);
	// mesma trava do Edita: só clipe que mora na pasta de clipes do Play
	if(!fi.exists() || inbox.isEmpty() || !DentroDaPasta(path, clips_dir))
		return QString();
	QDir().mkpath(inbox);
	const QString dest = inbox + QLatin1Char('/') + fi.fileName();
	if(!QFileInfo::exists(dest) && !QFile::copy(path, dest))
		return QString();
	const QString base = fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName();
	// o pedido vai junto: um .json (pra máquina) e um .txt (pra quem abrir a pasta)
	QJsonObject o;
	QFile js(base + QStringLiteral(".json"));
	if(js.open(QIODevice::ReadOnly))
		o = QJsonDocument::fromJson(js.readAll()).object();
	js.close();
	o[QStringLiteral("pedido")] = pedido.left(2000);
	o[QStringLiteral("clipe")] = fi.fileName();
	o[QStringLiteral("enviado_em")] = QDateTime::currentDateTime().toString(Qt::ISODate);
	QFile out(inbox + QLatin1Char('/') + fi.completeBaseName() + QStringLiteral(".json"));
	if(out.open(QIODevice::WriteOnly))
		out.write(QJsonDocument(o).toJson());
	QFile txt(inbox + QLatin1Char('/') + fi.completeBaseName() + QStringLiteral(".txt"));
	if(txt.open(QIODevice::WriteOnly | QIODevice::Text))
		txt.write((QStringLiteral("Clipe: ") + fi.fileName() + QStringLiteral("\nPedido: ") + pedido.left(2000) + QStringLiteral("\n")).toUtf8());
	// marca na biblioteca que já foi
	QJsonObject marca;
	if(js.open(QIODevice::ReadOnly)) { marca = QJsonDocument::fromJson(js.readAll()).object(); js.close(); }
	marca[QStringLiteral("enviado")] = true;
	if(js.open(QIODevice::WriteOnly)) js.write(QJsonDocument(marca).toJson());
	emit libraryChanged();
	return dest;
}

// ---------------------------------------------------------------- Edita Como Eu (pasta combinada)
// Contrato: EDICAO/EDITA-COMO-EU/CONTRATO-PLAY.md. O Edita se registra no HKCU quando o servidor dele sobe; o Play
// só escreve na pasta "entrada" que ele disse. Por clipe: <nome>.mp4 (link ou cópia), <nome>.json (só os campos do
// contrato, nada de chave nem caminho) e <nome>.txt. Sem o Edita no PC, o pedido fica na fila do Play
// (edita/pendentes) e vai sozinho quando ele aparecer.

// ---------------------------------------------------------------- molde por jogo e enquadramento (03/12)
// Contrato: campos "molde" (slug de um molde do Edita) e "enquadramento" (preencher | caber | desfocado), opcionais.
// Pedido sem eles vale o padrão do Edita, igual a antes. O Play guarda por jogo o molde e o último enquadramento.

static QString ChaveJogo(const QString &jogo)
{
	return jogo.simplified().left(60).toLower();
}

static bool MoldeValido(const QString &m)
{
	static const QRegularExpression re(QStringLiteral("^[a-z0-9][a-z0-9-]{0,49}$"));
	return re.match(m).hasMatch();
}

static QString EnquadramentoValido(const QString &e)
{
	const QString v = e.trimmed().toLower();
	return (v == QLatin1String("preencher") || v == QLatin1String("caber") || v == QLatin1String("desfocado")) ? v : QString();
}

static QString JogoDoClipe(const QString &mp4)
{
	const QFileInfo fi(mp4);
	QFile js(fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName() + QStringLiteral(".json"));
	if(js.size() >= 65536 || !js.open(QIODevice::ReadOnly))
		return QString();
	return QJsonDocument::fromJson(js.readAll()).object().value(QStringLiteral("jogo")).toString().left(60);
}

static QString RegistroEdita()
{
	// teste sem mexer no registro de verdade (ex.: "Edita Como Eu (teste)" pra simular o Edita não instalado)
	const QString teste = qEnvironmentVariable("INCIPIT_EDITA_REGISTRO");
	return QStringLiteral("HKEY_CURRENT_USER\\Software\\Incipit\\") + (teste.isEmpty() ? QStringLiteral("Edita Como Eu") : teste);
}

// o caminho de verdade, como o Windows abre: resolve link simbólico E junção (o canonicalFilePath do Qt não resolve
// junção; no ataque de 30/11 uma junção dentro da pasta de clipes apontando pra fora passava)
static QString CaminhoReal(const QString &p)
{
#ifdef Q_OS_WIN
	HANDLE h = CreateFileW(reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(p).utf16()), 0,
		FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
	if(h == INVALID_HANDLE_VALUE)
		return QString();
	wchar_t buf[4096];
	const DWORD n = GetFinalPathNameByHandleW(h, buf, 4096, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
	CloseHandle(h);
	if(n == 0 || n >= 4096)
		return QString();
	QString r = QString::fromWCharArray(buf, int(n));
	if(r.startsWith(QStringLiteral("\\\\?\\UNC\\")))
		r = QStringLiteral("\\\\") + r.mid(8);
	else if(r.startsWith(QStringLiteral("\\\\?\\")))
		r = r.mid(4);
	return QDir::fromNativeSeparators(r);
#else
	return QFileInfo(p).canonicalFilePath();
#endif
}

static bool DentroDaPasta(const QString &arquivo, const QString &pasta)
{
	// link simbólico, junção ou ".." que aponta pra fora sai da raiz e é recusado
	const QString raiz = CaminhoReal(pasta);
	const QString alvo = CaminhoReal(arquivo);
	return !raiz.isEmpty() && !alvo.isEmpty() && alvo.startsWith(raiz + QLatin1Char('/'), Qt::CaseInsensitive);
}

QVariantMap ClipRecorder::edita() const
{
	QSettings reg(RegistroEdita(), QSettings::NativeFormat);
	const QString entrada = reg.value(QStringLiteral("entrada")).toString();
	int porta = reg.value(QStringLiteral("porta"), 7790).toInt();
	if(porta <= 1024 || porta >= 65536)
		porta = 7790;
	const bool instalado = !entrada.isEmpty() && QFileInfo(entrada).isDir();
	QVariantMap m;
	m[QStringLiteral("instalado")] = instalado;
	m[QStringLiteral("entrada")] = instalado ? entrada : QString();
	m[QStringLiteral("porta")] = porta;
	m[QStringLiteral("url")] = QStringLiteral("http://127.0.0.1:%1/").arg(porta);
	m[QStringLiteral("pendentes")] = QSettings().value(QStringLiteral("edita/pendentes")).toList().size();
	return m;
}

void ClipRecorder::marcarEdita(const QString &path, const QString &estado)
{
	const QFileInfo fi(path);
	QFile js(fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName() + QStringLiteral(".json"));
	QJsonObject o;
	if(js.open(QIODevice::ReadOnly)) { o = QJsonDocument::fromJson(js.readAll()).object(); js.close(); }
	o[QStringLiteral("edita")] = estado;
	o[QStringLiteral("edita_em")] = QDateTime::currentDateTime().toString(Qt::ISODate);
	if(js.open(QIODevice::WriteOnly)) { js.write(QJsonDocument(o).toJson()); js.close(); }
	emit editaMudou(path, estado);
	emit libraryChanged();
}

QString ClipRecorder::entregarProEdita(const QString &path, const QString &pedido, bool automatico, const QString &entrada,
	const QString &molde, const QString &enquadramento)
{
	const QFileInfo fi(path);
	QDir().mkpath(entrada);
	const QString nome = fi.fileName();
	const QString dest = entrada + QLatin1Char('/') + nome;
	// o .json do pedido leva só os campos do contrato (se o .json do clipe ganhar campo novo um dia, não vaza)
	QJsonObject lado;
	QFile js(fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName() + QStringLiteral(".json"));
	if(js.size() < 65536 && js.open(QIODevice::ReadOnly)) { lado = QJsonDocument::fromJson(js.readAll()).object(); js.close(); }
	QJsonObject o;
	for(const char *k : {"jogo", "origem", "forca_db", "segundos", "criado"})
		if(lado.contains(QLatin1String(k)))
			o[QLatin1String(k)] = lado.value(QLatin1String(k));
	o[QStringLiteral("jogo")] = o.value(QStringLiteral("jogo")).toString().left(60);
	o[QStringLiteral("pedido")] = pedido.left(2000);
	o[QStringLiteral("clipe")] = nome;
	o[QStringLiteral("enviado_em")] = QDateTime::currentDateTime().toString(Qt::ISODate);
	o[QStringLiteral("modo")] = automatico ? QStringLiteral("automatico") : QStringLiteral("escolhido");
	// 03/12: os dois campos só vão quando têm valor; sem eles o Edita usa o padrão (pedido antigo roda igual)
	if(MoldeValido(molde))
		o[QStringLiteral("molde")] = molde;
	if(!EnquadramentoValido(enquadramento).isEmpty())
		o[QStringLiteral("enquadramento")] = EnquadramentoValido(enquadramento);
	// o vídeo primeiro e o .json por último: o Edita só lista o pedido quando o vídeo já está inteiro
	const QString baseNome = fi.completeBaseName();
	(void)QtConcurrent::run([this, path, dest, entrada, baseNome, o, pedido]() {
		bool ok = QFileInfo::exists(dest);
		if(!ok)
		{
#ifdef Q_OS_WIN
			// mesmo disco: link, na hora e sem ocupar espaço de novo; outro disco: cópia
			ok = CreateHardLinkW(reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(dest).utf16()),
				reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(path).utf16()), nullptr);
#endif
			if(!ok)
			{
				const QString tmp = dest + QStringLiteral(".parcial");
				QFile::remove(tmp);
				ok = QFile::copy(path, tmp) && QFile::rename(tmp, dest);
				if(!ok)
					QFile::remove(tmp);
			}
		}
		if(ok)
		{
			QFile txt(entrada + QLatin1Char('/') + baseNome + QStringLiteral(".txt"));
			if(txt.open(QIODevice::WriteOnly | QIODevice::Text))
				txt.write((QStringLiteral("Clipe: ") + QFileInfo(dest).fileName() + QStringLiteral("\nPedido: ") + pedido.left(2000) + QStringLiteral("\n")).toUtf8());
			QSaveFile out(entrada + QLatin1Char('/') + baseNome + QStringLiteral(".json"));
			ok = out.open(QIODevice::WriteOnly) && out.write(QJsonDocument(o).toJson()) > 0 && out.commit();
		}
		QMetaObject::invokeMethod(this, [this, path, ok]() { marcarEdita(path, ok ? QStringLiteral("enviado") : QStringLiteral("erro")); }, Qt::QueuedConnection);
	});
	return QStringLiteral("enviado");
}

QString ClipRecorder::moldeDoJogo(const QString &jogo) const
{
	const QString m = QSettings().value(QStringLiteral("edita/moldes")).toMap().value(ChaveJogo(jogo)).toString();
	return MoldeValido(m) ? m : QString();
}

bool ClipRecorder::setMoldeDoJogo(const QString &jogo, const QString &molde)
{
	const QString k = ChaveJogo(jogo);
	if(k.isEmpty() || (!molde.isEmpty() && !MoldeValido(molde)))
		return false;
	QSettings s;
	QVariantMap mapa = s.value(QStringLiteral("edita/moldes")).toMap();
	if(molde.isEmpty())
		mapa.remove(k);          // volta pro padrão do Edita
	else
		mapa[k] = molde;
	s.setValue(QStringLiteral("edita/moldes"), mapa);
	return true;
}

QString ClipRecorder::enquadramentoDoJogo(const QString &jogo) const
{
	return EnquadramentoValido(QSettings().value(QStringLiteral("edita/enquadramentos")).toMap().value(ChaveJogo(jogo)).toString());
}

QVariantList ClipRecorder::moldesDoEdita() const
{
	// o Edita grava no registro dele um JSON [{slug, nome}] (valor "moldes"); sem ele, a lista é vazia e só vale o padrão
	QSettings reg(RegistroEdita(), QSettings::NativeFormat);
	const QByteArray bruto = reg.value(QStringLiteral("moldes")).toString().left(65536).toUtf8();
	QVariantList out;
	for(const QJsonValue &v : QJsonDocument::fromJson(bruto).array())
	{
		const QJsonObject o = v.toObject();
		const QString slug = o.value(QStringLiteral("slug")).toString();
		if(!MoldeValido(slug))
			continue;
		const QString nome = o.value(QStringLiteral("nome")).toString().simplified().left(60);
		out.append(QVariantMap{{QStringLiteral("slug"), slug}, {QStringLiteral("nome"), nome.isEmpty() ? slug : nome}});
		if(out.size() >= 100)
			break;
	}
	return out;
}

QString ClipRecorder::mandarProEdita(const QString &path, const QString &pedido, bool automatico)
{
	return mandarProEditaCom(path, pedido, automatico, QString());
}

QString ClipRecorder::mandarProEditaCom(const QString &path, const QString &pedido, bool automatico, const QString &enquadramentoPedido)
{
	const QFileInfo fi(path);
	// só um .mp4 que mora dentro da pasta de clipes do Play
	if(!fi.exists() || !fi.isFile() || fi.suffix().compare(QStringLiteral("mp4"), Qt::CaseInsensitive) != 0 || !DentroDaPasta(path, clips_dir))
		return QStringLiteral("fora");
	const QString canon = CaminhoReal(path);
	// molde do jogo do clipe; enquadramento escolhido agora (fica guardado pro jogo) ou o último usado no jogo
	const QString jogo = JogoDoClipe(canon);
	const QString molde = moldeDoJogo(jogo);
	QString enquadramento = EnquadramentoValido(enquadramentoPedido);
	if(!enquadramento.isEmpty() && !ChaveJogo(jogo).isEmpty())
	{
		QSettings s;
		QVariantMap mapa = s.value(QStringLiteral("edita/enquadramentos")).toMap();
		mapa[ChaveJogo(jogo)] = enquadramento;
		s.setValue(QStringLiteral("edita/enquadramentos"), mapa);
	}
	else if(enquadramento.isEmpty())
		enquadramento = enquadramentoDoJogo(jogo);
	const QVariantMap e = edita();
	if(e.value(QStringLiteral("instalado")).toBool())
		return entregarProEdita(canon, pedido, automatico, e.value(QStringLiteral("entrada")).toString(), molde, enquadramento);
	QSettings s;
	QVariantList fila = s.value(QStringLiteral("edita/pendentes")).toList();
	bool ja = false;
	for(const QVariant &v : fila)
		if(v.toMap().value(QStringLiteral("caminho")).toString().compare(canon, Qt::CaseInsensitive) == 0)
			ja = true;
	if(!ja)
	{
		fila.append(QVariantMap{{QStringLiteral("caminho"), canon}, {QStringLiteral("pedido"), pedido.left(2000)},
			{QStringLiteral("automatico"), automatico}, {QStringLiteral("molde"), molde}, {QStringLiteral("enquadramento"), enquadramento}});
		while(fila.size() > 200)
			fila.removeFirst();
		s.setValue(QStringLiteral("edita/pendentes"), fila);
	}
	marcarEdita(canon, QStringLiteral("guardado"));
	return QStringLiteral("guardado");
}

int ClipRecorder::entregarPendentes()
{
	QSettings s;
	const QVariantList fila = s.value(QStringLiteral("edita/pendentes")).toList();
	if(fila.isEmpty())
		return 0;
	const QVariantMap e = edita();
	if(!e.value(QStringLiteral("instalado")).toBool())
		return 0;
	s.remove(QStringLiteral("edita/pendentes"));
	int n = 0;
	for(const QVariant &v : fila)
	{
		const QVariantMap m = v.toMap();
		const QString p = m.value(QStringLiteral("caminho")).toString();
		// o clipe pode ter ido pra Lixeira ou a pasta de clipes ter mudado: confere de novo
		if(QFileInfo(p).isFile() && DentroDaPasta(p, clips_dir))
		{
			// fila guardada antes de 03/12 não tem molde nem enquadramento: vai sem eles, como ia
			const QString mo = m.value(QStringLiteral("molde")).toString();
			entregarProEdita(CaminhoReal(p), m.value(QStringLiteral("pedido")).toString(),
				m.value(QStringLiteral("automatico")).toBool(), e.value(QStringLiteral("entrada")).toString(),
				MoldeValido(mo) ? mo : QString(), EnquadramentoValido(m.value(QStringLiteral("enquadramento")).toString()));
			n++;
		}
	}
	return n;
}

static bool ProcessoVivo(uint pid)
{
#ifdef Q_OS_WIN
	if(!pid)
		return false;
	HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
	if(!h)
		return false;
	DWORD code = 0;
	const bool rodando = GetExitCodeProcess(h, &code) && code == STILL_ACTIVE;
	CloseHandle(h);
	return rodando;
#else
	Q_UNUSED(pid);
	return false;
#endif
}

bool ClipRecorder::abrirEdita()
{
	const QVariantMap e = edita();
	if(!e.value(QStringLiteral("instalado")).toBool())
		return false;
	const QUrl url(e.value(QStringLiteral("url")).toString());
	QSettings reg(RegistroEdita(), QSettings::NativeFormat);
	// fechado: sobe o servidor dele, escondido. Só roda python(w).exe com um servidor.py (o que o Edita registrou)
	const QString py = reg.value(QStringLiteral("python")).toString();
	const QString script = reg.value(QStringLiteral("script")).toString();
	const QString nomePy = QFileInfo(py).fileName().toLower();
	if(!ProcessoVivo(reg.value(QStringLiteral("pid")).toUInt())
		&& (nomePy == QStringLiteral("python.exe") || nomePy == QStringLiteral("pythonw.exe")) && QFileInfo(py).isFile()
		&& QFileInfo(script).fileName() == QStringLiteral("servidor.py") && QFileInfo(script).isFile())
	{
		const QString pyw = QFileInfo(py).absolutePath() + QStringLiteral("/pythonw.exe");
		QProcess::startDetached(QFileInfo(pyw).isFile() ? pyw : py, {script, QStringLiteral("--sem-navegador")}, QFileInfo(script).absolutePath());
		QTimer::singleShot(2500, this, [url]() { QDesktopServices::openUrl(url); });
		return true;
	}
	return QDesktopServices::openUrl(url);
}

// ---------------------------------------------------------------- OBS (obs-websocket 5)

void ClipRecorder::setObs(bool enabled, int port, const QString &password)
{
	obs_enabled = enabled;
	obs_port = port > 0 ? port : 4455;
	obs_password = password;
	QSettings s;
	if(password.isEmpty())
		s.remove(QStringLiteral("clipes/obsSenhaCofre"));
	else
		s.setValue(QStringLiteral("clipes/obsSenhaCofre"), IncipitCofre::Proteger(password));
}

QString ClipRecorder::obsPassword() const
{
	QSettings s;
	return IncipitCofre::Abrir(s.value(QStringLiteral("clipes/obsSenhaCofre")).toString());
}

static void ObsRequest(ClipRecorder *self, int port, const QString &password, const QString &request,
	std::function<void(bool, const QString &)> done)
{
	auto *ws = new QWebSocket(QString(), QWebSocketProtocol::VersionLatest, self);
	auto terminou = std::make_shared<bool>(false);
	auto fim = [ws, terminou, done](bool ok, const QString &txt) {
		if(*terminou)
			return;
		*terminou = true;
		done(ok, txt);
		ws->close();
		ws->deleteLater();
	};
	QObject::connect(ws, &QWebSocket::textMessageReceived, ws, [ws, password, request, fim](const QString &txt) {
		const QJsonObject m = QJsonDocument::fromJson(txt.toUtf8()).object();
		const int op = m.value(QStringLiteral("op")).toInt();
		const QJsonObject d = m.value(QStringLiteral("d")).toObject();
		if(op == 0)
		{
			QJsonObject id{{QStringLiteral("rpcVersion"), 1}};
			const QJsonObject auth = d.value(QStringLiteral("authentication")).toObject();
			if(!auth.isEmpty())
			{
				const QByteArray secret = QCryptographicHash::hash((password + auth.value(QStringLiteral("salt")).toString()).toUtf8(), QCryptographicHash::Sha256).toBase64();
				const QByteArray resp = QCryptographicHash::hash(secret + auth.value(QStringLiteral("challenge")).toString().toUtf8(), QCryptographicHash::Sha256).toBase64();
				id[QStringLiteral("authentication")] = QString::fromLatin1(resp);
			}
			ws->sendTextMessage(QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("op"), 1}, {QStringLiteral("d"), id}}).toJson(QJsonDocument::Compact)));
		}
		else if(op == 2)
		{
			const QJsonObject req{{QStringLiteral("requestType"), request}, {QStringLiteral("requestId"), QStringLiteral("incipit-play")}};
			ws->sendTextMessage(QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("op"), 6}, {QStringLiteral("d"), req}}).toJson(QJsonDocument::Compact)));
		}
		else if(op == 7)
		{
			const QJsonObject st = d.value(QStringLiteral("requestStatus")).toObject();
			const bool ok = st.value(QStringLiteral("result")).toBool();
			const QJsonObject resp = d.value(QStringLiteral("responseData")).toObject();
			QString texto;
			if(request == QLatin1String("GetReplayBufferStatus"))
				texto = !ok ? QStringLiteral("O OBS respondeu, mas o Replay Buffer não está configurado.")
					: resp.value(QStringLiteral("outputActive")).toBool() ? QStringLiteral("OBS conectado e Replay Buffer ligado.")
					: QStringLiteral("OBS conectado, mas o Replay Buffer está desligado (ligue em Controles > Iniciar Replay Buffer).");
			else
				texto = ok ? QStringLiteral("O OBS salvou o Replay Buffer.") : QStringLiteral("O OBS não salvou: o Replay Buffer está desligado?");
			fim(ok && (request != QLatin1String("GetReplayBufferStatus") || resp.value(QStringLiteral("outputActive")).toBool()), texto);
		}
	});
	QObject::connect(ws, &QWebSocket::disconnected, ws, [fim]() {
		fim(false, QStringLiteral("O OBS fechou a conexão. Confira a senha em Ferramentas > Configurações do servidor WebSocket."));
	});
	QObject::connect(ws, &QWebSocket::errorOccurred, ws, [fim](QAbstractSocket::SocketError) {
		fim(false, QStringLiteral("O OBS não respondeu. Ele está aberto, com o servidor WebSocket ligado?"));
	});
	QTimer::singleShot(4000, ws, [fim]() { fim(false, QStringLiteral("O OBS não respondeu a tempo.")); });
	ws->open(QUrl(QStringLiteral("ws://127.0.0.1:%1").arg(port)));
}

void ClipRecorder::obsSave()
{
	ObsRequest(this, obs_port, obs_password, QStringLiteral("SaveReplayBuffer"), [this](bool ok, const QString &t) { emit obsStatus(t, ok); });
}

void ClipRecorder::testObs()
{
	ObsRequest(this, obs_port, obs_password, QStringLiteral("GetReplayBufferStatus"), [this](bool ok, const QString &t) { emit obsStatus(t, ok); });
}
