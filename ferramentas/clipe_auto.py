"""Clipe automatico do Incipit Play: detector de momento pelo audio.

Versao de referencia em Python da logica que vai pro app em C++. Tudo aqui e
simples e deterministico de proposito: quadros fixos de 100 ms, percentil por
ordenacao e uma maquina de estados pequena, pra a versao C++ bater numero a
numero com esta.

Uso:
    python clipe_auto.py arquivo.mp4 [--mic outro.wav] [--limiar 9] ...
Imprime os eventos em JSON: [{"pico_s", "fim_s", "inicio_s", "score_pico", "gatilho_s"}].
"""
import argparse
import json
import math
import subprocess
import sys

import numpy as np

# Parametros padrao (os nomes batem com a especificacao do app)
PADRAO = {
    "quadro_s": 0.1,       # tamanho do quadro
    "limiar": 9.0,         # dB acima da base pra disparar
    "percentil": 50.0,     # percentil da base
    "base_s": 60.0,        # janela da base
    "base_min_s": 10.0,    # historico minimo pra ter base
    "curto_s": 1.0,        # janela do nivel curto
    "aquecimento_s": 20.0, # nada dispara antes disso
    "intervalo_s": 45.0,   # tempo minimo entre gatilhos
    "peso_mic": 1.0,       # peso do microfone no score
    "queda_db": 3.0,       # segue o pico ate o score cair abaixo de limiar - queda_db
    "pico_max_s": 8.0,     # ou ate passar esse tempo desde o gatilho
    "depois_s": 6.0,       # o clipe termina em pico + depois_s
    "duracao_s": 30.0,     # tamanho do clipe pra tras
    "piso_base_db": None,  # se der numero, a base nunca fica abaixo disso (silencio digital)
    "teto_hora": None,     # se der numero, no maximo isso de gatilhos na ultima hora
}


def _mono_float(pcm):
    """Converte pra mono float em [-1, 1]."""
    x = np.asarray(pcm)
    if x.dtype == np.int16:
        x = x.astype(np.float64) / 32768.0
    elif x.dtype == np.int32:
        x = x.astype(np.float64) / 2147483648.0
    else:
        x = x.astype(np.float64)
    if x.ndim == 2:
        x = x.mean(axis=1)
    return x


def potencia_quadros(pcm, sr, quadro_s=0.1):
    """Media dos quadrados por quadro (quadro incompleto do fim e descartado)."""
    x = _mono_float(pcm)
    n = int(round(sr * quadro_s))
    q = len(x) // n
    if q == 0:
        return np.zeros(0)
    x = x[: q * n].reshape(q, n)
    return (x * x).mean(axis=1)


def excesso(pot, p):
    """exc(t) = max(0, curto(t) - base(t)) por quadro; None onde ainda nao ha base."""
    nq = len(pot)
    db = 10.0 * np.log10(pot + 1e-10)
    nb = int(round(p["base_s"] / p["quadro_s"]))
    nmin = int(round(p["base_min_s"] / p["quadro_s"]))
    nc = max(1, int(round(p["curto_s"] / p["quadro_s"])))
    # soma acumulada pra media das potencias do curto
    acum = np.concatenate(([0.0], np.cumsum(pot)))
    exc = np.full(nq, np.nan)
    for i in range(nq):
        n_hist = i + 1
        if n_hist < nmin:
            continue
        a = max(0, i + 1 - nb)
        janela = np.sort(db[a : i + 1])
        # percentil por posicao: indice = floor(P/100 * (n-1))
        k = int(math.floor(p["percentil"] / 100.0 * (len(janela) - 1)))
        base = janela[k]
        if p.get("piso_base_db") is not None:
            base = max(base, p["piso_base_db"])
        c0 = max(0, i + 1 - nc)
        curto = 10.0 * math.log10((acum[i + 1] - acum[c0]) / (i + 1 - c0) + 1e-10)
        exc[i] = max(0.0, curto - base)
    return exc


def score_quadros(pcm_jogo, sr, pcm_mic=None, **params):
    """Score por quadro: max(exc_jogo, peso_mic * exc_mic). NaN = sem base ainda."""
    p = dict(PADRAO)
    p.update(params)
    pot_j = potencia_quadros(pcm_jogo, sr, p["quadro_s"])
    s = excesso(pot_j, p)
    if pcm_mic is not None:
        pot_m = potencia_quadros(pcm_mic, sr, p["quadro_s"])
        n = min(len(pot_j), len(pot_m))
        s_m = excesso(pot_m[:n], p)
        s = np.fmax(s[:n], p["peso_mic"] * s_m)
    return s, p


def eventos_de_score(score, p, duracao_total_s=None):
    """Maquina de estados: gatilho, segue o pico, fecha o clipe."""
    q = p["quadro_s"]
    nq = len(score)
    if duracao_total_s is None:
        duracao_total_s = nq * q
    eventos = []
    ultimo_gatilho = -1e18
    i = 0
    while i < nq:
        t = (i + 1) * q  # fim do quadro i
        s = score[i]
        pronto = (t >= p["aquecimento_s"]) and (t - ultimo_gatilho >= p["intervalo_s"])
        if pronto and p.get("teto_hora") is not None:
            na_hora = sum(1 for e in eventos if t - e["gatilho_s"] < 3600.0)
            pronto = na_hora < p["teto_hora"]
        if pronto and not math.isnan(s) and s >= p["limiar"]:
            gatilho = t
            pico_i, pico_s = i, s
            j = i + 1
            # segue o pico ate cair abaixo de limiar - queda ou passar pico_max_s
            while j < nq and (j - i) * q <= p["pico_max_s"]:
                sj = score[j]
                if math.isnan(sj) or sj < p["limiar"] - p["queda_db"]:
                    break
                if sj > pico_s:
                    pico_i, pico_s = j, sj
                j += 1
            pico_t = (pico_i + 1) * q
            fim = min(pico_t + p["depois_s"], duracao_total_s)
            inicio = max(0.0, fim - p["duracao_s"])
            eventos.append({
                "pico_s": round(pico_t, 3),
                "fim_s": round(fim, 3),
                "inicio_s": round(inicio, 3),
                "score_pico": round(float(pico_s), 2),
                "gatilho_s": round(gatilho, 3),
            })
            ultimo_gatilho = gatilho
            i = j
            continue
        i += 1
    return eventos


def detectar(pcm_jogo, sr, pcm_mic=None, **params):
    """Devolve a lista de eventos (pico_s, fim_s, inicio_s, score_pico, gatilho_s)."""
    score, p = score_quadros(pcm_jogo, sr, pcm_mic, **params)
    total = len(_mono_float(pcm_jogo)) / float(sr)
    return eventos_de_score(score, p, total)


def ler_audio(caminho, sr=16000, faixa=None):
    """Le qualquer arquivo que o ffmpeg abre e devolve mono int16 em sr Hz."""
    cmd = ["ffmpeg", "-v", "error", "-i", caminho]
    if faixa is not None:
        cmd += ["-map", "0:a:%d" % faixa]
    cmd += ["-vn", "-ac", "1", "-ar", str(sr), "-f", "s16le", "-"]
    dados = subprocess.run(cmd, stdout=subprocess.PIPE, check=True).stdout
    return np.frombuffer(dados, dtype=np.int16)


def main():
    ap = argparse.ArgumentParser(description="Detector de clipe automatico pelo audio")
    ap.add_argument("arquivo", help="wav, mp4 ou qualquer coisa que o ffmpeg abra (audio do jogo)")
    ap.add_argument("--mic", help="arquivo com o microfone separado (opcional)")
    ap.add_argument("--faixa", type=int, help="indice da faixa de audio do jogo no arquivo")
    ap.add_argument("--sr", type=int, default=16000)
    for nome, valor in PADRAO.items():
        ap.add_argument("--" + nome.replace("_", "-"), dest=nome, type=float, default=valor)
    a = ap.parse_args()
    params = {k: getattr(a, k) for k in PADRAO}
    jogo = ler_audio(a.arquivo, a.sr, a.faixa)
    mic = ler_audio(a.mic, a.sr) if a.mic else None
    ev = detectar(jogo, a.sr, mic, **params)
    json.dump(ev, sys.stdout, ensure_ascii=False, indent=1)
    print()


if __name__ == "__main__":
    main()
