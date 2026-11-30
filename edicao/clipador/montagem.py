"""Montagem: vários clipes viram um vídeo só, com a pessoa escolhendo o que entra e o que sai.

  python -I -m clipador sugerir --plano ENTRADA.json --saida PASTA
      ENTRADA = {"clipes": [caminho, ...], "pedido": "texto", "formato": "horizontal" | "vertical"}
      Sai um evento "sugestao" com os trechos (clipe, inicio, fim, motivo). Com INCIPIT_CLAUDE_CHAVE no ambiente,
      quem escolhe é o Claude da conta da pessoa (a chave é dela e o uso sai da conta dela na Anthropic); sem a
      chave, o próprio motor escolhe o melhor trecho de cada clipe, tudo neste PC.
  python -I -m clipador montar --plano PLANO.json --saida PASTA
      PLANO = {"trechos": [{"clipe": caminho, "inicio": s, "fim": s}, ...], "formato": "horizontal" | "vertical",
               "nome": "texto opcional"}
      Junta os trechos na ordem, no volume das redes (-14 LUFS), e grava um .mp4 H.264.

O que vai pra Anthropic quando a chave existe: o nome do jogo, a duração, os picos de volume e a fala
transcrita de cada clipe, e o pedido escrito. O vídeo e o som nunca saem do PC.
"""
import json
import os
import re
import time
from pathlib import Path

from .base import Andamento, Falha, abrir, audio_de, avisar, conferir_clipe, entrada, medir, pasta_trabalho

MAX_CLIPES = 30
MAX_TOTAL_S = 15 * 60          # um vídeo montado passa de 15 min: não é mais clipe
MIN_TRECHO_S = 1.5
MODELO_PADRAO = "claude-opus-5-5"


# ---------------------------------------------------------------- leitura dos clipes

def _ler_json(p, limite=4 * 1024 * 1024):
    p = Path(p)
    if not p.is_file() or p.stat().st_size > limite:
        raise Falha("O pedido da montagem veio estragado.", str(p))
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        raise Falha("O pedido da montagem veio estragado.", repr(e))


def _jogo_do_clipe(clipe):
    lado = clipe.with_suffix(".json")
    try:
        if lado.is_file() and lado.stat().st_size < 65536:
            d = json.loads(lado.read_text(encoding="utf-8"))
            return str(d.get("jogo") or ""), str(d.get("origem") or "")
    except (OSError, ValueError):
        pass
    return "", ""


def _picos(db, n=6, passo=0.1):
    """Os momentos mais altos do clipe (1 s suavizado), afastados uns dos outros."""
    import numpy as np
    if len(db) < 5:
        return []
    k = max(1, int(1.0 / passo))
    pot = np.convolve(10 ** (np.asarray(db) / 10), np.ones(k) / k, mode="same")
    suave = 10 * np.log10(pot + 1e-12)
    base = float(np.median(suave))
    ordem = np.argsort(-suave)
    escolhidos = []
    for i in ordem:
        t = float(i * passo)
        if all(abs(t - e[0]) > 4.0 for e in escolhidos):
            escolhidos.append((t, float(suave[i]) - base))
        if len(escolhidos) >= n:
            break
    return [{"t": round(t, 1), "acima_db": round(d, 1)} for t, d in sorted(escolhidos)]


def _frases(palavras, max_chars=2400):
    """Fala em linhas curtas com o tempo: "[12.3] texto". Corta em frases de até ~8 s."""
    linhas, atual, ini = [], [], None
    for w in palavras:
        if ini is None:
            ini = w["i"]
        atual.append(w["p"])
        if w["f"] - ini > 8 or w["p"].endswith((".", "?", "!")):
            linhas.append(f"[{ini:.1f}-{w['f']:.1f}] {' '.join(atual)}")
            atual, ini = [], None
    if atual:
        linhas.append(f"[{ini:.1f}-{palavras[-1]['f']:.1f}] {' '.join(atual)}")
    texto = "\n".join(linhas)
    return texto[:max_chars]


def analisar(clipe, plano, cancelado, pasta_cache, chave, com_fala, progresso):
    """Lê um clipe e devolve o que a escolha precisa: duração, picos, fala e o melhor trecho pelo motor."""
    import numpy as np
    from . import analise, momento
    meta = medir(clipe)
    cache_arq = pasta_cache() / f"{chave(clipe)}.json"
    cache = {}
    if cache_arq.is_file():
        try:
            cache = json.loads(cache_arq.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            cache = {}
    aud = analise.audio(clipe, meta)
    db = analise.volume_db(aud)
    if cancelado():
        raise Falha("Cancelado.")
    progresso(0.25)
    mov = analise.movimento(clipe, meta, cancelado)
    if cancelado():
        raise Falha("Cancelado.")
    progresso(0.45)
    n = max(1, int(np.ceil(meta["duracao"] / analise.PASSO)))
    energia = analise.para_passo(mov["energia"], analise.FPS_MOV, n)
    corte = analise.para_passo(mov["corte"], analise.FPS_MOV, n)
    palavras = cache.get("palavras")
    silencio = float(np.max(db)) < -50 if len(db) else True
    if com_fala and palavras is None and not silencio:
        from . import fala
        pm = fala.garantir_modelo("medium", lambda f, t: progresso(0.45 + 0.1 * f, "Baixando o leitor de fala (só na primeira vez)"), cancelado)
        jogo, _ = _jogo_do_clipe(clipe)
        pr = fala.prompt_do_jogo("pt", f"{jogo} {clipe.stem}", [])
        palavras, idioma, onde = fala.transcrever(aud, pm, "pt", lambda f, t: progresso(0.55 + 0.35 * f), cancelado, pr)
        cache.update(palavras=palavras, idioma=idioma, onde=onde)
        try:
            cache_arq.write_text(json.dumps(cache), encoding="utf-8")
        except OSError:
            pass
    palavras = palavras or []
    par = analise.para_passo(analise.parado(mov["energia"]), analise.FPS_MOV, n)
    lan = analise.lance(mov, db, n)
    s = momento.sinais(meta["duracao"], db, energia, corte, palavras, plano, parado=par, lance=lan)
    ini, fim = momento.escolher(meta["duracao"], s, palavras, plano, False)
    parado_pct = float((par > 0.5).mean()) if len(par) else 0.0
    progresso(1.0)
    jogo, origem = _jogo_do_clipe(clipe)
    return {"clipe": str(clipe), "nome": clipe.stem, "jogo": jogo, "origem": origem,
            "duracao": round(meta["duracao"], 2), "audio": meta["audio"],
            "sugerido": [round(float(ini), 2), round(float(fim), 2)], "picos": _picos(db),
            "fala": _frases(palavras), "parado_pct": round(parado_pct, 2)}


# ---------------------------------------------------------------- escolha pelo Claude da pessoa

ESQUEMA = {
    "type": "object",
    "properties": {
        "titulo": {"type": "string"},
        "explicacao": {"type": "string"},
        "trechos": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "clipe": {"type": "integer"},
                    "inicio": {"type": "number"},
                    "fim": {"type": "number"},
                    "motivo": {"type": "string"},
                },
                "required": ["clipe", "inicio", "fim", "motivo"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["titulo", "explicacao", "trechos"],
    "additionalProperties": False,
}

SISTEMA = (
    "Você é o editor de vídeo de um jogador. Recebe os clipes de uma sessão de jogo (duração, picos de volume e a "
    "fala transcrita com o tempo) e o pedido dele, e escolhe os trechos que entram num vídeo só, na ordem em que "
    "devem aparecer. Regras: cada trecho começa um pouco antes do lance (o público precisa entender o que está "
    "acontecendo) e termina logo depois da reação; corte menu, carregamento e tela parada; não repita o mesmo lance; "
    "respeite o pedido (duração, assunto, ordem) quando ele existir; sem pedido, mire num vídeo de 30 a 90 s. "
    "Use só tempos que existem dentro de cada clipe. O motivo de cada trecho é uma frase curta em português do "
    "Brasil, sem travessão, dizendo o que acontece ali. O título tem até 6 palavras. "
    "Se vier um roteiro, ele manda: siga a ordem dele e procure na fala o trecho de cada parte. "
    "Se vier a escolha anterior com pedidos de mudança, refaça a lista atendendo cada pedido e mantenha o resto "
    "como estava; trecho marcado como fora pelo jogador não volta."
)


def _anteriores(anteriores, clipes):
    """A escolha que a pessoa já tem na tela, com o que ela pediu pra mudar em cada trecho."""
    idx = {str(Path(c["clipe"])).lower(): i for i, c in enumerate(clipes)}
    linhas = []
    for k, t in enumerate(anteriores[:200]):
        i = idx.get(str(Path(str(t.get("clipe", "")))).lower())
        if i is None:
            continue
        try:
            a, b = float(t.get("inicio", 0)), float(t.get("fim", 0))
        except (TypeError, ValueError):
            continue
        estado = "fora (o jogador tirou)" if t.get("entra") is False else "entra"
        nota = str(t.get("nota") or "").strip()[:400]
        linhas.append(f"{k + 1}. clipe {i}, {a:.1f} a {b:.1f} s, {estado}" + (f". Pedido de mudança: {nota}" if nota else ""))
    return linhas


def _mensagem(clipes, pedido, formato, roteiro="", anteriores=None):
    partes = [f"Pedido do jogador: {pedido.strip() or '(sem pedido: escolha os melhores momentos)'}",
              f"Formato do vídeo: {'vertical (Reels, TikTok, Shorts)' if formato == 'vertical' else 'horizontal (YouTube)'}", ""]
    if roteiro.strip():
        partes += ["Roteiro do jogador (siga a ordem):", roteiro.strip(), ""]
    linhas = _anteriores(anteriores or [], clipes)
    if linhas:
        partes += ["Escolha anterior, na ordem da tela:"] + linhas + [""]
    for i, c in enumerate(clipes):
        partes.append(f"## Clipe {i}: {c['nome']}")
        partes.append(f"Jogo: {c['jogo'] or 'não informado'} · duração {c['duracao']:.1f} s"
                      + (" · salvo pelo clipe automático" if c["origem"] == "auto" else ""))
        partes.append(f"Trecho que o motor local acharia: {c['sugerido'][0]:.1f} a {c['sugerido'][1]:.1f} s")
        partes.append("Picos de volume (s, dB acima do normal do clipe): "
                      + (", ".join(f"{p['t']:.1f} (+{p['acima_db']:.0f})" for p in c["picos"]) or "nenhum"))
        if c["parado_pct"] > 0.4:
            partes.append(f"Atenção: {int(c['parado_pct'] * 100)}% do clipe é tela parada ou menu.")
        partes.append("Fala:\n" + (c["fala"] or "(ninguém fala)"))
        partes.append("")
    return "\n".join(partes)


API_VERSAO = "2026-10-21"          # a mesma que o SDK oficial manda (anthropic 2.8.0)
API_BETA = "server-side-fallback-2026-07-01"


def _chamar_api(corpo, chave_api, tentativas=3, espera=1.5):
    """POST /v1/messages com a chave da pessoa. HTTP direto (urllib) em vez do SDK: no pacote embutido o SDK são
    2.800 arquivos e levou 3,5 min só pra carregar no Windows com antivírus (medido em 30/11). Devolve o JSON da
    resposta ou levanta Falha com a frase pra pessoa."""
    import urllib.error
    import urllib.request
    url = (os.environ.get("ANTHROPIC_BASE_URL") or "https://api.anthropic.com").rstrip("/") + "/v1/messages"
    dados = json.dumps(corpo).encode("utf-8")
    cab = {"x-api-key": chave_api, "anthropic-version": API_VERSAO, "anthropic-beta": API_BETA,
           "content-type": "application/json", "user-agent": "IncipitPlay-EditaComoEu"}
    ultimo = None
    for n in range(tentativas):
        req = urllib.request.Request(url, data=dados, headers=cab, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return json.loads(r.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            texto = e.read().decode("utf-8", "replace")[:2000]
            ultimo = f"HTTP {e.code} {texto[-300:]}"
            if e.code == 401:
                raise Falha("A Anthropic recusou a sua chave. Confira em Configurações > Edita Como Eu.", ultimo)
            if e.code == 403:
                raise Falha("A sua chave não tem permissão pra esse modelo. Confira a conta na Anthropic.", ultimo)
            baixo = texto.lower()
            if "credit" in baixo or "billing" in baixo or "balance" in baixo:
                raise Falha("A sua conta na Anthropic está sem crédito. Coloque crédito em platform.claude.com.", ultimo)
            repetir = e.code in (408, 409, 429, 529) or e.code >= 500
            if (e.headers.get("x-should-retry") or "").lower() == "false":
                repetir = False
            if not repetir or n == tentativas - 1:
                if e.code == 429:
                    raise Falha("A sua conta na Anthropic chegou no limite agora. Tente de novo em alguns minutos.", ultimo)
                raise Falha("A Anthropic não respondeu direito. Tente de novo.", ultimo)
            try:
                pausa = min(30.0, float(e.headers.get("retry-after") or 0)) or espera * (2 ** n)
            except ValueError:
                pausa = espera * (2 ** n)
            time.sleep(pausa)
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            ultimo = repr(e)[-300:]
            if n == tentativas - 1:
                raise Falha("Sem conexão com a Anthropic. Confira a internet.", ultimo)
            time.sleep(espera * (2 ** n))
    raise Falha("A Anthropic não respondeu direito. Tente de novo.", ultimo)


def escolher_com_claude(clipes, pedido, formato, chave_api, modelo=None, roteiro="", anteriores=None):
    """Pergunta pro Claude da pessoa. Devolve (titulo, explicacao, trechos crus, gasto) ou levanta Falha com o motivo."""
    r = _chamar_api({
        "model": modelo or os.environ.get("INCIPIT_CLAUDE_MODELO") or MODELO_PADRAO,
        "max_tokens": 4000,
        "fallbacks": "default",
        "output_config": {"effort": "low", "format": {"type": "json_schema", "schema": ESQUEMA}},
        "system": SISTEMA,
        "messages": [{"role": "user", "content": _mensagem(clipes, pedido, formato, roteiro, anteriores)}],
    }, chave_api)
    if r.get("stop_reason") == "refusal":
        raise Falha("O Claude não quis escolher esses trechos. O motor local escolhe no lugar.", "refusal")
    texto = next((b.get("text", "") for b in (r.get("content") or []) if b.get("type") == "text"), "")
    try:
        d = json.loads(texto)
    except ValueError as e:
        raise Falha("A resposta do Claude veio cortada. Tente de novo.", repr(e))
    uso = r.get("usage") or {}
    gasto = {"entrada": uso.get("input_tokens", 0) or 0, "saida": uso.get("output_tokens", 0) or 0, "modelo": r.get("model", "")}
    return str(d.get("titulo", ""))[:80], str(d.get("explicacao", ""))[:600], d.get("trechos", []), gasto


def validar(trechos, clipes):
    """Só tempos que existem, trecho de pelo menos 1,5 s, sem passar de 15 min no total."""
    ok, total = [], 0.0
    for t in trechos:
        try:
            i = int(t["clipe"])
            a, b = float(t["inicio"]), float(t["fim"])
        except (KeyError, TypeError, ValueError):
            continue
        if not 0 <= i < len(clipes):
            continue
        dur = clipes[i]["duracao"]
        a, b = max(0.0, min(a, dur)), max(0.0, min(b, dur))
        if b - a < MIN_TRECHO_S:
            continue
        if total + (b - a) > MAX_TOTAL_S:
            break
        total += b - a
        ok.append({"clipe": clipes[i]["clipe"], "indice": i, "inicio": round(a, 2), "fim": round(b, 2),
                   "motivo": str(t.get("motivo", ""))[:200], "entra": True})
    return ok


def sugerir(a, cancelado, pasta_cache, chave):
    t0 = time.time()
    e = _ler_json(a.plano)
    caminhos = [str(x) for x in (e.get("clipes") or [])][:MAX_CLIPES]
    if not caminhos:
        raise Falha("Escolha pelo menos um clipe pra montar.")
    pedido = str(e.get("pedido") or "")[:2000]
    roteiro = str(e.get("roteiro") or "")[:20000]
    anteriores = e.get("anteriores") if isinstance(e.get("anteriores"), list) else []
    formato = "vertical" if e.get("formato") == "vertical" else "horizontal"
    chave_api = os.environ.get("INCIPIT_CLAUDE_CHAVE", "").strip()
    from . import pedido as ped
    plano, _ = ped.ler(pedido)
    plano["musica"] = False
    n = len(caminhos)
    and_ = Andamento([(f"c{i}", f"Assistindo o clipe {i + 1} de {n}", 10) for i in range(n)]
                     + [("escolher", "O Claude está escolhendo os trechos" if chave_api else "Escolhendo os trechos", 4)])
    clipes = []
    for i, c in enumerate(caminhos):
        clipe = conferir_clipe(c)
        and_.etapa(f"c{i}")
        clipes.append(analisar(clipe, plano, cancelado, pasta_cache, chave, bool(chave_api),
                               lambda f, t=None, k=i: and_.etapa(f"c{k}", f, t)))
    and_.etapa("escolher")
    quem, titulo, explicacao, aviso, gasto = "local", "", "", None, None
    trechos = []
    if chave_api:
        try:
            titulo, explicacao, crus, gasto = escolher_com_claude(clipes, pedido, formato, chave_api,
                                                                  roteiro=roteiro, anteriores=anteriores)
            trechos = validar(crus, clipes)
            quem = "claude"
            if not trechos:
                aviso = "O Claude não devolveu nenhum trecho que dava pra usar. O motor local escolheu no lugar."
        except Falha as f:
            aviso = f.motivo + " O motor local escolheu no lugar."
    if not trechos and anteriores and any(str(t.get("nota") or "").strip() for t in anteriores):
        # sem o Claude não dá pra atender pedido escrito: devolve o que a pessoa tinha, e avisa
        aviso = (aviso + " " if aviso else "") + "Pedido de mudança escrito só funciona com o Claude conectado. Ajuste o começo e o fim na mão."
    if not trechos:
        quem = "local"
        trechos = validar([{"clipe": i, "inicio": c["sugerido"][0], "fim": c["sugerido"][1],
                            "motivo": "O trecho mais forte do clipe pelo volume, pela imagem e pela fala."}
                           for i, c in enumerate(clipes) if c["parado_pct"] < 0.75], clipes)
        if not trechos:   # tudo menu: entra o começo de cada um, a pessoa ajusta
            trechos = validar([{"clipe": i, "inicio": 0, "fim": min(15, c["duracao"]), "motivo": "Clipe quase todo parado."}
                               for i, c in enumerate(clipes)], clipes)
    resumo = {"quem": quem, "titulo": titulo, "explicacao": explicacao, "aviso": aviso, "formato": formato,
              "trechos": trechos, "clipes": [{k: c[k] for k in ("clipe", "nome", "jogo", "duracao", "sugerido")} for c in clipes],
              "roteiro": bool(roteiro.strip()),
              "gasto": gasto, "segundos": round(time.time() - t0, 1)}
    Path(a.saida).mkdir(parents=True, exist_ok=True)
    avisar("sugestao", **resumo)


# ---------------------------------------------------------------- montar o vídeo

def _nome_saida(pasta, nome):
    base = re.sub(r"[^\w\- ]", "", nome or "").strip()[:60] or "Montagem"
    base += " " + time.strftime("%Y-%m-%d %H-%M")
    d = pasta / f"{base}.mp4"
    k = 2
    while d.exists():
        d = pasta / f"{base} ({k}).mp4"
        k += 1
    return d


def montar(a, cancelado):
    t0 = time.time()
    p = _ler_json(a.plano)
    vertical = p.get("formato") == "vertical"
    W, H = (1080, 1920) if vertical else (1920, 1080)
    trechos = []
    total = 0.0
    for t in (p.get("trechos") or [])[:200]:
        if t.get("entra") is False:
            continue
        clipe = conferir_clipe(t.get("clipe", ""))
        try:
            ini, fim = float(t["inicio"]), float(t["fim"])
        except (KeyError, TypeError, ValueError):
            continue
        meta = medir(clipe)
        ini, fim = max(0.0, min(ini, meta["duracao"])), max(0.0, min(fim, meta["duracao"]))
        if fim - ini < MIN_TRECHO_S:
            continue
        if total + fim - ini > MAX_TOTAL_S:
            raise Falha("A montagem passa de 15 minutos. Tire alguns trechos.")
        total += fim - ini
        trechos.append((clipe, meta, ini, fim))
    if not trechos:
        raise Falha("Nenhum trecho marcado pra entrar. Marque pelo menos um.")
    and_ = Andamento([("preparar", "Preparando", 1), ("montar", "Montando o vídeo", 30), ("fim", "Salvando", 1)])
    and_.etapa("preparar")
    pasta = Path(a.saida)
    pasta.mkdir(parents=True, exist_ok=True)
    destino = _nome_saida(pasta, str(p.get("nome") or ""))
    trabalho = pasta_trabalho()
    args, filtros, juntar = [], [], ""
    for k, (clipe, meta, ini, fim) in enumerate(trechos):
        args += entrada(clipe, ini, fim - ini)
        d = fim - ini
        if vertical:
            filtros.append(f"[{k}:v]fps=60,split[f{k}][b{k}];"
                           f"[b{k}]scale={W}:{H}:force_original_aspect_ratio=increase,crop={W}:{H},boxblur=24:2,eq=brightness=-0.08[bb{k}];"
                           f"[f{k}]scale={W}:-2[ff{k}];[bb{k}][ff{k}]overlay=(W-w)/2:(H-h)/2,setsar=1,format=yuv420p[v{k}]")
        else:
            filtros.append(f"[{k}:v]fps=60,scale={W}:{H}:force_original_aspect_ratio=decrease,"
                           f"pad={W}:{H}:(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p[v{k}]")
        if meta["audio"]:
            filtros.append(f"{audio_de(k, meta.get('faixas', 1))}aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,"
                           f"apad,atrim=duration={d:.3f},afade=t=in:d=0.03,afade=t=out:st={max(0.0, d - 0.03):.3f}:d=0.03[a{k}]")
        else:
            filtros.append(f"anullsrc=r=48000:cl=stereo,atrim=duration={d:.3f}[a{k}]")
        juntar += f"[v{k}][a{k}]"
    filtros.append(f"{juntar}concat=n={len(trechos)}:v=1:a=1[vc][ac]")
    filtros.append("[ac]loudnorm=I=-14:TP=-1.5:LRA=11,aresample=48000[ao]")
    tmp = trabalho / "saida.mp4"
    args += ["-filter_complex", ";".join(filtros), "-map", "[vc]", "-map", "[ao]",
             "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-profile:v", "high", "-pix_fmt", "yuv420p",
             "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-progress", "pipe:1", "-nostats", "-y", str(tmp)]
    and_.etapa("montar")
    proc = abrir(args, cwd=str(trabalho))
    try:
        for linha in proc.stdout:
            if cancelado():
                proc.kill()
                raise Falha("Cancelado.")
            m = re.match(rb"out_time_us=(\d+)", linha.strip())
            if m and total > 0:
                and_.etapa("montar", min(1.0, int(m.group(1)) / 1e6 / total))
        proc.wait()
        err = proc.stderr.read().decode("utf-8", "replace")
        if proc.returncode != 0 or not tmp.is_file():
            if "No space left" in err:
                raise Falha("Sem espaço no disco pra salvar o vídeo.", err[-600:])
            raise Falha("A montagem não fechou. Tente de novo; se repetir, o detalhe está no log.", err[-800:])
        and_.etapa("fim")
        import shutil
        shutil.move(str(tmp), str(destino))
        # miniatura: o quadro do meio do primeiro trecho
        from .base import rodar
        rodar([*entrada(destino, min(1.0, total / 2)), "-frames:v", "1", "-vf", "scale=480:-2", "-y", str(destino.with_suffix(".jpg"))])
        resumo = {"arquivo": str(destino), "miniatura": str(destino.with_suffix(".jpg")), "duracao": round(total, 2),
                  "trechos": [{"clipe": str(c), "inicio": i, "fim": f} for c, _, i, f in trechos],
                  "formato": "vertical" if vertical else "horizontal", "montagem": True,
                  "segundos": round(time.time() - t0, 1)}
        destino.with_suffix(".json").write_text(json.dumps(resumo, ensure_ascii=False, indent=1), encoding="utf-8")
        avisar("pronto", **resumo)
    finally:
        if proc.poll() is None:
            proc.kill()
        import shutil
        shutil.rmtree(trabalho, ignore_errors=True)
