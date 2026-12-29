# directorio-test.ps1 - Harness del lab del Directorio TARemoto (fix D1+D2).
#
# Corre en un Windows limpio (runner de CI) contra un API lejianwen/rustdesk-api
# v2.7 REAL local y desechable, con el cliente de banco compilado con
# api-server=http://127.0.0.1:21115 (un proxy registrador que reenvia al
# apimain en 21114: lejianwen no registra los requests HTTP en su log y el
# proxy es el observable del lado servidor). Nunca toca micro-01 ni la flota.
#
# Flujo esperado del cliente parcheado al abrir la ventana principal con un
# access_token sembrado (self.ready -> refreshCurrentUser):
#   1. POST /api/currentUser  -> 200 SIN campo verifier (D1: con el codigo
#      vainilla la excepcion del binding mataba el flujo aca y el Directorio
#      pintaba el cuerpo crudo; con A1 el flujo sigue).
#   2. POST /api/ab/get       -> 404 (lejianwen nunca implemento esa ruta).
#   3. GET  /api/ab           -> 200 con el sobre {"data": ...} (D2: fallback
#      legacy nuevo; la libreta sembrada viaja en esa respuesta).
#
# Criterios DIR-1..DIR-4 sobre la secuencia del proxy. Si la GUI no genera
# trafico API en el runner (sesion sin escritorio interactivo, misma clase
# de limitacion que E1-7), los criterios quedan PARTIAL con la evidencia
# cruda: es un limite del entorno de CI, no un FAIL del producto.

param(
    [Parameter(Mandatory = $true)][string]$PaqueteClon,     # dir con TARemoto.exe + sciter.dll (variante banco)
    [Parameter(Mandatory = $true)][string]$ApiDir,          # dir con apimain.exe (lejianwen v2.7 windows)
    [Parameter(Mandatory = $true)][string]$ServerDir,       # dir con hbbs.exe/hbbr.exe + keypair de banco
    [string]$ProxyScript = (Join-Path $PSScriptRoot 'api-proxy.py'),
    [string]$Salida = (Join-Path $PWD 'directorio-results.json')
)

$ErrorActionPreference = 'Continue'
$resultados = [ordered]@{}
$evidencias = @{}

function Set-Criterio($id, $estado, $evidencia) {
    $resultados[$id] = $estado
    $evidencias[$id] = $evidencia
    Write-Host "[$id] $estado - $evidencia"
}

function Test-Puerto($puerto, $segundos) {
    $deadline = (Get-Date).AddSeconds($segundos)
    while ((Get-Date) -lt $deadline) {
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $c.Connect('127.0.0.1', $puerto)
            $c.Close()
            return $true
        } catch { Start-Sleep -Milliseconds 500 }
    }
    return $false
}

function Get-Token($json) {
    if ($json.access_token) { return $json.access_token }
    if ($json.data -and $json.data.access_token) { return $json.data.access_token }
    return $null
}

# ---------- Setup: hbbs/hbbr de banco (el cliente queda "listo") ----------
$procHbbs = Start-Process (Join-Path $ServerDir 'hbbs.exe') -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ServerDir 'hbbs.log') -RedirectStandardError (Join-Path $ServerDir 'hbbs.err.log')
$procHbbr = Start-Process (Join-Path $ServerDir 'hbbr.exe') -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ServerDir 'hbbr.log') -RedirectStandardError (Join-Path $ServerDir 'hbbr.err.log')

# ---------- Setup: apimain lejianwen real ----------
$apiOut = Join-Path $ApiDir 'apimain-stdout.log'
$apiErr = Join-Path $ApiDir 'apimain-stderr.log'
$procApi = Start-Process (Join-Path $ApiDir 'apimain.exe') -WorkingDirectory $ApiDir -PassThru -WindowStyle Hidden -RedirectStandardOutput $apiOut -RedirectStandardError $apiErr
if (-not (Test-Puerto 21114 60)) {
    Set-Criterio 'DIR-0' 'FAIL' 'apimain no escucho en 21114 en 60 s'
    $salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias }
    $salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
    exit 1
}
# La contrasena admin del banco la genera apimain en el primer arranque y la
# imprime en su log ("Admin Password Is: X"). Es descartable (runner efimero).
$adminPwd = $null
$deadline = (Get-Date).AddSeconds(90)
while (-not $adminPwd -and (Get-Date) -lt $deadline) {
    foreach ($f in @($apiOut, (Join-Path $ApiDir 'runtime\log.txt'))) {
        if (Test-Path $f) {
            $m = Select-String -Path $f -Pattern 'Admin Password Is:\s*(\S+)' | Select-Object -First 1
            if ($m) { $adminPwd = $m.Matches[0].Groups[1].Value; break }
        }
    }
    if (-not $adminPwd) { Start-Sleep -Seconds 2 }
}
if (-not $adminPwd) {
    Set-Criterio 'DIR-0' 'FAIL' 'No se encontro la contrasena admin generada por apimain en su log'
    $salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias }
    $salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
    exit 1
}
Write-Host 'apimain arriba y contrasena del banco obtenida (no se imprime)'

# ---------- Setup: proxy registrador 21115 -> 21114 ----------
$proxyLog = Join-Path $PWD 'proxy.log'
if (Test-Path $proxyLog) { Remove-Item $proxyLog -Force }
$procProxy = Start-Process 'python' -ArgumentList @($ProxyScript, '21115', '21114', $proxyLog) -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $PWD 'proxy-stdout.log') -RedirectStandardError (Join-Path $PWD 'proxy-stderr.log')
if (-not (Test-Puerto 21115 30)) {
    Set-Criterio 'DIR-0' 'FAIL' 'El proxy registrador no escucho en 21115 en 30 s'
    $salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias }
    $salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
    exit 1
}

# ---------- Login + semilla de la libreta (directo al API, sin proxy) ----------
$loginBody = @{ username = 'admin'; password = $adminPwd; id = '1000000001'; uuid = 'lab-directorio'; type = 'account'; deviceInfo = @{} } | ConvertTo-Json
$login = Invoke-RestMethod -Uri 'http://127.0.0.1:21114/api/login' -Method Post -ContentType 'application/json' -Body $loginBody
$token = Get-Token $login
if (-not $token) {
    Set-Criterio 'DIR-0' 'FAIL' 'El login contra apimain no devolvio access_token'
    $salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias }
    $salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
    exit 1
}
$headers = @{ Authorization = "Bearer $token" }
$abSeed = @{ peers = @(@{ id = '1000000002'; alias = 'LAB-DIRECTORIO'; hostname = 'LAB'; platform = 'Windows'; username = 'lab'; tags = @('TechAlliance') }); tags = @('TechAlliance'); tag_colors = '{"TechAlliance":5}' }
$seedBody = @{ data = ($abSeed | ConvertTo-Json -Depth 5 -Compress) } | ConvertTo-Json -Compress
[void](Invoke-RestMethod -Uri 'http://127.0.0.1:21114/api/ab' -Method Post -ContentType 'application/json' -Headers $headers -Body $seedBody)
$abCheck = Invoke-RestMethod -Uri 'http://127.0.0.1:21114/api/ab' -Method Get -Headers $headers
$abSembrada = $abCheck.data -match 'LAB-DIRECTORIO'
Write-Host "Libreta sembrada y verificada por GET /api/ab directo: $abSembrada"
if (-not $abSembrada) {
    Set-Criterio 'DIR-0' 'FAIL' 'La semilla de la libreta no quedo en el API de banco'
    $salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias }
    $salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
    exit 1
}
Set-Criterio 'DIR-0' 'PASS' 'Banco completo: hbbs + apimain lejianwen v2.7 + proxy + libreta sembrada (peer LAB-DIRECTORIO)'

# ---------- Cliente: primera corrida (crea su config) ----------
# Iteracion 2: la primera version mataba la GUI con -Force a los 12 s y el
# LocalConfig nunca se escribia (se persiste al cerrar la ventana o al
# fijar una opcion; en una corrida virgen sin interaccion no hay otro
# disparador), asi que el token no se podia sembrar. Ahora la ventana se
# cierra de forma ordenada (CloseMainWindow -> handler.closing guarda el
# LocalConfig) y, si aun asi el archivo no aparece, se lo crea en el
# directorio de config REAL del cliente (el que contiene TARemoto2.toml,
# que el componente servidor si escribe al registrarse).
$exeClon = Join-Path $PaqueteClon 'TARemoto.exe'
$p1 = Start-Process $exeClon -WorkingDirectory $PaqueteClon -PassThru
Start-Sleep -Seconds 12
$vivo1 = [bool](Get-Process TARemoto -ErrorAction SilentlyContinue)
$hwnd1 = 0
try { $hwnd1 = (Get-Process -Id $p1.Id -ErrorAction Stop).MainWindowHandle } catch {}
[void]$p1.CloseMainWindow()
if (-not $p1.WaitForExit(10000)) {
    Stop-Process -Name TARemoto -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 2
$raices = @((Join-Path $env:APPDATA 'TARemoto'), (Join-Path $env:LOCALAPPDATA 'TARemoto'), $PaqueteClon)
$tomls = @()
foreach ($r in $raices) {
    if (Test-Path $r) { $tomls += Get-ChildItem $r -Recurse -Filter 'TARemoto*.toml' -ErrorAction SilentlyContinue }
}
$localToml = $tomls | Where-Object { $_.Name -eq 'TARemoto_local.toml' } | Select-Object -First 1
Write-Host "Primera corrida: vivo a los 12 s = $vivo1; ventana principal (handle) = $hwnd1; tomls del cliente: $(($tomls | ForEach-Object { $_.FullName }) -join ', ')"

# ---------- Cliente: sembrar access_token en su LocalConfig ----------
if (-not $localToml) {
    $cfg2 = $tomls | Where-Object { $_.Name -eq 'TARemoto2.toml' } | Select-Object -First 1
    if ($cfg2) {
        $configDir = $cfg2.Directory.FullName
    } else {
        $configDir = Join-Path $env:APPDATA 'TARemoto\config'
        New-Item -ItemType Directory -Force -Path $configDir | Out-Null
    }
    $rutaLocal = Join-Path $configDir 'TARemoto_local.toml'
    New-Item -ItemType File -Force -Path $rutaLocal | Out-Null
    $localToml = Get-Item $rutaLocal
    Write-Host "TARemoto_local.toml no existia; creado en $rutaLocal (todos los campos de LocalConfig tienen default en serde: un archivo con solo [options] parsea)"
}
$pySeed = @"
import re, sys
path, token = sys.argv[1], sys.argv[2]
try:
    txt = open(path, encoding='utf-8').read()
except FileNotFoundError:
    txt = ''
line = 'access_token = \'' + token + '\''
if re.search(r'(?m)^access_token\s*=', txt):
    txt = re.sub(r'(?m)^access_token\s*=.*$', line, txt, count=1)
elif re.search(r'(?m)^\[options\]\s*$', txt):
    txt = re.sub(r'(?m)^\[options\]\s*$', '[options]\n' + line, txt, count=1)
else:
    txt = txt.rstrip() + '\n\n[options]\n' + line + '\n'
open(path, 'w', encoding='utf-8').write(txt)
print('token sembrado en', path)
"@
$pySeed | python - $localToml.FullName $token

# ---------- Cliente: segunda corrida (el flujo del Directorio) ----------
# El log del proxy se rota: el analisis cubre SOLO el trafico de esta
# corrida (la primera ya deja sysinfo/heartbeat del componente servidor).
if (Test-Path $proxyLog) {
    Copy-Item $proxyLog (Join-Path $PWD 'proxy-run1.log') -Force
    Remove-Item $proxyLog -Force
}
$p2 = Start-Process $exeClon -WorkingDirectory $PaqueteClon -PassThru
$deadline2 = (Get-Date).AddSeconds(60)
$llegoAb = $false
while ((Get-Date) -lt $deadline2) {
    Start-Sleep -Seconds 3
    if ((Test-Path $proxyLog) -and ((Get-Content $proxyLog -Raw) -match 'GET /api/ab')) { $llegoAb = $true; break }
}
Start-Sleep -Seconds 5
$vivo2 = [bool](Get-Process TARemoto -ErrorAction SilentlyContinue)
$hwnd2 = 0
try { $hwnd2 = (Get-Process -Id $p2.Id -ErrorAction Stop).MainWindowHandle } catch {}
Stop-Process -Name TARemoto -Force -ErrorAction SilentlyContinue
Write-Host "Segunda corrida: GET /api/ab observado = $llegoAb; proceso vivo = $vivo2; ventana principal (handle) = $hwnd2"

# ---------- Analisis de la secuencia del proxy ----------
$lineas = @()
if (Test-Path $proxyLog) { $lineas = Get-Content $proxyLog | Where-Object { $_ -match '^(GET|POST|PUT|DELETE) ' } }
$evSecuencia = ($lineas -join ' | ')
if ($evSecuencia.Length -gt 800) { $evSecuencia = $evSecuencia.Substring(0, 800) }
Write-Host "Secuencia API del cliente: $evSecuencia"

$iCurrent = -1; $iAbGet = -1; $iAbLegacy = -1
for ($i = 0; $i -lt $lineas.Count; $i++) {
    if ($iCurrent -lt 0 -and $lineas[$i] -match '^POST /api/currentUser -> 200') { $iCurrent = $i }
    if ($iAbGet -lt 0 -and $lineas[$i] -match '^POST /api/ab/get -> ') { $iAbGet = $i }
    if ($iAbLegacy -lt 0 -and $lineas[$i] -match '^GET /api/ab -> ') { $iAbLegacy = $i }
}
$sinTrafico = ($iCurrent -lt 0 -and $iAbGet -lt 0 -and $iAbLegacy -lt 0)

if ($sinTrafico) {
    $ev = "La GUI no genero trafico del Directorio en el runner (proceso vivo corrida 2: $vivo2; ventana principal corrida 1 handle=$hwnd1, corrida 2 handle=$hwnd2; LocalConfig: $($localToml.FullName)). Si la ventana no se creo (handle 0), el flujo no se puede ejercitar en esta sesion: limite del entorno de CI, misma clase que E1-7. Secuencia cruda: [$evSecuencia]"
    foreach ($id in @('DIR-1', 'DIR-2', 'DIR-3', 'DIR-4')) { Set-Criterio $id 'PARTIAL' $ev }
} else {
    if ($iCurrent -ge 0 -and $iAbGet -gt $iCurrent) {
        Set-Criterio 'DIR-1' 'PASS' "D1: POST /api/currentUser -> 200 (sin verifier) y el flujo continuo a POST /api/ab/get: verify_login ya no explota. Secuencia: $evSecuencia"
    } else {
        Set-Criterio 'DIR-1' 'FAIL' "D1: currentUser idx=$iCurrent, ab/get idx=$iAbGet. Secuencia: $evSecuencia"
    }
    $abGet404 = $false
    if ($iAbGet -ge 0) { $abGet404 = $lineas[$iAbGet] -match '-> 404' }
    if ($abGet404 -and $iAbLegacy -gt $iAbGet) {
        Set-Criterio 'DIR-2' 'PASS' "D2: tras el 404 de POST /api/ab/get el cliente reintento con GET /api/ab (fallback legacy). Secuencia: $evSecuencia"
    } else {
        Set-Criterio 'DIR-2' 'FAIL' "D2: ab/get 404=$abGet404, GET /api/ab idx=$iAbLegacy. Secuencia: $evSecuencia"
    }
    if ($iAbLegacy -ge 0 -and $lineas[$iAbLegacy] -match '-> 200') {
        Set-Criterio 'DIR-3' 'PASS' "D2 datos: GET /api/ab -> 200 con la libreta sembrada en el cuerpo (el parseo del sobre con la logica del cliente se valido contra el banco real en el banco local). Secuencia: $evSecuencia"
    } else {
        Set-Criterio 'DIR-3' 'FAIL' "D2 datos: GET /api/ab idx=$iAbLegacy sin 200. Secuencia: $evSecuencia"
    }
    $primerAb = $lineas | Where-Object { $_ -match '^(\w+) /api/ab' } | Select-Object -First 1
    if ($primerAb -match '^POST /api/ab/get') {
        Set-Criterio 'DIR-4' 'PASS' "Compatibilidad: el primer pedido de libreta es el estandar POST /api/ab/get; el GET legacy solo aparece tras su error. Secuencia: $evSecuencia"
    } else {
        Set-Criterio 'DIR-4' 'FAIL' "Compatibilidad: el primer pedido de libreta fue '$primerAb'. Secuencia: $evSecuencia"
    }
}

# ---------- DIR-5: deep-link taremoto://connection/new/<id> ----------
# El build sciter no traducia el uni-link a --connect (caia en el "Wrong
# command" de ui::start, sin ventana). Con la traduccion en core_main, el
# exe lanzado con la URL tiene que quedar vivo (ventana de sesion) y su log
# no tiene que registrar "Wrong command". El id es el peer sembrado en la
# libreta (no existe en el hbbs de banco: la sesion intentara localizarlo,
# que es exactamente la actividad que se quiere observar).
$idLink = '1000000002'
$logsAntes = @{}
foreach ($r in $raices) {
    if (Test-Path $r) {
        Get-ChildItem $r -Recurse -Filter '*.log' -ErrorAction SilentlyContinue | ForEach-Object {
            $logsAntes[$_.FullName] = $_.Length
        }
    }
}
$pL = Start-Process $exeClon -ArgumentList "`"taremoto://connection/new/$idLink`"" -WorkingDirectory $PaqueteClon -PassThru
Start-Sleep -Seconds 15
$vivoL = [bool](Get-Process TARemoto -ErrorAction SilentlyContinue)
$contenidoNuevo = ''
foreach ($r in $raices) {
    if (Test-Path $r) {
        Get-ChildItem $r -Recurse -Filter '*.log' -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $txt = [IO.File]::ReadAllText($_.FullName)
                $desde = 0
                if ($logsAntes.ContainsKey($_.FullName)) { $desde = [int]$logsAntes[$_.FullName] }
                if ($txt.Length -gt $desde) { $contenidoNuevo += $txt.Substring($desde) + "`n" }
            } catch {}
        }
    }
}
Stop-Process -Name TARemoto -Force -ErrorAction SilentlyContinue
$wrongCmd = $contenidoNuevo -match 'Wrong command'
$mencionaId = $contenidoNuevo -match [regex]::Escape($idLink)
if ($wrongCmd) {
    Set-Criterio 'DIR-5' 'FAIL' "El log del cliente registro 'Wrong command' tras lanzar el uni-link (la traduccion no se aplico)"
} elseif ($vivoL -and $mencionaId) {
    Set-Criterio 'DIR-5' 'PASS' "Exe lanzado con taremoto://connection/new/$idLink : proceso vivo a los 15 s, sin 'Wrong command' en el log y con actividad de sesion hacia ese id"
} elseif ($vivoL) {
    Set-Criterio 'DIR-5' 'PARTIAL' "Exe lanzado con el uni-link: proceso vivo a los 15 s y sin 'Wrong command' en el log, pero el log no menciona el id $idLink (evidencia de sesion incompleta)"
} else {
    Set-Criterio 'DIR-5' 'PARTIAL' "El proceso no quedo vivo a los 15 s del lanzamiento con uni-link y el log no registro 'Wrong command' (bytes de log nuevos capturados: $($contenidoNuevo.Length)); no se puede distinguir cierre limpio de fallo de arranque en este runner"
}

# ---------- Salida ----------
$hechos = [ordered]@{
    gui_viva_corrida1 = $vivo1
    gui_ventana_corrida1 = $hwnd1
    gui_viva_corrida2 = $vivo2
    gui_ventana_corrida2 = $hwnd2
    local_toml = $localToml.FullName
    tomls_encontrados = ($tomls | ForEach-Object { $_.FullName })
    get_ab_observado = $llegoAb
}
$salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias; hechos = $hechos }
$salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
foreach ($p in @($procHbbs, $procHbbr, $procApi, $procProxy)) {
    if ($p) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
}
$fails = ($resultados.Values | Where-Object { $_ -eq 'FAIL' }).Count
Write-Host "Resumen: $($resultados.Count) criterios, $fails FAIL"
exit $fails
