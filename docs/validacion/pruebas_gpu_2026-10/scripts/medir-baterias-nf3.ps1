<#
.SYNOPSIS
  Mide las baterias 3 y 4 con qwen3:14b (Ollama) sobre main de nf3: 3 repeticiones, con y sin historial.
.DESCRIPTION
  Vuelve a medir el evaluador 0/1/2 con las etiquetas revisadas el 27/10/2026 (PR n.o 16 de nf3).
    1. Comprueba Docker, Ollama y que existe qwen3:14b.
    2. Para (stop, sin borrar) el stack de Soultech si esta en marcha y lo vuelve a arrancar al final.
    3. Actualiza el clon de nf3 en $HOME\social-sim-chat-nf3 y pasa a main.
    4. Levanta el stack con el proyecto 'social-sim-nf3' (setup-local.ps1 -SinModelo; no pisa el de Soultech).
    5. Pasa las baterias 3 y 4 (python -m scripts.bateria_valoracion, historial con y sin) con LLM_PROVIDER=ollama
       forzado solo para esas ordenes; no se modifica ni se lee el .env.
    6. Baja el stack de nf3 (sin -v), devuelve Soultech a como estaba y deja un ZIP con las salidas junto al script.
  No toca nada fuera del clon de nf3 y la carpeta de salida. No lee .env ni conversaciones.
  Duracion: unos 40 minutos.
.PARAMETER Si
  Sin preguntas (ni 'Pulsa Enter').
#>
param(
    [string]$Carpeta = (Join-Path $HOME 'social-sim-chat-nf3'),
    [string]$Rama = 'main',
    [string]$CommitEsperado = 'cb12423',
    [int[]]$Baterias = @(3, 4),
    [int]$Repeticiones = 3,
    [string]$Modelo = 'qwen3:14b',
    [switch]$Si
)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$inicio = Get-Date
$baseSalida = if ($PSScriptRoot) { $PSScriptRoot } else { $HOME }
$salida = Join-Path $baseSalida ('nf3-medida-baterias-' + $inicio.ToString('yyyyMMdd-HHmm'))
New-Item -ItemType Directory -Force $salida | Out-Null
$pasos = New-Object System.Collections.Generic.List[object]
$avisos = New-Object System.Collections.Generic.List[string]
$resultados = New-Object System.Collections.Generic.List[string]
$versiones = New-Object System.Collections.Generic.List[string]
$c = @('compose', '-f', 'environment/docker-compose.yml', '--env-file', 'environment/.env')
$soultechCorria = $false
$soultechComprobado = $false
$soultechEstado = '(no se llego a comprobar)'
$commit = '(sin clonar)'
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Titulo($t) { Write-Host ''; Write-Host "==> $t" -ForegroundColor Cyan }

function Ejecutar([string]$nombre, [string]$fichero, [scriptblock]$bloque) {
    Titulo $nombre
    $ruta = Join-Path $salida $fichero
    [System.IO.File]::WriteAllText($ruta, '', [System.Text.UTF8Encoding]::new($true))
    $t0 = Get-Date
    $global:LASTEXITCODE = 0
    & $bloque 2>&1 | ForEach-Object {
        $l = if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
        Write-Host $l
        [System.IO.File]::AppendAllText($ruta, $l + "`r`n", $utf8)
    }
    $codigo = $LASTEXITCODE
    $seg = [int]((Get-Date) - $t0).TotalSeconds
    $pasos.Add([pscustomobject]@{ Paso = $nombre; Fichero = $fichero; Codigo = $codigo; Segundos = $seg })
    if ($codigo -ne 0) { Write-Host "   (codigo de salida $codigo)" -ForegroundColor Yellow }
    return $codigo
}

function Parar-Si([string]$mensaje) {
    Write-Host $mensaje -ForegroundColor Red
    throw $mensaje
}

try {
    Write-Host ''
    Write-Host 'Medida de las baterias 3 y 4 con qwen3:14b (etiquetas revisadas el 27/10/2026)' -ForegroundColor Cyan
    Write-Host "  Salidas : $salida"
    Write-Host "  Clon    : $Carpeta  (rama $Rama)"
    Write-Host '  Parara el stack de Soultech si esta en marcha y lo volvera a arrancar al terminar.'

    foreach ($cmd in 'git', 'docker', 'nvidia-smi') {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { Parar-Si "Falta el comando '$cmd' en el PATH." }
    }
    docker info *> $null
    if ($LASTEXITCODE -ne 0) { Parar-Si 'Docker no responde. Abre Docker Desktop, espera a que arranque y repite.' }

    # --- Ollama y el modelo ---
    Titulo 'Comprobando Ollama y el modelo'
    try {
        $tags = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/tags' -TimeoutSec 10
    } catch { Parar-Si 'Ollama no responde en 127.0.0.1:11434. Arrancalo y repite.' }
    $mod = @($tags.models | Where-Object { $_.name -eq $Modelo })
    if ($mod.Count -eq 0) { Parar-Si "No esta descargado el modelo $Modelo en Ollama." }
    $versiones.Add('Fecha: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    $versiones.Add('Ollama: ' + ((& ollama --version 2>&1) -join ' '))
    $versiones.Add("Modelo: $Modelo  digest " + $mod[0].digest.Substring(0, 12) + '  tamano ' + [math]::Round($mod[0].size / 1GB, 1) + ' GB')
    $versiones.Add('GPU: ' + ((& nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>&1) -join ' | '))
    $versiones.Add('Docker: ' + ((& docker version --format 'Docker Desktop: {{.Server.Platform.Name}} / motor {{.Server.Version}}' 2>&1) -join ''))
    $versiones | ForEach-Object { Write-Host "   $_" }

    if (-not $Si) { Read-Host 'Pulsa Enter para empezar (Ctrl+C cancela)' | Out-Null }

    # --- Parar Soultech sin borrar nada ---
    $enMarcha = @(docker compose -p social-sim-chat ps -q 2>$null | Where-Object { $_ })
    $soultechComprobado = $true
    if ($enMarcha.Count -gt 0) {
        $soultechCorria = $true
        Titulo 'Parando el stack del proyecto social-sim-chat (Soultech) con stop: no se borra nada'
        docker compose -p social-sim-chat stop
        Start-Sleep -Seconds 3
    } else {
        Write-Host '   No hay stack social-sim-chat en marcha.'
    }
    $ocupados = @(Get-NetTCPConnection -State Listen -LocalPort 5432, 8010, 8501 -ErrorAction SilentlyContinue)
    if ($ocupados.Count -gt 0) {
        $puertos = ($ocupados | ForEach-Object { $_.LocalPort } | Sort-Object -Unique) -join ', '
        Parar-Si "Hay algo escuchando en los puertos $puertos (otro Postgres, otro stack...). Liberalos y repite."
    }

    # --- Clonar/actualizar nf3 ---
    $r = Ejecutar 'Actualizar nf3 y pasar a main' '01-git.txt' {
        if (Test-Path (Join-Path $Carpeta '.git')) {
            Set-Location $Carpeta
            git fetch origin
            git switch $Rama
            git pull --ff-only
        } else {
            git clone https://github.com/cCoolBoox/social-sim-chat-nf3.git $Carpeta
            Set-Location $Carpeta
            git switch $Rama
        }
        git log -1 --oneline
    }
    if (-not (Test-Path (Join-Path $Carpeta 'environment\docker-compose.yml'))) { Parar-Si 'No se pudo clonar nf3 (credenciales de GitHub?). Mira 01-git.txt.' }
    Set-Location $Carpeta
    $ramaActual = (git branch --show-current)
    $commit = (git log -1 --oneline)
    Write-Host "   Rama: $ramaActual   Commit: $commit"
    if ($ramaActual -ne $Rama) { Parar-Si "No estoy en la rama $Rama (estoy en '$ramaActual')." }
    if ($commit -notmatch ('^' + $CommitEsperado)) { $avisos.Add("La cabeza de $Rama es '$commit', no ${CommitEsperado}: la rama ha cambiado desde que se preparo esto.") }

    # --- Stack con nombre de proyecto propio ---
    $env:COMPOSE_PROJECT_NAME = 'social-sim-nf3'
    $r = Ejecutar 'Levantar el stack (setup-local.ps1 -SinModelo)' '02-setup.txt' {
        & powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup-local.ps1 -SinModelo
    }
    if ($r -ne 0) { Parar-Si 'setup-local.ps1 fallo. Mira 02-setup.txt.' }

    # --- Configuracion efectiva (sin claves) ---
    $null = Ejecutar 'Configuracion efectiva del backend con LLM_PROVIDER=ollama' '03-config.txt' {
        & docker @c exec -T -e LLM_PROVIDER=ollama backend python -c "from app.config import settings; print('proveedor:', settings.llm_provider, '| modelo:', settings.llm_model, '| servidor:', settings.ollama_host)"
    }
    $null = Ejecutar 'Estado de la GPU antes' '03b-gpu-antes.txt' { & nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv }

    # --- Baterias ---
    $n = 4
    foreach ($b in $Baterias) {
        $fich = ('{0:00}-bateria{1}.txt' -f $n, $b)
        $r = Ejecutar "Bateria $b x$Repeticiones con $Modelo (con y sin historial)" $fich {
            & docker @c exec -T -e LLM_PROVIDER=ollama backend python -m scripts.bateria_valoracion --bateria $b --repeticiones $Repeticiones --detalle
        }
        $resultados.Add("Bateria $b : codigo de salida $r (cifras completas en $fich)")
        $ruta = Join-Path $salida $fich
        if (Test-Path $ruta) {
            Get-Content $ruta -Encoding UTF8 | Where-Object { $_ -match 'bater[ií]a \d|buenas valoradas|falsos 2|sobre 1|fronterizas dentro|tiempo por turno|saltos de la guarda|por tipo' } |
                ForEach-Object { $resultados.Add('    ' + $_.Trim()) }
        }
        $n++
    }
    $null = Ejecutar 'Estado de la GPU despues' ('{0:00}-gpu-despues.txt' -f $n) { & nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv }
}
finally {
    Titulo 'Cerrando: bajar nf3 (sin borrar volumenes) y devolver Soultech a como estaba'
    if (Test-Path (Join-Path $Carpeta 'environment\docker-compose.yml')) {
        Set-Location $Carpeta
        $env:COMPOSE_PROJECT_NAME = 'social-sim-nf3'
        docker @c down
    }
    if ($soultechCorria) {
        docker compose -p social-sim-chat start
        Start-Sleep -Seconds 20
        $psSal = Join-Path $salida '98-soultech-ps.txt'
        $psTxt = @(docker compose -p social-sim-chat ps 2>&1 | ForEach-Object { "$_" })
        [System.IO.File]::WriteAllLines($psSal, $psTxt, [System.Text.UTF8Encoding]::new($true))
        $enMarchaAhora = @(docker compose -p social-sim-chat ps --status running -q 2>$null | Where-Object { $_ }).Count
        $totalAhora = @(docker compose -p social-sim-chat ps -a -q 2>$null | Where-Object { $_ }).Count
        $soultechEstado = "$enMarchaAhora en marcha de $totalAhora (antes de parar habia $($enMarcha.Count) en marcha); detalle en 98-soultech-ps.txt"
        $psTxt | ForEach-Object { Write-Host "   $_" }
    } elseif ($soultechComprobado) {
        $soultechEstado = 'no estaba en marcha antes de empezar; no se toco'
    }
    $nf3Quedan = @(docker compose -p social-sim-nf3 ps -a -q 2>$null | Where-Object { $_ }).Count

    $resumen = New-Object System.Collections.Generic.List[string]
    $resumen.Add('RESUMEN medida de las baterias 3 y 4 con qwen3:14b (etiquetas revisadas)')
    $resumen.Add('')
    foreach ($v in $versiones) { $resumen.Add($v) }
    $resumen.Add("Rama: $Rama   Commit: $commit")
    $resumen.Add("Duracion total: $([int]((Get-Date) - $inicio).TotalMinutes) min")
    $resumen.Add("Stack social-sim-chat (Soultech): $soultechEstado")
    $resumen.Add("Contenedores del proyecto social-sim-nf3 que quedan tras el cierre: $nf3Quedan (debe ser 0)")
    $resumen.Add('')
    $resumen.Add('Resultados:')
    foreach ($x in $resultados) { $resumen.Add("  $x") }
    $resumen.Add('')
    $resumen.Add('Pasos (codigo de salida 0 = bien; las baterias salen con 1 si superan los umbrales de no empeorar):')
    foreach ($p in $pasos) { $resumen.Add(('  {0,-66} codigo {1,3}  {2,5} s  {3}' -f $p.Paso, $p.Codigo, $p.Segundos, $p.Fichero)) }
    if ($avisos.Count -gt 0) { $resumen.Add(''); $resumen.Add('Avisos:'); foreach ($a in $avisos) { $resumen.Add("  - $a") } }
    [System.IO.File]::WriteAllLines((Join-Path $salida '00-resumen.txt'), $resumen, [System.Text.UTF8Encoding]::new($true))
    $zip = $salida + '.zip'
    Compress-Archive -Path (Join-Path $salida '*') -DestinationPath $zip -Force
    Write-Host ''
    Write-Host 'Hecho. Resultados en:' -ForegroundColor Green
    Write-Host "  $zip" -ForegroundColor Green
    if (-not $Si) { Read-Host 'Pulsa Enter para cerrar' | Out-Null }
}
