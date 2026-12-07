# docs/validacion

Resultados medidos y datos de respaldo de la validación. Todo lo de aquí es salida de ejecuciones, no documentación escrita a mano.

| Contenido | Qué es |
|---|---|
| `ablacion_sin_det_semillas_42-51_2026-11-23.json` | Ablación del clasificador sin %DET, semillas 42-51 (`semillas_clasificador`) |
| `informe_metricas_marcos.json`, `informe_metricas_replica_2026-10-12.json` | Informe de métricas de Marcos y su réplica |
| `pruebas_gpu_2026-10/` | Salidas de las pruebas con GPU del 25, 26 y 27/10/2026 (evaluador 0/1/2 con `qwen3:14b` y con otro modelo) |
| `remedicion_2026-12-02/` | Remedición de las baterías 3 y 4 sobre el tag `v1.0.0` (1.248 valoraciones, script y resumen) |
| `escala_2026-12-06/` | Coste de generar el corpus, construir las features y validar el clasificador con 1×, 5× y 10× el volumen (`medir_escala.py` y `resultado.json`; sin base de datos) |

Las cifras y su interpretación están en `docs/informe-validacion-metricas-reales.md` y en la memoria.
