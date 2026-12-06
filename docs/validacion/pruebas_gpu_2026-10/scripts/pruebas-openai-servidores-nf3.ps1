<#
.SYNOPSIS
  Prueba LLM_PROVIDER=openai contra servidores distintos de Ollama (TabbyAPI, LM Studio, vLLM), con el humo y las baterías 3 y 4.
.DESCRIPTION
  Hace lo que pide el último "límite" de la auditoría ("openai con las baterías y con servidores distintos de Ollama"):
    0. Busca en este PC qué servidores compatibles con OpenAI están en marcha: TabbyAPI (puerto 5000),
       LM Studio (1234) y vLLM (8000). Si alguno pide clave de API, te la pide UNA vez al principio
       (no se muestra, no se guarda y no aparece en ningún fichero de salida).
    1. Para (stop, sin borrar) el stack de Soultech si está en marcha y lo vuelve a arrancar al final,
       comprobando que arrancó.
    2. Clona/actualiza nf3 en $HOME\social-sim-chat-nf3 (rama integracion/pr-1-a-6).
    3. Levanta el stack con el proyecto 'social-sim-nf3' (no pisa el de Soultech).
    4. Para cada servidor encontrado: cambia el .env DE ESTE CLON a LLM_PROVIDER=openai con la URL, el modelo
       y la clave del servidor, comprueba que el backend (dentro de Docker) lo alcanza, pasa el humo de la
       conversación real y las baterías (3 y 4, 3 repeticiones). Si el humo falla con response_format=true,
       lo repite con false y lo anota (algunos servidores no admiten el esquema JSON).
    5. Restaura el .env, baja el stack de nf3 (sin -v) y deja un ZIP con las salidas en tu carpeta de usuario.
  No toca nada fuera del clon de nf3 y la carpeta de salida. No lee .env de otros proyectos ni conversaciones.
  Descarga el modelo de Ollama de la VRAM al empezar para dejar la GPU libre al servidor que se prueba.
  Duración: unos 45-60 minutos por servidor (más si el modelo es grande). Con varios servidores en marcha, usa -Solo.
  Se puede lanzar con clic derecho > "Ejecutar con PowerShell", o:
      powershell -ExecutionPolicy Bypass -File .\pruebas-openai-servidores-nf3.ps1
      powershell -ExecutionPolicy Bypass -File .\pruebas-openai-servidores-nf3.ps1 -Solo tabbyapi
.PARAMETER Salida
  Carpeta de salida (por defecto, junto al script: nf3-pruebas-openai-AAAAMMDD-HHMM).
.PARAMETER Solo
  Probar solo estos servidores: tabbyapi, lmstudio, vllm (por defecto, los que respondan).
.PARAMETER PuertoOtro
  Probar además un servidor compatible con OpenAI en otro puerto (127.0.0.1).
.PARAMETER ModeloForzado
  Forzar el nombre del modelo (por defecto, el cargado/servido según el propio servidor).
.PARAMETER Baterias
  Baterías a pasar (por defecto 3 y 4).
.PARAMETER Repeticiones
  Repeticiones por batería (por defecto 3, como en las medidas con Ollama).
.PARAMETER SinVentana
  No esperar la ventana libre de la tarea periódica de Ollama (:x2 a :x5) antes de cada humo.
.PARAMETER PedirClave
  Con -Si, pedir igualmente la clave de API de los servidores que la exijan (es lo único que pregunta).
.PARAMETER Si
  Sin preguntas (ni 'Pulsa Enter'; salvo la clave si se añade -PedirClave, los servidores que la exijan se saltan).
#>
param(
    [string]$Carpeta = (Join-Path $HOME 'social-sim-chat-nf3'),
    [string]$Rama = 'integracion/pr-1-a-6',
    [string[]]$Solo = @(),
    [int]$PuertoOtro = 0,
    [string]$ModeloForzado = '',
    [int[]]$Baterias = @(3, 4),
    [int]$Repeticiones = 3,
    [string]$Salida = '',
    [switch]$SinVentana,
    [switch]$PedirClave,
    [switch]$Si
)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$inicio = Get-Date
$baseSalida = if ($PSScriptRoot) { $PSScriptRoot } else { $HOME }
$salida = if ($Salida) { $Salida } else { Join-Path $baseSalida ('nf3-pruebas-openai-' + $inicio.ToString('yyyyMMdd-HHmm')) }
New-Item -ItemType Directory -Force $salida | Out-Null
$pasos = New-Object System.Collections.Generic.List[object]
$avisos = New-Object System.Collections.Generic.List[string]
$resultados = New-Object System.Collections.Generic.List[string]
$envPath = Join-Path $Carpeta 'environment\.env'
$envBak = $envPath + '.bak-pruebas'
$c = @('compose', '-f', 'environment/docker-compose.yml', '--env-file', 'environment/.env')
$soultechCorria = $false
$soultechComprobado = $false
$commit = '(sin clonar)'
$versiones = New-Object System.Collections.Generic.List[string]
$utf8 = [System.Text.UTF8Encoding]::new($false)
$soultechEstado = '(no se llegó a comprobar)'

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
    if ($codigo -ne 0) { Write-Host "   (código de salida $codigo)" -ForegroundColor Yellow }
    return $codigo
}

function Esperar-Ventana {
    if ($SinVentana) { return }
    $avisado = $false
    while ($true) {
        $m = (Get-Date).Minute % 10
        if ($m -ge 2 -and $m -le 5) { return }
        if (-not $avisado) {
            Write-Host '   Esperando la ventana libre de la tarea periódica de Ollama (minutos :x2 a :x5) para medir latencias...'
            $avisado = $true
        }
        Start-Sleep -Seconds 10
    }
}

function Esperar-Backend {
    $envText = Get-Content $envPath -Raw
    $port = if ($envText -match '(?m)^BACKEND_PORT=(\d+)') { $Matches[1] } else { '8010' }
    for ($i = 0; $i -lt 60; $i++) {
        try { Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:$port/" -TimeoutSec 5 | Out-Null; return $true } catch { Start-Sleep 2 }
    }
    return $false
}

function Parar-Si([string]$mensaje) {
    Write-Host $mensaje -ForegroundColor Red
    throw $mensaje
}

# Sondea GET {base}/v1/models. Estado: ok (200 y lista), clave (401/403), raro (responde pero no es OpenAI), no (no responde).
function Sondear([string]$base, [string]$clave) {
    $h = @{}
    if ($clave) { $h['Authorization'] = "Bearer $clave" }
    try {
        $r = Invoke-WebRequest -UseBasicParsing -Uri "$base/v1/models" -Headers $h -TimeoutSec 5
        $j = $null
        try { $j = $r.Content | ConvertFrom-Json } catch { }
        if ($j -and $j.data) { return [pscustomobject]@{ Estado = 'ok'; Json = $j; Codigo = [int]$r.StatusCode; Detalle = '' } }
        return [pscustomobject]@{ Estado = 'raro'; Json = $null; Codigo = [int]$r.StatusCode; Detalle = 'HTTP ' + [int]$r.StatusCode + ' sin lista de modelos' }
    } catch {
        $cod = 0
        try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
        $det = $_.Exception.GetType().Name + ': ' + $_.Exception.Message
        if ($clave) { $det = $det.Replace($clave, '***') }
        if ($det.Length -gt 220) { $det = $det.Substring(0, 220) }
        if ($cod -eq 401 -or $cod -eq 403) { return [pscustomobject]@{ Estado = 'clave'; Json = $null; Codigo = $cod; Detalle = "HTTP $cod" } }
        return [pscustomobject]@{ Estado = 'no'; Json = $null; Codigo = $cod; Detalle = $det }
    }
}

function Pedir-Clave([string]$nombre) {
    if ($Si -and -not $PedirClave) { return '' }
    $s = Read-Host "   ${nombre} pide clave de API. Pégala aquí (no se muestra ni se guarda; Enter = saltar este servidor)" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { $k = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    # Limpia lo que suele colarse al copiar de un .yml: espacios, saltos de línea, "api_key:" y comillas
    $k = $k.Trim()
    $k = [regex]::Replace($k, '^(?i)(api_key|admin_key)\s*:\s*', '')
    $k = $k.Trim().Trim('"').Trim("'").Trim()
    return $k
}

# Modelo cargado/servido según el propio servidor (o -ModeloForzado).
function Elegir-Modelo([string]$nombre, [string]$base, [string]$clave, $sondeo) {
    if ($ModeloForzado) { return $ModeloForzado }
    $h = @{}
    if ($clave) { $h['Authorization'] = "Bearer $clave" }
    if ($nombre -eq 'tabbyapi') {
        try { $m = Invoke-RestMethod -Uri "$base/v1/model" -Headers $h -TimeoutSec 5; if ($m.id) { return [string]$m.id } } catch { }
    }
    if ($nombre -eq 'lmstudio') {
        try {
            $m = Invoke-RestMethod -Uri "$base/api/v0/models" -Headers $h -TimeoutSec 5
            $cargado = @($m.data | Where-Object { $_.state -eq 'loaded' -and $_.type -ne 'embeddings' })
            if ($cargado.Count -gt 0) { return [string]$cargado[0].id }
        } catch { }
    }
    $ids = @($sondeo.Json.data | ForEach-Object { [string]$_.id } | Where-Object { $_ -and ($_ -notmatch 'embed') })
    if ($ids.Count -gt 0) { return $ids[0] }
    return ''
}

# Pone (o añade) CLAVE=valor en el texto de un .env.
function Poner-Env([string]$txt, [string]$clave, [string]$valor) {
    $patron = '(?m)^' + [regex]::Escape($clave) + '=[^\r\n]*'
    $repl = ($clave + '=' + $valor).Replace('$', '$$')
    if ([regex]::IsMatch($txt, $patron)) { return [regex]::Replace($txt, $patron, $repl) }
    if ($txt.Length -gt 0 -and -not $txt.EndsWith("`n")) { $txt += "`r`n" }
    return $txt + $clave + '=' + $valor + "`r`n"
}

$candidatos = @(
    [pscustomobject]@{ Nombre = 'tabbyapi'; Puerto = 5000 },
    [pscustomobject]@{ Nombre = 'lmstudio'; Puerto = 1234 },
    [pscustomobject]@{ Nombre = 'vllm'; Puerto = 8000 }
)
if ($PuertoOtro -gt 0) { $candidatos += [pscustomobject]@{ Nombre = "otro$PuertoOtro"; Puerto = $PuertoOtro } }
if ($Solo.Count -gt 0) { $candidatos = @($candidatos | Where-Object { $Solo -contains $_.Nombre }) }

try {
    Write-Host ''
    Write-Host 'Pruebas de LLM_PROVIDER=openai con servidores distintos de Ollama' -ForegroundColor Cyan
    Write-Host "  Salidas : $salida"
    Write-Host "  Clon    : $Carpeta  (rama $Rama)"
    Write-Host '  Parará el stack de Soultech si está en marcha y lo volverá a arrancar al terminar.'

    # --- Comprobaciones previas ---
    foreach ($cmd in 'git', 'docker', 'nvidia-smi') {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { Parar-Si "Falta el comando '$cmd' en el PATH." }
    }
    docker info *> $null
    if ($LASTEXITCODE -ne 0) { Parar-Si 'Docker no responde. Abre Docker Desktop, espera a que arranque y repite.' }

    # --- Buscar servidores (y pedir claves ahora, para poder irte después) ---
    Titulo 'Buscando servidores compatibles con OpenAI en este PC'
    $servidores = New-Object System.Collections.Generic.List[object]
    $informe = New-Object System.Collections.Generic.List[string]
    foreach ($cand in $candidatos) {
        $base = "http://127.0.0.1:$($cand.Puerto)"
        $clave = ''
        $s = Sondear $base ''
        if ($s.Estado -eq 'clave') {
            Write-Host "   $($cand.Nombre) (puerto $($cand.Puerto)): en marcha, pide clave." -ForegroundColor Yellow
            $clave = Pedir-Clave $cand.Nombre
            if ($clave) { $s = Sondear $base $clave }
        }
        if ($s.Estado -ne 'ok') {
            $msg = switch ($s.Estado) {
                'clave' { 'pide clave y no se dio una válida: se salta' }
                'raro'  { 'algo responde, pero no parece una API OpenAI: se salta' }
                default { 'no responde' }
            }
            Write-Host "   $($cand.Nombre) (puerto $($cand.Puerto)): $msg  [$($s.Detalle)]"
            $informe.Add("$($cand.Nombre) puerto $($cand.Puerto): $msg  [con clave: $([bool]$clave); $($s.Detalle)]")
            continue
        }
        $modelo = Elegir-Modelo $cand.Nombre $base $clave $s
        if (-not $modelo) {
            Write-Host "   $($cand.Nombre) (puerto $($cand.Puerto)): responde pero no hay ningún modelo cargado: se salta" -ForegroundColor Yellow
            $informe.Add("$($cand.Nombre) puerto $($cand.Puerto): sin modelo cargado")
            continue
        }
        $ids = @($s.Json.data | ForEach-Object { [string]$_.id } | Select-Object -First 15) -join ', '
        Write-Host "   $($cand.Nombre) (puerto $($cand.Puerto)): OK · modelo a probar: $modelo" -ForegroundColor Green
        $informe.Add("$($cand.Nombre) puerto $($cand.Puerto): OK, modelo $modelo, con clave: $([bool]$clave). /v1/models: $ids")
        $servidores.Add([pscustomobject]@{ Nombre = $cand.Nombre; Puerto = $cand.Puerto; Clave = $clave; Modelo = $modelo })
    }
    [System.IO.File]::WriteAllLines((Join-Path $salida '00-servidores.txt'), $informe, [System.Text.UTF8Encoding]::new($true))
    if ($servidores.Count -eq 0) {
        Parar-Si ("No encuentro ningún servidor. Arranca al menos uno con el modelo cargado y repite: " +
                  "TabbyAPI (puerto 5000), LM Studio (pestaña Developer > Start Server, puerto 1234) o vLLM (puerto 8000). " +
                  "Para otro puerto: -PuertoOtro N.")
    }
    Write-Host ''
    Write-Host ("  Se probará: " + (($servidores | ForEach-Object { "$($_.Nombre) ($($_.Modelo))" }) -join ' · ')) -ForegroundColor Cyan
    Write-Host '  El modelo de Ollama se descargará de la VRAM; la tarea periódica puede volver a cargarlo mientras se prueba.'
    if (-not $Si) { Read-Host 'Pulsa Enter para empezar (Ctrl+C cancela)' | Out-Null }

    # --- Versiones ---
    Titulo 'Versiones'
    $versiones.Add('Fecha: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    $versiones.Add('GPU: ' + ((& nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>&1) -join ' | '))
    $versiones.Add('Docker: ' + ((& docker version --format 'Docker Desktop: {{.Server.Platform.Name}} / motor {{.Server.Version}}' 2>&1) -join ''))
    foreach ($sv in $servidores) { $versiones.Add("Servidor $($sv.Nombre): puerto $($sv.Puerto), modelo $($sv.Modelo)") }
    $versiones | ForEach-Object { Write-Host "   $_" }

    # --- Liberar la VRAM de Ollama ---
    if (Get-Command ollama -ErrorAction SilentlyContinue) {
        $cargados = @(& ollama ps 2>$null | Select-Object -Skip 1 | ForEach-Object { ($_ -split '\s+')[0] } | Where-Object { $_ })
        foreach ($mo in $cargados) { Write-Host "   Descargando de la VRAM el modelo de Ollama: $mo"; & ollama stop $mo 2>&1 | Out-Null }
    }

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
        Parar-Si "Hay algo escuchando en los puertos $puertos (otro Postgres, otro stack...). Libéralos y repite."
    }

    # --- Clonar/actualizar nf3 ---
    $r = Ejecutar 'Clonar/actualizar nf3 y pasar a la rama de integración' '01-git.txt' {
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
    if (-not (Test-Path (Join-Path $Carpeta 'environment\docker-compose.yml'))) { Parar-Si 'No se pudo clonar nf3 (¿credenciales de GitHub?). Mira 01-git.txt.' }
    Set-Location $Carpeta
    $ramaActual = (git branch --show-current)
    $commit = (git log -1 --oneline)
    Write-Host "   Rama: $ramaActual   Commit: $commit"
    if ($ramaActual -ne $Rama) { Parar-Si "No estoy en la rama $Rama (estoy en '$ramaActual')." }
    if ($commit -notmatch '^528f751') { $avisos.Add("La cabeza de $Rama es '$commit', no 528f751: la rama ha cambiado desde que se preparó esto.") }

    # --- Stack con nombre de proyecto propio ---
    $env:COMPOSE_PROJECT_NAME = 'social-sim-nf3'
    $r = Ejecutar 'Levantar el stack (setup-local.ps1 -SinModelo)' '02-setup.txt' {
        & powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup-local.ps1 -SinModelo
    }
    if ($r -ne 0) { Parar-Si 'setup-local.ps1 falló. Mira 02-setup.txt.' }
    if (-not (Esperar-Backend)) { Parar-Si 'El backend no responde tras el setup.' }

    # --- Copia del .env del clon (se restaura al final) ---
    Copy-Item $envPath $envBak -Force
    $envOriginal = [System.IO.File]::ReadAllText($envBak)

    # --- Cada servidor ---
    foreach ($sv in $servidores) {
        $nom = $sv.Nombre
        $modelo = $sv.Modelo
        $url = "http://host.docker.internal:$($sv.Puerto)"
        Titulo "SERVIDOR $nom · $modelo · $url"

        $txtSv = Poner-Env $envOriginal 'LLM_PROVIDER' 'openai'
        $txtSv = Poner-Env $txtSv 'LLM_COMPAT_URL' $url
        $txtSv = Poner-Env $txtSv 'LLM_COMPAT_MODEL' $modelo
        $txtSv = Poner-Env $txtSv 'LLM_COMPAT_API_KEY' $sv.Clave
        $txtSv = Poner-Env $txtSv 'LLM_COMPAT_RESPONSE_FORMAT' 'true'
        $txtSv = Poner-Env $txtSv 'LLM_COMPAT_REASONING_EFFORT' 'none'
        [System.IO.File]::WriteAllText($envPath, $txtSv, $utf8)
        $lineas = @(Select-String -Path $envPath -Pattern '^(LLM_PROVIDER|LLM_COMPAT_URL|LLM_COMPAT_MODEL|LLM_COMPAT_RESPONSE_FORMAT|LLM_COMPAT_REASONING_EFFORT)=' | ForEach-Object { $_.Line })
        $lineas += ('LLM_COMPAT_API_KEY=' + $(if ($sv.Clave) { '(puesta, no se registra)' } else { '(vacía)' }))
        [System.IO.File]::WriteAllLines((Join-Path $salida "$nom-01-env.txt"), $lineas, $utf8)
        $lineas | ForEach-Object { Write-Host "   $_" }

        $r = Ejecutar "Recrear backend con LLM_PROVIDER=openai ($nom)" "$nom-02-recrear.txt" { & docker @c up -d --force-recreate backend }
        if (-not (Esperar-Backend)) {
            $avisos.Add("${nom}: el backend no respondió tras recrearlo con openai.")
            $resultados.Add("${nom} ($modelo): el backend no arrancó con openai; no se pudo probar")
            continue
        }

        # ¿Llega el backend (dentro de Docker) al servidor?
        $py = @'
import os, sys, urllib.request, urllib.error
u = os.environ.get("LLM_COMPAT_URL", "").rstrip("/") + "/v1/models"
k = os.environ.get("LLM_COMPAT_API_KEY", "")
h = {"Authorization": "Bearer " + k} if k else {}
try:
    with urllib.request.urlopen(urllib.request.Request(u, headers=h), timeout=10) as x:
        print("HTTP", x.status, u)
except urllib.error.HTTPError as e:
    print("HTTP", e.code, u)
    sys.exit(1)
except Exception as e:
    print("ERROR", type(e).__name__, e, u)
    sys.exit(1)
'@
        $r = Ejecutar "¿Alcanza el backend a $nom desde Docker?" "$nom-03-alcance.txt" { $py | & docker @c exec -T backend python - }
        if ($r -ne 0) {
            $avisos.Add("${nom}: el backend no alcanza el servidor desde Docker (mira $nom-03-alcance.txt). Suele ser que el servidor escucha solo en 127.0.0.1: TabbyAPI host: 0.0.0.0 en config.yml; LM Studio 'Serve on Local Network'; vLLM --host 0.0.0.0. Una regla del Firewall de Windows también puede bloquearlo.")
            $resultados.Add("${nom} ($modelo): NO alcanzable desde Docker; no se pudo probar")
            continue
        }
        Ejecutar "Estado de la GPU antes ($nom)" "$nom-03b-gpu.txt" { & nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv } | Out-Null

        # Humo: primero con los valores del proyecto; si falla, se prueban variantes (algunos servidores rechazan
        # el esquema JSON de response_format o el campo reasoning_effort)
        $configs = @(
            [pscustomobject]@{ Rf = 'true';  Re = 'none' },
            [pscustomobject]@{ Rf = 'false'; Re = 'none' },
            [pscustomobject]@{ Rf = 'true';  Re = '' },
            [pscustomobject]@{ Rf = 'false'; Re = '' }
        )
        $humoOk = $false
        $rf = ''
        $re = ''
        $intento = 0
        foreach ($cfg in $configs) {
            $intento++
            if ($intento -gt 1) {
                $avisos.Add("${nom}: el humo del intento $($intento - 1) falló; se repite con response_format=$($cfg.Rf) y reasoning_effort='$($cfg.Re)' (latencias fuera de la ventana libre).")
                $txtSv = Poner-Env $txtSv 'LLM_COMPAT_RESPONSE_FORMAT' $cfg.Rf
                $txtSv = Poner-Env $txtSv 'LLM_COMPAT_REASONING_EFFORT' $cfg.Re
                [System.IO.File]::WriteAllText($envPath, $txtSv, $utf8)
                $null = Ejecutar "Recrear backend ($nom, intento $intento)" "$nom-04a-recrear$intento.txt" { & docker @c up -d --force-recreate backend }
                if (-not (Esperar-Backend)) { continue }
            } else {
                Esperar-Ventana
            }
            $r = Ejecutar "Humo de la conversación real (openai · $nom · intento $intento)" "$nom-04-humo$intento.txt" {
                & powershell -NoProfile -ExecutionPolicy Bypass -File scripts\test-local.ps1 -Humo
            }
            if ($r -eq 0) { $humoOk = $true; $rf = $cfg.Rf; $re = $cfg.Re; break }
        }
        if (-not $humoOk) {
            $avisos.Add("${nom}: el humo falló con las cuatro combinaciones de response_format y reasoning_effort; no se pasan las baterías.")
            $resultados.Add("${nom} ($modelo): el humo falló en los 4 intentos; sin baterías (mira $nom-04-humo*.txt)")
            continue
        }
        $resultados.Add("${nom} ($modelo): humo superado en el intento $intento (response_format=$rf, reasoning_effort='$re')")

        # Baterías
        foreach ($b in $Baterias) {
            $r = Ejecutar "Batería $b x$Repeticiones (openai · $nom · $modelo)" "$nom-05-bateria$b.txt" {
                & docker @c exec -T backend python -m scripts.bateria_valoracion --bateria $b --repeticiones $Repeticiones --detalle
            }
            $resultados.Add("${nom} ($modelo): batería $b, código de salida $r, response_format=$rf, reasoning_effort='$re' (cifras en $nom-05-bateria$b.txt)")
        }
        Ejecutar "Estado de la GPU después ($nom)" "$nom-06-gpu.txt" { & nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv } | Out-Null
    }
}
catch {
    Write-Host ''
    Write-Host "SE INTERRUMPIÓ: $($_.Exception.Message)" -ForegroundColor Red
    $avisos.Add("Interrumpido: $($_.Exception.Message)")
}
finally {
    Titulo 'Cerrando: restaurar .env, bajar nf3 (sin borrar volúmenes) y devolver Soultech a como estaba'
    if (Test-Path $envBak) { Copy-Item $envBak $envPath -Force; Remove-Item $envBak -Force }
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
        $soultechEstado = "$enMarchaAhora en marcha de $totalAhora (antes de parar había $($enMarcha.Count) en marcha); detalle en 98-soultech-ps.txt"
        $psTxt | ForEach-Object { Write-Host "   $_" }
    } elseif ($soultechComprobado) {
        $soultechEstado = 'no estaba en marcha antes de empezar; no se tocó'
    }
    $nf3Quedan = @(docker compose -p social-sim-nf3 ps -a -q 2>$null | Where-Object { $_ }).Count

    $resumen = New-Object System.Collections.Generic.List[string]
    $resumen.Add('RESUMEN pruebas openai con servidores distintos de Ollama')
    $resumen.Add('')
    foreach ($v in $versiones) { $resumen.Add($v) }
    $resumen.Add("Rama: $Rama   Commit: $commit")
    $resumen.Add("Duración total: $([int]((Get-Date) - $inicio).TotalMinutes) min")
    $resumen.Add("Stack social-sim-chat (Soultech): $soultechEstado")
    $resumen.Add("Contenedores del proyecto social-sim-nf3 que quedan tras el cierre: $nf3Quedan (debe ser 0)")
    $resumen.Add('')
    $resumen.Add('Resultados por servidor:')
    foreach ($x in $resultados) { $resumen.Add("  - $x") }
    $resumen.Add('')
    $resumen.Add('Pasos (código de salida 0 = bien):')
    foreach ($p in $pasos) { $resumen.Add(('  {0,-66} código {1,3}  {2,5} s  {3}' -f $p.Paso, $p.Codigo, $p.Segundos, $p.Fichero)) }
    if ($avisos.Count -gt 0) { $resumen.Add(''); $resumen.Add('Avisos:'); foreach ($a in $avisos) { $resumen.Add("  - $a") } }
    [System.IO.File]::WriteAllLines((Join-Path $salida '00-resumen.txt'), $resumen, [System.Text.UTF8Encoding]::new($true))
    $zip = $salida + '.zip'
    Compress-Archive -Path (Join-Path $salida '*') -DestinationPath $zip -Force
    Write-Host ''
    Write-Host 'Hecho. Pásame este fichero:' -ForegroundColor Green
    Write-Host "  $zip" -ForegroundColor Green
    if (-not $Si) { Read-Host 'Pulsa Enter para cerrar' | Out-Null }
}
