#!/usr/bin/env python3
"""Mide cuánto cuesta generar el corpus, construir las features y entrenar/validar el clasificador
cuando el volumen crece (1x, 5x, 10x el corpus de la entrega).

No modifica el generador ni src/ml: solo cambia en memoria `n_alumnos` de la configuración y llama a las funciones
del propio repositorio (las mismas que usa `python -m scripts.semillas_clasificador`). No toca la base de datos.

Uso, desde la raíz del repositorio y con las dependencias de src/requirements.txt:

    python docs/validacion/escala_2026-12-06/medir_escala.py                 # 1x, 5x y 10x, semilla 42
    python docs/validacion/escala_2026-12-06/medir_escala.py --factores 1 10 --repeticiones 3

Escribe `resultado.json` junto al script. Los tiempos dependen del equipo: el JSON guarda sus datos.
"""
from __future__ import annotations

import argparse
import copy
import json
import os
import platform
import sys
import time
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[3]
SRC = RAIZ / "src"
sys.path.insert(0, str(SRC / "generador"))
sys.path.insert(0, str(SRC / "ml"))

import numpy as np  # noqa: E402
import sklearn  # noqa: E402
from evaluar_corpus import cv_predict, metricas  # noqa: E402
from features import columnas_features, construir_features  # noqa: E402
from generador_corpus_sintetico import cargar_config, generar_corpus  # noqa: E402


def memoria_pico_mb() -> float | None:
    """Memoria máxima del proceso en MB (None si el sistema no la da)."""
    try:
        import resource
        v = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        return round(v / (1024 * 1024 if sys.platform == "darwin" else 1024), 1)
    except ImportError:
        try:
            import psutil
            return round(psutil.Process().memory_info().rss / 1e6, 1)
        except ImportError:
            return None


def medir(cfg_base: dict, factor: int, seed: int) -> dict:
    cfg = copy.deepcopy(cfg_base)
    cfg["n_alumnos"] = cfg_base["n_alumnos"] * factor
    t0 = time.perf_counter()
    train, meta = generar_corpus(cfg, seed)
    t_gen = time.perf_counter() - t0

    t0 = time.perf_counter()
    F = construir_features(train, cfg)
    t_feat = time.perf_counter() - t0

    y = F["etiqueta"].to_numpy(dtype=object)
    g = F["alumno_id"].to_numpy()
    X = F[columnas_features(cfg)].to_numpy()
    t0 = time.perf_counter()
    pred, _, _ = cv_predict(X, y, g, seed)
    t_cv = time.perf_counter() - t0
    m = metricas(y, pred)
    return {
        "factor": factor, "alumnos": int(cfg["n_alumnos"]), "sesiones": int(len(train)), "filas_con_features": int(len(F)),
        "s_generar": round(t_gen, 2), "s_features": round(t_feat, 2), "s_validacion_cruzada": round(t_cv, 2),
        "s_total": round(t_gen + t_feat + t_cv, 2), "f1_macro": round(float(m["f1_macro"]), 3),
        "memoria_pico_mb": memoria_pico_mb(),
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--factores", type=int, nargs="+", default=[1, 5, 10])
    ap.add_argument("--semilla", type=int, default=42)
    ap.add_argument("--repeticiones", type=int, default=1, help="repite cada tamaño y guarda la mediana de los tiempos")
    ap.add_argument("--config", default=str(SRC / "generador" / "config.yaml"))
    a = ap.parse_args()
    cfg = cargar_config(a.config)

    filas = []
    for f in sorted(a.factores):
        reps = [medir(cfg, f, a.semilla) for _ in range(a.repeticiones)]
        fila = dict(reps[0])
        for k in ("s_generar", "s_features", "s_validacion_cruzada", "s_total"):
            fila[k] = round(float(np.median([r[k] for r in reps])), 2)
        fila["memoria_pico_mb"] = reps[-1]["memoria_pico_mb"]
        filas.append(fila)
        print(f"{f:>3}x  alumnos={fila['alumnos']:<5} sesiones={fila['sesiones']:<6} "
              f"generar={fila['s_generar']:>7}s  features={fila['s_features']:>7}s  "
              f"CV={fila['s_validacion_cruzada']:>7}s  total={fila['s_total']:>7}s  F1={fila['f1_macro']}  "
              f"mem={fila['memoria_pico_mb']} MB", flush=True)

    base = filas[0]["s_total"] or 1
    for fila in filas:
        fila["total_respecto_a_1x"] = round(fila["s_total"] / base, 1)
    salida = {
        "semilla": a.semilla, "repeticiones": a.repeticiones,
        "equipo": {"so": platform.platform(), "python": platform.python_version(), "scikit-learn": sklearn.__version__,
                   "cpu_logicas": os.cpu_count()},
        "mediciones": filas,
        "nota": "Sin base de datos: mide generar + features + validación cruzada del RandomForest (cv_predict de src/ml). "
                "No mide la carga en PostgreSQL ni la API.",
    }
    destino = Path(__file__).with_name("resultado.json")
    destino.write_text(json.dumps(salida, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"\nEscrito: {destino}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
