"""Sugestão de momentos no fim da sessão (03/12). Só ACHA: marca de 5 a 10 trechos com o motivo e a pessoa escolhe.

Nada aqui corta, manda ou apaga sozinho. O Play chama "clipador momentos" quando a transmissão acaba (só com a chave
"Sugerir momentos" ligada, que nasce desligada) e "clipador recortar" pra cada trecho que a pessoa marcou.

  clipador momentos --sessao <pasta com parte-0001.mp4...> [--max 10] [--sem-fala]
  clipador momentos --sessao <um vídeo>                    (teste com uma gravação qualquer)
  clipador recortar --sessao <pasta ou vídeo> --inicio 812.4 --fim 840.0 --saida <clipe.mp4>

A conta vem do achar_momentos.py das lives (EDICAO/ferramentas/live), enxugada pro que um clipe de jogo tem: só o
som. Por janela de 5 s, três sinais, cada um em "quanto saiu do seu normal nesta sessão" (0 a 8):
  pico de voz       o volume da voz bem acima do normal da sessão (grito, comemoração, susto)
  risada            voz alta em rajadas curtas e regulares, sem virar palavra (com o modelo de fala no PC, conferida
                    pelo Whisper: voz que ele não transformou em palavra)
  silêncio quebrado um trecho quieto (6 s ou mais sem voz) que termina de repente em voz alta
A voz é o Silero VAD que já vem no faster-whisper do pacote; o volume, RMS a cada 20 ms.

Borda de cada trecho: começa no fim do último silêncio de 1,2 s antes do pico (entre 25 e 5 s antes; sem ele, 15 s
antes) e termina quando a voz depois do pico acaba, com 1,5 s de respiro. Entre 8 e 45 s.

Saída: <sessão>/momentos.json e uma linha {"tipo": "pronto", "trechos": [...]} pro Play, com miniatura do pico em
<sessão>/momento-NN.jpg.
"""
import json
import re
import subprocess
from pathlib import Path

import numpy as np

from .base import Falha, SEM_JANELA, avisar, ffmpeg_exe

SR = 16000
PASSO = 0.02                 # volume a cada 20 ms
QUADRO = 0.1                 # sinais finos a cada 100 ms
JANELA = 5.0                 # janela de pontuação
DISTANCIA_MIN = 40.0         # dois trechos sugeridos ficam pelo menos isto longe um do outro
PISO_NOTA = 2.0              # janela abaixo disto não vira sugestão (a sessão parada não inventa momento)
PARTE = re.compile(r"^parte-\d{4}\.mp4$")
VIDEO = (".mp4", ".mkv", ".mov", ".ts", ".webm", ".flv")


# ------------------------------------------------------------------ entrada
def partes(alvo):
    """As partes da sessão em ordem (pasta do Play) ou o vídeo sozinho (teste)."""
    p = Path(alvo)
    if p.is_dir():
        ps = sorted(f for f in p.iterdir() if f.is_file() and not f.is_symlink() and PARTE.match(f.name))
        if not ps:
            raise Falha("A gravação da sessão está vazia.", str(p))
        return ps
    if p.is_file() and p.suffix.lower() in VIDEO:
        return [p]
    raise Falha("Não achei a gravação da sessão.", str(p))


def _audio(arquivo):
    """PCM mono 16 kHz do arquivo inteiro (float32). Uma parte tem ~1 min; o vídeo de teste pode ser longo."""
    cmd = [ffmpeg_exe(), "-hide_banner", "-nostdin", "-loglevel", "error", "-protocol_whitelist", "file,pipe",
           "-i", str(arquivo), "-vn", "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"]
    p = subprocess.run(cmd, capture_output=True, creationflags=SEM_JANELA)
    if p.returncode != 0 and not p.stdout:
        raise Falha("Não deu pra ler o som da sessão.", p.stderr.decode("utf-8", "replace")[-400:])
    return np.frombuffer(p.stdout, dtype=np.int16).astype(np.float32) / 32768.0


def _vad():
    try:
        from faster_whisper.vad import get_vad_model
        return get_vad_model()
    except Exception:
        return None


def _voz(modelo, x):
    """Probabilidade de voz a cada 32 ms (Silero), em blocos de 60 s pra não pesar."""
    if modelo is None:
        return None
    out = []
    bloco = 512 * 1875                    # 60 s
    for i in range(0, len(x), bloco):
        b = x[i:i + bloco]
        b = np.pad(b, (0, (-len(b)) % 512))
        out.append(np.asarray(modelo(b)).reshape(-1))
    return np.concatenate(out) if out else np.zeros(0)


def ler_sessao(alvo, progresso=lambda f: None, cancelado=lambda: False):
    """dB a cada 20 ms, voz (0 a 1) a cada 100 ms e o mapa [(arquivo, começo global, duração)]."""
    ps = partes(alvo)
    vad = _vad()
    dbs, vozes, mapa, t = [], [], [], 0.0
    n = int(SR * PASSO)
    for k, arq in enumerate(ps):
        if cancelado():
            raise Falha("Cancelado.")
        x = _audio(arq)
        dur = len(x) / SR
        mapa.append((arq, t, dur))
        m = len(x) // n
        if m:
            r = x[:m * n].reshape(m, n)
            dbs.append(20 * np.log10(np.sqrt((r ** 2).mean(axis=1)) + 1e-6))
        v = _voz(vad, x)
        q = int(dur / QUADRO)
        if v is not None and len(v):
            grade = np.arange(q) * QUADRO
            vozes.append(np.interp(grade, np.arange(len(v)) * 512 / SR, v))
        else:
            # sem o VAD: voz = volume acima do piso da parte (pior, mas não para)
            d = dbs[-1] if m else np.full(1, -90.0)
            dq = d[:q * 5].reshape(-1, 5).mean(axis=1) if len(d) >= 5 else np.zeros(q)
            vozes.append(np.clip((dq - np.percentile(dq, 30)) / 15, 0, 1)[:q])
        t += dur
        progresso((k + 1) / len(ps))
    db = np.concatenate(dbs) if dbs else np.full(1, -90.0)
    voz = np.concatenate(vozes) if vozes else np.zeros(1)
    return db, voz, mapa, t


# ------------------------------------------------------------------ sinais
def _z(v, piso):
    v = np.asarray(v, dtype=float)
    med = np.median(v)
    mad = max(np.median(np.abs(v - med)) * 1.4826, piso)
    return np.clip((v - med) / mad, 0, 8)


def _db_quadro(db):
    """dB de 20 ms em quadros de 100 ms (o mais alto de cada quadro)."""
    k = int(round(QUADRO / PASSO))
    m = len(db) // k
    return db[:m * k].reshape(m, k).max(axis=1) if m else np.full(1, -90.0)


def _risada_fina(db, voz):
    """0 a 1 por quadro de 100 ms: voz alta em rajadas de 3,5 a 7 por segundo, bem marcadas (ha-ha-ha).
    Fala comum também pulsa nessa faixa, mas com vale raso; risada tem o vale fundo e o ritmo regular."""
    k = int(round(QUADRO / PASSO))
    nq = min(len(voz), len(db) // k)
    out = np.zeros(nq)
    lin = 10 ** (db / 20)
    win = int(2.0 / PASSO)               # 2 s de envelope
    freqs = np.fft.rfftfreq(win, PASSO)
    banda = (freqs >= 3.5) & (freqs <= 7.0)
    resto = (freqs >= 0.5) & (freqs <= 12.0)
    alto = np.percentile(db, 70)
    for q in range(0, nq - 20, 5):       # a cada 0,5 s, olhando 2 s pra frente
        a = q * k
        e = lin[a:a + win]
        if len(e) < win or voz[q:q + 20].mean() < 0.5 or np.percentile(db[a:a + win], 80) < alto:
            continue
        ec = e - e.mean()
        espec = np.abs(np.fft.rfft(ec * np.hanning(win))) ** 2
        frac = espec[banda].sum() / (espec[resto].sum() + 1e-12)
        pico = espec[banda].max() / (espec[banda].mean() + 1e-12)
        fundo = np.percentile(db[a:a + win], 90) - np.percentile(db[a:a + win], 25)     # vale entre as rajadas
        s = np.clip((frac - 0.45) / 0.3, 0, 1) * np.clip((pico - 2.0) / 3.0, 0, 1) * np.clip((fundo - 12) / 10, 0, 1)
        out[q:q + 20] = np.maximum(out[q:q + 20], s)
    return out


def _silencios(voz, db_q, minimo):
    """[(começo, fim)] em segundos sem voz por pelo menos `minimo` s."""
    m = min(len(voz), len(db_q))
    ocupado = voz[:m] > 0.5
    out, i = [], 0
    while i < m:
        if ocupado[i]:
            i += 1
            continue
        j = i
        while j < m and not ocupado[j]:
            j += 1
        if (j - i) * QUADRO >= minimo:
            out.append((i * QUADRO, j * QUADRO))
        i = j
    return out


def sinais(db, voz):
    db_q = _db_quadro(db)
    m = min(len(db_q), len(voz))
    db_q, voz = db_q[:m], voz[:m]
    por = int(JANELA / QUADRO)
    n = max(1, m // por)
    # pico de voz: o p95 do volume com voz em cada janela, contra o normal das janelas com voz da sessão
    alto = np.full(n, np.nan)
    for i in range(n):
        sel = db_q[i * por:(i + 1) * por][voz[i * por:(i + 1) * por] > 0.5]
        if len(sel) >= 3:
            alto[i] = np.percentile(sel, 95)
    com_voz = alto[~np.isnan(alto)]
    s = {}
    # quanto a voz passou do normal dela nesta sessão, em dB (mediana das janelas com voz): +5 dB é conversa
    # animada, a partir daí cada 1,2 dB vale um ponto (+13 dB = 6,7). Medido na live de 28/10: o z pela
    # dispersão achatava tudo em 2, porque a voz dele varia muito
    acima_db = np.where(np.isnan(alto), 0.0, alto - (np.median(com_voz) if len(com_voz) else 0.0))
    s["pico"] = np.clip((acima_db - 5.0) / 1.2, 0, 8) if len(com_voz) >= 3 else np.zeros(n)
    # risada
    ris = _risada_fina(db, voz)
    s["risada"] = np.array([min(8.0, ris[i * por:(i + 1) * por].sum() / 10 * 2.5) for i in range(n)])
    # silêncio quebrado: 6 s ou mais quieto e, logo no fim, voz alta
    qb = np.zeros(n)
    quieto = np.zeros(n)
    base = np.median(com_voz) if len(com_voz) else np.percentile(db_q, 60)
    for a, b in _silencios(voz, db_q, 6.0):
        k0 = int(b / QUADRO)
        depois = db_q[k0:k0 + 20][voz[k0:k0 + 20] > 0.5]
        if len(depois) < 3:
            continue
        exc = np.percentile(depois, 90) - base
        if exc < 6:                       # voltar a falar no tom normal não é momento: tem que voltar alto
            continue
        i = min(n - 1, int(b // JANELA))
        # quanto mais quieto antes, mais conta, mas o quieto longo sozinho não ganha de grito nem de risada
        val = min(8.0, min(b - a, 20.0) / 5 + (exc - 6) / 1.5)
        if val > qb[i]:
            qb[i], quieto[i] = val, b - a
    s["silencio"] = qb
    nota = s["pico"] + 1.5 * s["risada"] + 1.2 * s["silencio"]
    return s, nota, n, db_q, voz, ris, acima_db, quieto


# ------------------------------------------------------------------ bordas e escolha
def _borda(tp, voz, db_q, dur):
    sils = _silencios(voz, db_q, 1.2)
    ant = [b for a, b in sils if tp - 25 <= b <= tp - 5]
    ini = (max(ant) - 0.3) if ant else tp - 15
    # fim: a voz depois do pico vai até um buraco de 0,8 s (no máximo 12 s depois do pico)
    k = int(tp / QUADRO)
    fim_k, buraco = k, 0
    for j in range(k, min(len(voz), k + 120)):
        if voz[j] > 0.5:
            fim_k, buraco = j, 0
        else:
            buraco += 1
            if buraco >= 8:
                break
    fim = max(tp + 4, fim_k * QUADRO + 1.5)
    ini = max(0.0, ini)
    fim = min(dur, fim)
    if fim - ini < 8:
        ini = max(0.0, fim - 8)
    if fim - ini > 45:
        ini = fim - 45
    return round(ini, 2), round(fim, 2)


def _hora(s):
    s = int(round(s))
    return f"{s // 3600}:{s % 3600 // 60:02d}:{s % 60:02d}" if s >= 3600 else f"{s // 60}:{s % 60:02d}"


def _motivo(sin, i, acima_db, quieto, ris_s):
    itens = []
    if sin["risada"][i] >= 1.5:
        itens.append(("risada", sin["risada"][i] * 1.5, f"risada ({ris_s:.0f} s)" if ris_s >= 1 else "risada"))
    if sin["silencio"][i] >= 1.5:
        itens.append(("silencio", sin["silencio"][i] * 1.2, f"silêncio quebrado ({quieto:.0f} s quieto e depois voz alta)"))
    if sin["pico"][i] >= 1.5:
        itens.append(("pico", sin["pico"][i], f"pico de voz ({acima_db:+.0f} dB acima do seu normal)"))
    itens.sort(key=lambda x: -x[1])
    return itens


def _modelo_de_fala():
    """A pasta de um modelo de fala que já está no PC (o da edição). Não baixa nada: sem ele, a risada fica só
    pelo ritmo do som."""
    try:
        from . import fala
        for nome in ("small", "medium", "base", "large-v3"):
            pasta = fala.pasta_modelos() / f"whisper-{nome}"
            if (pasta / "conferido.txt").is_file() and (pasta / "model.bin").is_file():
                return pasta
    except Exception:
        pass
    return None


def _trecho_audio(mapa, ini, seg):
    arq, off = _onde(mapa, ini)
    cmd = [ffmpeg_exe(), "-hide_banner", "-nostdin", "-loglevel", "error", "-protocol_whitelist", "file,pipe",
           "-ss", f"{off:.2f}", "-t", f"{seg:.2f}", "-i", str(arq), "-vn", "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"]
    p = subprocess.run(cmd, capture_output=True, creationflags=SEM_JANELA)
    return np.frombuffer(p.stdout, dtype=np.int16).astype(np.float32) / 32768.0


def conferir_com_fala(sin, nota, n, db_q, voz_q, mapa, pasta_modelo, cancelado, quantas=24):
    """Nas janelas mais fortes, o modelo de fala diz o que virou palavra. Voz alta que NÃO virou palavra é risada,
    grito sem palavra, "aaah" (a mesma conta do achar_momentos.py). Também guarda a fala do trecho."""
    from .fala import _sem_dependencias_extras
    _sem_dependencias_extras()             # o pacote não traz o av: stub antes de importar o leitor de fala
    from faster_whisper import WhisperModel
    modelo = WhisperModel(str(pasta_modelo), device="cpu", compute_type="int8", cpu_threads=2)
    candidatas = np.argsort(-(nota + sin["pico"]))[:quantas]
    falas = {}
    base = np.median(db_q[voz_q[:len(db_q)] > 0.5]) if (voz_q > 0.5).any() else np.median(db_q)
    for i in candidatas:
        if cancelado():
            raise Falha("Cancelado.")
        ini = max(0.0, i * JANELA - 1.0)
        x = _trecho_audio(mapa, ini, JANELA + 2.0)
        if len(x) < SR:
            continue
        segs, _ = modelo.transcribe(x, language="pt", word_timestamps=True, vad_filter=False, beam_size=1,
                                    condition_on_previous_text=False, no_speech_threshold=0.6)
        ws = [w for sg in segs for w in (sg.words or []) if w.word.strip()]
        a = int(ini / QUADRO)
        m = min(len(x) // int(SR * QUADRO), len(voz_q) - a, len(db_q) - a)
        if m <= 0:
            continue
        tem = np.zeros(m, bool)
        for w in ws:
            tem[max(0, int((w.start - 0.15) / QUADRO)):int((w.end + 0.15) / QUADRO) + 1] = True
        sem_palavra = (voz_q[a:a + m] > 0.5) & ~tem & (db_q[a:a + m] > base + 3)
        seg_risada = float(sem_palavra.sum()) * QUADRO
        sin["risada"][i] = max(sin["risada"][i], min(8.0, seg_risada * 2.5))
        falas[int(i)] = " ".join(w.word.strip() for w in ws)[:160]
    nota[:] = sin["pico"] + 1.5 * sin["risada"] + 1.2 * sin["silencio"]
    return falas


def escolher(alvo, maximo=10, minimo=5, progresso=lambda f: None, cancelado=lambda: False, com_fala=True):
    db, voz, mapa, dur = ler_sessao(alvo, progresso, cancelado)
    sin, nota, n, db_q, voz_q, ris, acima_db, quieto = sinais(db, voz)
    falas = {}
    pm = _modelo_de_fala() if com_fala else None
    if pm is not None:
        falas = conferir_com_fala(sin, nota, n, db_q, voz_q, mapa, pm, cancelado)
    ordem = np.argsort(-nota)
    escolhidos = []
    for i in ordem:
        if nota[i] < PISO_NOTA or len(escolhidos) >= maximo:
            break
        a = int(i * JANELA / QUADRO)
        b = min(len(db_q), int((i + 1) * JANELA / QUADRO))
        if b <= a:
            continue
        tp = (a + int(np.argmax(db_q[a:b] + 30 * (voz_q[a:b] > 0.5)))) * QUADRO
        if any(abs(tp - e["pico"]) < DISTANCIA_MIN for e in escolhidos):
            continue
        motivos = _motivo(sin, i, float(acima_db[i]), float(quieto[i]), float(sin["risada"][i] / 2.5))
        if not motivos:
            continue
        ini, fim = _borda(tp, voz_q, db_q, dur)
        escolhidos.append({
            "pico": round(tp, 2), "inicio": ini, "fim": fim, "segundos": round(fim - ini, 1),
            "nota": round(float(nota[i]), 2), "motivo": motivos[0][2], "tipo": motivos[0][0],
            "sinais": {k: round(float(sin[k][i]), 2) for k in sin},
            "outros": [m[2] for m in motivos[1:]], "hora": _hora(tp), "fala": falas.get(int(i), ""),
        })
    escolhidos.sort(key=lambda e: e["pico"])
    for k, e in enumerate(escolhidos, 1):
        e["n"] = k
    aviso = None
    if len(escolhidos) < minimo:
        aviso = (f"A sessão teve {len(escolhidos)} momento(s) fora do normal; não inventei os outros."
                 if escolhidos else "A sessão não teve nenhum momento fora do normal.")
    return escolhidos, mapa, dur, aviso, pm is not None


def _onde(mapa, t):
    for arq, ini, d in mapa:
        if ini <= t < ini + d:
            return arq, t - ini
    arq, ini, d = mapa[-1]
    return arq, max(0.0, min(d - 0.1, t - ini))


def miniatura(mapa, t, saida):
    arq, off = _onde(mapa, t)
    cmd = [ffmpeg_exe(), "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-protocol_whitelist", "file,pipe",
           "-ss", f"{off:.2f}", "-i", str(arq), "-frames:v", "1", "-vf", "scale=480:-2", "-q:v", "4", str(saida)]
    subprocess.run(cmd, capture_output=True, creationflags=SEM_JANELA)
    return Path(saida).exists()


def rodar_momentos(a, cancelado):
    alvo = Path(a.sessao)
    pasta = alvo if alvo.is_dir() else alvo.with_name(alvo.stem + ".momentos")
    pasta.mkdir(exist_ok=True)
    avisar("etapa", etapa="ouvir", texto="Ouvindo a sessão", pct=0)
    trechos, mapa, dur, aviso, conferiu = escolher(alvo, maximo=a.max, com_fala=not a.sem_fala, progresso=lambda f: avisar(
        "etapa", etapa="ouvir", texto="Ouvindo a sessão", pct=round(90 * f, 1)), cancelado=cancelado)
    for e in trechos:
        jpg = pasta / f"momento-{e['n']:02d}.jpg"
        e["miniatura"] = str(jpg) if miniatura(mapa, e["pico"], jpg) else ""
    out = {"sessao": str(alvo), "segundos": round(dur, 1), "trechos": trechos, "aviso": aviso, "risada_pela_fala": conferiu,
           "partes": [{"arquivo": p.name, "comeco": round(i, 3), "segundos": round(d, 3)} for p, i, d in mapa]}
    (pasta / "momentos.json").write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding="utf-8")
    avisar("pronto", arquivo=str(pasta / "momentos.json"), trechos=trechos, aviso=aviso, segundos=out["segundos"])


def rodar_recortar(a, cancelado):
    """Copia o trecho escolhido sem recodificar (começa no quadro-chave anterior ao início, uns segundos antes)."""
    ps = partes(a.sessao)
    mapa, t = [], 0.0
    info = json.loads((Path(a.sessao) / "momentos.json").read_text(encoding="utf-8")) if Path(a.sessao).is_dir() and (Path(a.sessao) / "momentos.json").exists() else None
    if info and len(info.get("partes", [])) == len(ps):
        mapa = [(p, float(x["comeco"]), float(x["segundos"])) for p, x in zip(ps, info["partes"])]
    else:
        for p in ps:
            d = len(_audio(p)) / SR
            mapa.append((p, t, d))
            t += d
    ini, fim = float(a.inicio), float(a.fim)
    if not (0 <= ini < fim) or fim - ini > 300:
        raise Falha("Trecho inválido.", f"{ini} a {fim}")
    usados = [(p, max(0.0, ini - c), min(d, fim - c)) for p, c, d in mapa if c < fim and c + d > ini]
    if not usados:
        raise Falha("Esse trecho não está na gravação.")
    saida = Path(a.saida)
    saida.parent.mkdir(parents=True, exist_ok=True)
    lista = saida.with_suffix(".lista.txt")
    linhas = ["ffconcat version 1.0"]
    for p, i0, i1 in usados:
        nome = str(p.resolve()).replace("\\", "/").replace("'", "'\\''")
        linhas += [f"file '{nome}'", f"inpoint {i0:.3f}", f"outpoint {i1:.3f}"]
    lista.write_text("\n".join(linhas) + "\n", encoding="utf-8")
    cmd = [ffmpeg_exe(), "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-protocol_whitelist", "file",
           "-f", "concat", "-safe", "0", "-i", str(lista), "-c", "copy", "-movflags", "+faststart", str(saida)]
    p = subprocess.run(cmd, capture_output=True, creationflags=SEM_JANELA)
    lista.unlink(missing_ok=True)
    if p.returncode != 0 or not saida.exists():
        raise Falha("O trecho não salvou.", p.stderr.decode("utf-8", "replace")[-400:])
    avisar("pronto", arquivo=str(saida), segundos=round(fim - ini, 1))
