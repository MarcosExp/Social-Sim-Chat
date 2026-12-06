# Pruebas con GPU de octubre de 2026 (salidas originales)

Salidas de las ejecuciones con el LLM real en el PC de Álvaro (Windows 11, RTX 5060 Ti 16 GB, Ollama 0.40.11). Hasta el 06/12/2026 solo estaban en ese PC; se copian aquí tal cual, salvo la ruta de usuario (`C:\Users\<usuario>`). Cada carpeta empieza por `00-resumen.txt`.

| Carpeta | Fecha | Qué es | Código | Etiquetas de la batería 3 |
|---|---|---|---|---|
| `25-10_ollama/` | 25/10/2026 | Humo, baterías 3 y 4 ×3 con `qwen3:14b`, `comprobar-stack` y humo con `LLM_PROVIDER=openai` | Rama de integración `224791e` (las seis PR de NF3 sin fusionar) | Anteriores a la revisión de Marcos |
| `26-10_tabbyapi/` | 26/10/2026 | Pruebas con otro modelo y servidor (`Qwen3-Coder-30B-A3B` por TabbyAPI, `LLM_PROVIDER=openai`). **No se adopta**: 12,2 % de falsos 2 en la batería 3 | Rama de integración `528f751` | Anteriores a la revisión |
| `27-10_medida-baterias/` | 27/10/2026 | Medición de las baterías 3 y 4 ×3 con `qwen3:14b`, sin y con historial | `main` `cb12423` | **Revisadas** (27/10) |
| `scripts/` | — | `medir-baterias-nf3.ps1` (la medición del 27/10) y `pruebas-openai-servidores-nf3.ps1` (la del 26/10) | — | — |

La remedición posterior sobre el tag `v1.0.0` (02/12/2026, Ollama 0.40.18) está en `../remedicion_2026-12-02/`.

## Qué se omitió y por qué

- `98-soultech-ps.txt` (listado de contenedores de otro proyecto del autor) y los `.zip`, que duplican las carpetas.
- Los registros de instalación (`02-setup.txt`, de `pip` y Docker), los intentos fallidos del 26/10 (06:13, 06:16 y 06:22) y los `.cmd` auxiliares.
- Los scripts citan `98-soultech-ps.txt`: ese fichero ya no está aquí.

## Cómo leerlas

- Los textos de las baterías traen dos bloques por batería, uno por modo de valoración; las cifras comparables de la memoria están en `docs/informe-validacion-metricas-reales.md` (apartado 10).
- Son baterías propias y pequeñas: la muestra efectiva es de 23 buenas y 53 malas (batería 3) y 26 y 52 (batería 4), no los 69 y 159 que suman las tres repeticiones.
