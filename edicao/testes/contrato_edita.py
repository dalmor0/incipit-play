"""Contrato Play -> Edita Como Eu com os campos de 03/12 (molde e enquadramento).

  python edicao/testes/contrato_edita.py [--edita <pasta do EDITA-COMO-EU>]

1. Confere no cliprecorder.cpp que o Play grava os nomes e os valores combinados (molde com o mesmo filtro,
   enquadramento só preencher | caber | desfocado, os dois só quando têm valor, fila antiga sem eles).
2. Monta numa caixa temporária três pedidos no formato do Play (antigo de 16/11, com "modo" de 30/11, com "molde" e
   "enquadramento" de 03/12) e mais um com valores estranhos, e roda a lista do Edita de hoje, SÓ LEITURA (nada do
   Edita é gravado: o estado dele é só lido). Os quatro têm que aparecer.
3. Confere que os valores de enquadramento do Play existem no motor/quadro.py do Edita, com os mesmos nomes.
Sai com 0 se tudo passou.
"""
import argparse
import json
import re
import shutil
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CPP = REPO / "gui" / "src" / "cliprecorder.cpp"
ENQ = ("preencher", "caber", "desfocado")
MOLDE = re.compile(r"^[a-z0-9][a-z0-9-]{0,49}$")
falhas = []
try:
    sys.stdout.reconfigure(encoding="utf-8")
except (AttributeError, ValueError):
    pass


def ok(cond, texto):
    print(("OK    " if cond else "FALHA ") + texto)
    if not cond:
        falhas.append(texto)


def lado_play():
    s = CPP.read_text(encoding="utf-8")
    ok('QStringLiteral("^[a-z0-9][a-z0-9-]{0,49}$")' in s, "filtro do molde no Play igual ao do contrato")
    ok(all(f'QLatin1String("{e}")' in s for e in ENQ), "Play aceita preencher, caber e desfocado")
    ok('o[QStringLiteral("molde")] = molde;' in s and "if(MoldeValido(molde))" in s, "molde só vai quando é válido")
    ok('o[QStringLiteral("enquadramento")] = EnquadramentoValido(enquadramento);' in s, "enquadramento só vai quando é válido")
    ok('m.value(QStringLiteral("molde")).toString()' in s, "fila guardada leva o molde (e a antiga sai sem)")
    ok('QSettings().value(QStringLiteral("clipes/sugestao"), false)' in s, "sugestão lê 'não' quando a chave não existe")
    ok(s.count('setValue(QStringLiteral("clipes/sugestao")') == 1 and "void ClipRecorder::setSugestao(bool ligada)" in s,
       "só o setSugestao grava a chave da sugestão")


def pedido(caixa, nome, extra):
    (caixa / f"{nome}.mp4").write_bytes(b"\x00\x00\x00\x18ftypmp42")
    base = {"jogo": "PS5", "segundos": 28, "criado": "2026-12-03T21:40:00", "pedido": "", "clipe": f"{nome}.mp4",
            "enviado_em": "2026-12-03T21:41:00"}
    (caixa / f"{nome}.json").write_text(json.dumps({**base, **extra}), encoding="utf-8")


def lado_edita(edita):
    motor = edita / "motor"
    if not (motor / "play.py").exists():
        ok(False, f"Edita não achado em {edita}")
        return
    sys.path.insert(0, str(motor))
    import quadro
    ok(all(e in quadro.ENQUADRAMENTOS for e in ENQ), "os três valores existem no quadro.py do Edita")
    ok([quadro.ENQUADRAMENTOS[e] for e in ENQ] == ["Preencher", "Caber", "Fundo desfocado"], "e com os mesmos nomes na tela")
    ok(quadro.escolhas({}, {"enquadramento": "xyz"})["enquadramento"] == "auto", "valor estranho cai no padrão do Edita")
    import play
    caixa = Path(tempfile.mkdtemp(prefix="contrato-play-"))
    try:
        pedido(caixa, "PS5 clipe 01", {})                                            # 16/11
        pedido(caixa, "PS5 clipe 02", {"modo": "escolhido"})                         # 30/11
        pedido(caixa, "PS5 clipe 03", {"modo": "automatico", "molde": "coringa-24-09", "enquadramento": "desfocado"})
        pedido(caixa, "PS5 clipe 04", {"modo": "escolhido", "molde": "../fora", "enquadramento": "xyz"})
        itens = play.lista(str(caixa))
        nomes = sorted(i["clipe"] for i in itens)
        ok(nomes == [f"PS5 clipe 0{k}.mp4" for k in range(1, 5)], f"Edita de hoje lista os 4 pedidos ({len(itens)})")
        modos = {i["clipe"]: i["modo"] for i in itens}
        ok(modos.get("PS5 clipe 01.mp4") == "escolhido" and modos.get("PS5 clipe 03.mp4") == "automatico",
           "pedido antigo continua 'escolhido' e o novo mantém o modo")
        print("      itens:", json.dumps([{k: i.get(k) for k in ("clipe", "modo", "molde", "enquadramento")} for i in itens],
                                         ensure_ascii=False))
    finally:
        shutil.rmtree(caixa, ignore_errors=True)


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("--edita", default=str(REPO.parents[1] / "EDICAO" / "EDITA-COMO-EU"))
    args = a.parse_args()
    lado_play()
    lado_edita(Path(args.edita))
    print("TUDO OK" if not falhas else f"{len(falhas)} FALHA(S)")
    sys.exit(1 if falhas else 0)
