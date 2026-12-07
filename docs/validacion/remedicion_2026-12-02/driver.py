# Ejecuta la batería del repo por tramos (cada llamada tiene límite de tiempo) usando las funciones del propio script.
import asyncio, json, sys, time, os
sys.path.insert(0, os.path.expanduser("~/v100/src"))
from scripts import bateria_valoracion as bv
OUT = os.path.expanduser("~/bat/resultados.jsonl")
LIM = float(sys.argv[1]) if len(sys.argv) > 1 else 150
async def main():
    hechos = set()
    if os.path.exists(OUT):
        for l in open(OUT, encoding="utf-8"):
            d = json.loads(l); hechos.add((d["n"], d["hist"], d["i"], d["rep"]))
    G, nodos = bv._nodos()
    t0 = time.time(); nuevos = 0; total = 0
    with open(OUT, "a", encoding="utf-8") as f:
        for n in ("3", "4"):
            casos = bv.cargar(n)
            for hist in (False, True):
                for i, c in enumerate(casos):
                    for rep in range(3):
                        total += 1
                        if (n, hist, i, rep) in hechos: continue
                        if time.time() - t0 > LIM:
                            print(f"tramo: +{nuevos}; hechos {len(hechos)+nuevos}"); return
                        g, turno = nodos[c["nodo"]]
                        ev, ms, pat = await bv.valorar(G, g, turno, c["respuesta"], hist, True)
                        f.write(json.dumps({"n": n, "hist": hist, "i": i, "rep": rep, "nodo": c["nodo"], "tipo": c["tipo"],
                                            "esp": c["esperado"], "ev": ev, "ms": ms, "guarda": bool(pat)}, ensure_ascii=False) + "\n"); f.flush()
                        nuevos += 1
    print(f"COMPLETO: {len(hechos)+nuevos} de {total}")
asyncio.run(main())
