# lab-instalador-test.ps1 - Laboratorio del instalador grafico
# autocontenido de TARemoto (InstaladorTARemoto.exe) en Windows limpio
# (runner de CI). NUNCA corre en un servidor de cliente.
#
# El instalador se ejerce en su modo /prueba (el mismo flujo de
# extraccion + proceso hijo + hitos + lectura del JSON, sin GUI: el
# runner no tiene escritorio interactivo). El payload del instalador
# de laboratorio es el build de BANCO del clon (rendezvous 127.0.0.1 +
# clave del hbbs local desechable), el mismo criterio del lab E1: el
# build de produccion apunta a micro-01 y no se prueba aca; su
# payload es byte a byte el binario firmado que ya corre en la flota.
#
# Escenarios:
#   S1 instalacion-nueva: sin RustDesk. Debe instalar el clon,
#      servicio Running, ID presente y config del clon apuntando al
#      servidor compilado (el banco: 127.0.0.1).
#   S2 reemplazo: vainilla instalado con la config apuntando a
#      NUESTRO servidor de produccion (159.112.178.92 + clave publica
#      de produccion en RustDesk2.toml). El servicio del vainilla
#      queda DETENIDO y nunca arranca con esa config (no contacta a
#      micro-01: la deteccion del instalador lee los archivos). Debe
#      salir accion=reemplazo, el vainilla desinstalado (sin servicio
#      ni carpeta) y el clon Running con su ID.
#   S3 paralelo: vainilla corriendo con config AJENA (el banco:
#      127.0.0.1 + clave del banco; para el instalador es "otro
#      prestador" porque no es la config de produccion). Debe salir
#      accion=paralelo, el vainilla intacto (servicio Running y
#      hashes de config identicos) y el clon con un ID distinto.
#
# Salida: JSON de resultados en -Salida (+ una copia del log del
# instalador por escenario, resultado-S<n>.log, junto a la salida).
# Exit code: cantidad de escenarios FAIL.

param(
    [Parameter(Mandatory = $true)][string]$InstaladorExe,
    [Parameter(Mandatory = $true)][string]$VainillaExe,
    [Parameter(Mandatory = $true)][string]$ServerDir,
    [string]$Salida = (Join-Path $PSScriptRoot 'lab-instalador-results.json')
)

$ErrorActionPreference = 'Continue'
$ProdServer = '159.112.178.92'
$ProdKey = 'wd4KriLB1g6EQh990jVt7uPTbsACcUToqRizsP7jOU0='
$ClaveLab = 'Lab-TARemoto-2026'
$resultados = [ordered]@{}
$evidencias = @{}

function Set-Criterio($id, $estado, $evidencia) {
    $resultados[$id] = $estado
    $evidencias[$id] = $evidencia
    Write-Host "[$id] $estado - $evidencia"
}

function Invoke-ConTimeout($FilePath, $Arguments, $TimeoutSec, $Etiqueta) {
    $tag = [Guid]::NewGuid().ToString('N')
    $outF = Join-Path $env:TEMP "ict-$tag-out.txt"
    $errF = Join-Path $env:TEMP "ict-$tag-err.txt"
    Write-Host "[LAB] $Etiqueta (timeout $TimeoutSec s)"
    $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $outF -RedirectStandardError $errF
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        try { $p.Kill() } catch {}
        Write-Host "[TIMEOUT] $Etiqueta no termino en $TimeoutSec s"
        return @{ TimedOut = $true; ExitCode = $null; Output = '' }
    }
    $out = ''
    if (Test-Path $outF) { $out = (Get-Content $outF -Raw -ErrorAction SilentlyContinue) }
    if ($null -eq $out) { $out = '' }
    return @{ TimedOut = $false; ExitCode = $p.ExitCode; Output = ([string]$out).Trim() }
}

function Set-ConfigVainilla($rendezvous, $key) {
    $dirs = @(
        (Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming\RustDesk'),
        (Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Roaming\RustDesk'),
        (Join-Path $env:APPDATA 'RustDesk')
    )
    $toml = @(
        "rendezvous_server = '$rendezvous'",
        'nat_type = 1',
        'serial = 0',
        '',
        '[options]',
        "custom-rendezvous-server = '$rendezvous'",
        "relay-server = '$rendezvous'",
        "key = '$key'",
        "api-server = 'http://127.0.0.1:21114'"
    )
    foreach ($d in $dirs) {
        New-Item -ItemType Directory -Force -Path (Join-Path $d 'config') | Out-Null
        Set-Content -Path (Join-Path $d 'RustDesk2.toml') -Value $toml -Encoding ASCII
        Set-Content -Path (Join-Path $d 'config\RustDesk2.toml') -Value $toml -Encoding ASCII
    }
}

function Get-HashesConfig($app) {
    $h = @{}
    $bases = @(
        (Join-Path $env:SystemRoot "ServiceProfiles\LocalService\AppData\Roaming\$app"),
        (Join-Path $env:SystemRoot "System32\config\systemprofile\AppData\Roaming\$app"),
        (Join-Path $env:APPDATA $app)
    )
    foreach ($b in $bases) {
        foreach ($f in @("$app.toml", "${app}2.toml")) {
            foreach ($p in @((Join-Path $b $f), (Join-Path $b "config\$f"))) {
                if (Test-Path $p) { $h[$p] = (Get-FileHash $p -Algorithm SHA256).Hash }
            }
        }
    }
    return $h
}

function Test-HashesIguales($a, $b) {
    if ($a.Count -ne $b.Count) { return $false }
    foreach ($k in $a.Keys) { if ($a[$k] -ne $b[$k]) { return $false } }
    return $true
}

function Remove-Clon {
    $exeC = Join-Path $env:ProgramFiles 'TARemoto\TARemoto.exe'
    if (Test-Path $exeC) { [void](Invoke-ConTimeout $exeC '--uninstall-service' 60 'Clon --uninstall-service') }
    Start-Sleep -Seconds 3
    if (Get-Service TARemoto -ErrorAction SilentlyContinue) {
        Stop-Service TARemoto -Force -ErrorAction SilentlyContinue
        & sc.exe delete 'TARemoto' | Out-Null
    }
    Remove-Item (Join-Path $env:ProgramFiles 'TARemoto') -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($base in @((Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming'), (Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Roaming'), $env:APPDATA)) {
        Remove-Item (Join-Path $base 'TARemoto') -Recurse -Force -ErrorAction SilentlyContinue
    }
    Remove-Item (Join-Path $env:ProgramData 'TechAlliance\TARemoto-Setup') -Recurse -Force -ErrorAction SilentlyContinue
}

function Remove-Vainilla {
    $exeV = Join-Path $env:ProgramFiles 'RustDesk\rustdesk.exe'
    if (Test-Path $exeV) { [void](Invoke-ConTimeout $exeV '--uninstall-service' 60 'Vainilla --uninstall-service') }
    Start-Sleep -Seconds 3
    if (Get-Service RustDesk -ErrorAction SilentlyContinue) {
        Stop-Service RustDesk -Force -ErrorAction SilentlyContinue
        & sc.exe delete 'RustDesk' | Out-Null
    }
    Remove-Item (Join-Path $env:ProgramFiles 'RustDesk') -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($base in @((Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming'), (Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Roaming'), $env:APPDATA)) {
        Remove-Item (Join-Path $base 'RustDesk') -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-Vainilla {
    $r = Invoke-ConTimeout $VainillaExe '--silent-install' 300 'Instalador del vainilla (--silent-install)'
    if ($r.TimedOut) { throw 'Timeout instalando el vainilla' }
    Start-Sleep -Seconds 5
    Stop-Service RustDesk -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

function Run-Instalador($escenario) {
    $logSrc = Join-Path (Split-Path $InstaladorExe) 'instalador-resultado.log'
    Remove-Item $logSrc -Force -ErrorAction SilentlyContinue
    $r = Invoke-ConTimeout $InstaladorExe '/prueba' 300 "Instalador EXE /prueba ($escenario)"
    $dirSalida = Split-Path $Salida
    if (Test-Path $logSrc) { Copy-Item $logSrc (Join-Path $dirSalida "resultado-$escenario.log") -Force }
    $log = @{}
    if (Test-Path $logSrc) {
        foreach ($linea in (Get-Content $logSrc)) {
            $i = $linea.IndexOf('=')
            if ($i -gt 0) { $log[$linea.Substring(0, $i)] = $linea.Substring($i + 1) }
        }
    }
    return @{ Run = $r; Log = $log }
}

function Get-ClonToml {
    # La 1.5.5 guarda la config del servicio en el perfil LocalService,
    # en la raiz de TARemoto\ o en su subcarpeta config\ (la misma
    # dualidad que corrigio el bug T1), repartida entre TARemoto.toml
    # (rendezvous_server) y TARemoto2.toml ([options]). Se concatenan
    # todas las variantes que existan.
    $base = Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming\TARemoto'
    $txt = ''
    foreach ($p in @((Join-Path $base 'TARemoto.toml'), (Join-Path $base 'TARemoto2.toml'),
                    (Join-Path $base 'config\TARemoto.toml'), (Join-Path $base 'config\TARemoto2.toml'))) {
        if (Test-Path $p) { $txt += (Get-Content $p -Raw) + "`n" }
    }
    return $txt
}

# ---------- Setup: hbbs/hbbr de banco ----------
$pubKey = (Get-Content (Join-Path $ServerDir 'id_ed25519.pub') -Raw).Trim()
$procHbbs = Start-Process (Join-Path $ServerDir 'hbbs.exe') -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ServerDir 'hbbs.log') -RedirectStandardError (Join-Path $ServerDir 'hbbs.err.log')
$procHbbr = Start-Process (Join-Path $ServerDir 'hbbr.exe') -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ServerDir 'hbbr.log') -RedirectStandardError (Join-Path $ServerDir 'hbbr.err.log')
Start-Sleep -Seconds 5
Write-Host "hbbs de banco vivo tras 5 s: $([bool](Get-Process hbbs -ErrorAction SilentlyContinue))"

Remove-Vainilla
Remove-Clon

# ---------- S1: instalacion nueva ----------
try {
    $r1 = Run-Instalador 'S1'
    $svc = Get-Service TARemoto -ErrorAction SilentlyContinue
    $toml = Get-ClonToml
    $exeC = Join-Path $env:ProgramFiles 'TARemoto\TARemoto.exe'
    $idGet = if (Test-Path $exeC) { (Invoke-ConTimeout $exeC '--get-id' 60 'Clon --get-id (S1)').Output } else { '' }
    if (-not $r1.Run.TimedOut -and $r1.Run.ExitCode -eq 0 -and $r1.Log['exito'] -eq 'si' -and $r1.Log['accion'] -eq 'instalacion-nueva' -and $r1.Log['idClon'] -and $svc -and $svc.Status -eq 'Running' -and $toml -match '127\.0\.0\.1' -and $idGet -eq $r1.Log['idClon']) {
        Set-Criterio 'S1' 'PASS' "Instalacion nueva: exit 0, accion=instalacion-nueva, ID=$($r1.Log['idClon']) (== --get-id), servicio Running, TARemoto.toml apunta al banco (127.0.0.1)"
    } else {
        Set-Criterio 'S1' 'FAIL' "exit=$($r1.Run.ExitCode) timeout=$($r1.Run.TimedOut) exito=$($r1.Log['exito']) accion=$($r1.Log['accion']) idClon=$($r1.Log['idClon']) servicio=$($svc.Status) getId=$idGet tomlConBanco=$($toml -match '127\.0\.0\.1') error=$($r1.Log['error'])"
    }
} catch {
    Set-Criterio 'S1' 'FAIL' "Excepcion: $($_.Exception.Message)"
}
Remove-Clon

# ---------- S2: reemplazo (vainilla con config de produccion, detenido) ----------
try {
    Install-Vainilla
    Set-ConfigVainilla $ProdServer $ProdKey
    # El servicio del vainilla NO se arranca con la config de
    # produccion: la deteccion lee archivos, nadie contacta a micro-01.
    $r2 = Run-Instalador 'S2'
    $svcV = Get-Service RustDesk -ErrorAction SilentlyContinue
    $svcC = Get-Service TARemoto -ErrorAction SilentlyContinue
    $dirV = Test-Path (Join-Path $env:ProgramFiles 'RustDesk')
    if (-not $r2.Run.TimedOut -and $r2.Run.ExitCode -eq 0 -and $r2.Log['exito'] -eq 'si' -and $r2.Log['accion'] -eq 'reemplazo' -and $r2.Log['idClon'] -and -not $svcV -and -not $dirV -and $svcC -and $svcC.Status -eq 'Running') {
        Set-Criterio 'S2' 'PASS' "Reemplazo: accion=reemplazo, vainilla sin servicio ni carpeta, clon Running con ID=$($r2.Log['idClon'])"
    } else {
        Set-Criterio 'S2' 'FAIL' "exit=$($r2.Run.ExitCode) exito=$($r2.Log['exito']) accion=$($r2.Log['accion']) idClon=$($r2.Log['idClon']) servicioVainilla=$([bool]$svcV) dirVainilla=$dirV servicioClon=$($svcC.Status) error=$($r2.Log['error'])"
    }
} catch {
    Set-Criterio 'S2' 'FAIL' "Excepcion: $($_.Exception.Message)"
}
Remove-Clon
Remove-Vainilla

# ---------- S3: paralelo (vainilla con config ajena, corriendo) ----------
try {
    Install-Vainilla
    Set-ConfigVainilla '127.0.0.1' $pubKey
    Start-Service RustDesk -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    $exeV = Join-Path $env:ProgramFiles 'RustDesk\rustdesk.exe'
    [void](Invoke-ConTimeout $exeV "--password $ClaveLab" 60 'Vainilla --password')
    $idA = (Invoke-ConTimeout $exeV '--get-id' 60 'Vainilla --get-id (S3)').Output
    Start-Sleep -Seconds 15
    $hashAntes = Get-HashesConfig 'RustDesk'
    $r3 = Run-Instalador 'S3'
    $svcV = Get-Service RustDesk -ErrorAction SilentlyContinue
    $svcC = Get-Service TARemoto -ErrorAction SilentlyContinue
    $hashDespues = Get-HashesConfig 'RustDesk'
    if (-not $r3.Run.TimedOut -and $r3.Run.ExitCode -eq 0 -and $r3.Log['exito'] -eq 'si' -and $r3.Log['accion'] -eq 'paralelo' -and $r3.Log['idClon'] -and $r3.Log['idClon'] -ne $idA -and $svcV -and $svcV.Status -eq 'Running' -and $svcC -and $svcC.Status -eq 'Running' -and (Test-HashesIguales $hashAntes $hashDespues)) {
        Set-Criterio 'S3' 'PASS' "Paralelo: accion=paralelo, vainilla Running con config intacta (hashes iguales), clon Running con ID=$($r3.Log['idClon']) distinto del vainilla ($idA)"
    } else {
        Set-Criterio 'S3' 'FAIL' "exit=$($r3.Run.ExitCode) exito=$($r3.Log['exito']) accion=$($r3.Log['accion']) idClon=$($r3.Log['idClon']) idVainilla=$idA svcV=$($svcV.Status) svcC=$($svcC.Status) hashesIguales=$(Test-HashesIguales $hashAntes $hashDespues) error=$($r3.Log['error'])"
    }
} catch {
    Set-Criterio 'S3' 'FAIL' "Excepcion: $($_.Exception.Message)"
}
Remove-Clon
Remove-Vainilla

# ---------- Salida ----------
$salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); criterios = $resultados; evidencias = $evidencias }
$salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
$fails = ($resultados.Values | Where-Object { $_ -eq 'FAIL' }).Count
Write-Host "Resumen: $($resultados.Count) escenarios, $fails FAIL"
if ($procHbbs) { Stop-Process -Id $procHbbs.Id -Force -ErrorAction SilentlyContinue }
if ($procHbbr) { Stop-Process -Id $procHbbr.Id -Force -ErrorAction SilentlyContinue }
exit $fails
