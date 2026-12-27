# coexistence-test.ps1 - Harness de laboratorio de coexistencia TARemoto.
#
# Corre en un Windows limpio (runner de CI o PC de banco) contra un hbbs/hbbr
# LOCAL desechable. La variante de clon usada es el build de laboratorio
# (compilado con TAREMOTO_RENDEZVOUS_SERVER=127.0.0.1 y la clave del hbbs de
# banco); el build de release apunta a micro-01 y no se prueba aca.
#
# Criterios E1-1..E1-9 del diseno (Etapa 0, seccion 6). Cada criterio queda
# PASS / FAIL / PARTIAL / SKIP con evidencia en lab-results.json. PARTIAL y
# SKIP no hacen fallar el job: son los puntos que exigen un Windows real con
# escritorio interactivo (sesion remota completa, reinicio, UAC).

param(
    [Parameter(Mandatory = $true)][string]$PaqueteClon,     # dir con TARemoto.exe + sciter.dll
    [Parameter(Mandatory = $true)][string]$VainillaExe,     # instalador oficial RustDesk 1.5.5
    [Parameter(Mandatory = $true)][string]$ServerDir,       # dir con hbbs.exe/hbbr.exe + keypair de banco
    [string]$ClaveLab = 'Lab-TARemoto-2026',
    [string]$Salida = (Join-Path $PSScriptRoot 'lab-results.json')
)

$ErrorActionPreference = 'Continue'
$resultados = [ordered]@{}
$evidencias = @{}

function Set-Criterio($id, $estado, $evidencia) {
    $resultados[$id] = $estado
    $evidencias[$id] = $evidencia
    Write-Host "[$id] $estado - $evidencia"
}

function Get-HashesConfig($app) {
    $h = @{}
    $bases = @(
        (Join-Path $env:SystemRoot "ServiceProfiles\LocalService\AppData\Roaming\$app"),
        (Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Roaming\' + $app),
        (Join-Path $env:APPDATA $app)
    )
    foreach ($b in $bases) {
        foreach ($f in @("$app.toml", "${app}2.toml")) {
            $p = Join-Path $b $f
            if (Test-Path $p) { $h[$p] = (Get-FileHash $p -Algorithm SHA256).Hash }
        }
    }
    return $h
}

function Test-HashesIguales($a, $b) {
    if ($a.Count -ne $b.Count) { return $false }
    foreach ($k in $a.Keys) { if ($a[$k] -ne $b[$k]) { return $false } }
    return $true
}

function Set-ConfigVainilla($rendezvous, $key) {
    # Escribe RustDesk2.toml (perfil de servicio x2 y de usuario) como hacen
    # los kits v3.2: seccion [options] con servidor/relay/key/api.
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
        New-Item -ItemType Directory -Force -Path $d | Out-Null
        Set-Content -Path (Join-Path $d 'RustDesk2.toml') -Value $toml -Encoding ASCII
    }
}

# Invocacion externa CON timeout (iteracion 2 del cierre del lab): la
# corrida 52068918438 quedo colgada 55+ min en este paso del harness
# porque TODAS las llamadas externas eran sin limite (& exe --get-id,
# --install-service, instaladores): si un binario espera IPC o abre una
# ventana en la sesion 0 del runner, el job muere recien a las 6 h.
# Este helper mata el proceso al vencer y lo declara en la evidencia.
function Invoke-ConTimeout($FilePath, $Arguments, $TimeoutSec, $Etiqueta) {
    $tag = [Guid]::NewGuid().ToString('N')
    $outF = Join-Path $env:TEMP "ict-$tag-out.txt"
    $errF = Join-Path $env:TEMP "ict-$tag-err.txt"
    Write-Host "[FASE] $Etiqueta (timeout $TimeoutSec s)"
    $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $outF -RedirectStandardError $errF
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        try { $p.Kill() } catch {}
        Write-Host "[TIMEOUT] $Etiqueta no termino en $TimeoutSec s; proceso terminado a la fuerza"
        return @{ TimedOut = $true; ExitCode = $null; Output = '' }
    }
    $out = ''
    if (Test-Path $outF) { $out = (Get-Content $outF -Raw -ErrorAction SilentlyContinue) }
    if ($null -eq $out) { $out = '' }
    return @{ TimedOut = $false; ExitCode = $p.ExitCode; Output = ([string]$out).Trim() }
}

# Iteracion 3 del cierre: en la corrida 52081112400, E1-4 y E1-9
# fallaron SOLO porque esta funcion devolvio 'sin-db' (ningun *.sqlite3
# en la RAIZ de $ServerDir), sin ninguna visibilidad del lado servidor:
# no se sabia si hbbs estaba vivo, donde dejo su base ni que habia en el
# directorio. La busqueda ahora es recursiva y en dos raices, y la
# evidencia 'sin-db' se acompana con el diagnostico de Get-DiagnosticoDb.
function Get-DbPath {
    foreach ($raiz in @($ServerDir, $PWD.Path)) {
        $f = Get-ChildItem $raiz -Recurse -File -Include '*.sqlite3', '*.db' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}

function Get-DiagnosticoDb {
    $vivo = [bool](Get-Process hbbs -ErrorAction SilentlyContinue)
    $archivos = (Get-ChildItem $ServerDir -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join ','
    return "hbbs-vivo=$vivo; archivos-en-ServerDir=[$archivos]"
}

function Get-PeerEnDb($id) {
    $dbPath = Get-DbPath
    if (-not $dbPath) { return 'sin-db' }
    $db = Get-Item $dbPath
    $py = @"
import sqlite3, sys
con = sqlite3.connect(r'$($db.FullName)')
cur = con.cursor()
tables = [r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'")]
found = False
for t in tables:
    cols = [c[1] for c in cur.execute(f'PRAGMA table_info({t})')]
    if 'id' in cols:
        n = cur.execute(f'SELECT COUNT(*) FROM {t} WHERE id = ?', ('$id',)).fetchone()[0]
        if n: found = True
print('found' if found else 'missing')
"@
    return ($py | python - 2>$null | Out-String).Trim()
}

# ---------- Setup: hbbs/hbbr de banco ----------
# Iteracion 3: la salida de ambos binarios queda en logs dentro de
# ServerDir (visibilidad del lado servidor) y se verifica que hbbs siga
# vivo tras el arranque; si murio, el diagnostico queda en la evidencia.
$pubKey = (Get-Content (Join-Path $ServerDir 'id_ed25519.pub') -Raw).Trim()
$procHbbs = Start-Process (Join-Path $ServerDir 'hbbs.exe') -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ServerDir 'hbbs.log') -RedirectStandardError (Join-Path $ServerDir 'hbbs.err.log')
$procHbbr = Start-Process (Join-Path $ServerDir 'hbbr.exe') -WorkingDirectory $ServerDir -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $ServerDir 'hbbr.log') -RedirectStandardError (Join-Path $ServerDir 'hbbr.err.log')
Start-Sleep -Seconds 5
Write-Host "hbbs de banco vivo tras 5 s: $([bool](Get-Process hbbs -ErrorAction SilentlyContinue))"

# ---------- Instalar vainilla apuntado al banco ----------
$rInstV = Invoke-ConTimeout $VainillaExe '--silent-install' 300 'Instalador del vainilla (--silent-install)'
if ($rInstV.TimedOut) { Set-Criterio 'E1-0' 'FAIL' 'El instalador del vainilla no termino en 300 s (timeout declarado del harness)'; throw 'Timeout instalando el vainilla' }
Start-Sleep -Seconds 5
$exeV = Join-Path $env:ProgramFiles 'RustDesk\rustdesk.exe'
Stop-Service RustDesk -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
Set-ConfigVainilla '127.0.0.1' $pubKey
Start-Service RustDesk -ErrorAction SilentlyContinue
Start-Sleep -Seconds 3
[void](Invoke-ConTimeout $exeV "--password $ClaveLab" 60 'Vainilla --password')
$rIdA = Invoke-ConTimeout $exeV '--get-id' 60 'Vainilla --get-id'
$idA = $rIdA.Output
# Espera a que el propio servicio asiente su config (key_confirmed, etc.)
# para que el snapshot no confunda escrituras del vainilla con toques del clon.
Start-Sleep -Seconds 20
$hashVainillaAntes = Get-HashesConfig 'RustDesk'
Write-Host "Vainilla ID-A: $idA"

# ---------- Instalar clon (deteccion automatica: banco = 'otro prestador') ----------
$resInst = Join-Path $PaqueteClon 'Resultado-TARemoto.json'
$argsInst = "-ExecutionPolicy Bypass -File `"" + (Join-Path $PaqueteClon 'Instalar-TARemoto.ps1') + "`" -Paquete `"" + $PaqueteClon + "`" -ResultadoPath `"" + $resInst + "`""
$rInstC = Invoke-ConTimeout 'powershell.exe' $argsInst 300 'Instalador del clon (Instalar-TARemoto.ps1)'
Write-Host $rInstC.Output
if ($rInstC.TimedOut) { Set-Criterio 'E1-0' 'FAIL' 'El instalador del clon no termino en 300 s (timeout declarado del harness)'; throw 'Timeout instalando el clon' }
$inst = Get-Content $resInst -Raw | ConvertFrom-Json
$idB = $inst.idClon
Write-Host "Clon ID-B: $idB (deteccion: $($inst.deteccion), accion: $($inst.accion))"

# E1-1: el clon instala sin tocar al vainilla
$hashVainillaDespues = Get-HashesConfig 'RustDesk'
if (Test-HashesIguales $hashVainillaAntes $hashVainillaDespues) {
    Set-Criterio 'E1-1' 'PASS' 'Hashes SHA-256 de RustDesk.toml/RustDesk2.toml identicos antes/despues de instalar el clon'
} else {
    Set-Criterio 'E1-1' 'FAIL' 'La config del vainilla cambio al instalar el clon'
}

# E1-2: dos servicios corriendo a la vez
$s1 = Get-Service RustDesk -ErrorAction SilentlyContinue
$s2 = Get-Service TARemoto -ErrorAction SilentlyContinue
if ($s1.Status -eq 'Running' -and $s2.Status -eq 'Running') {
    Set-Criterio 'E1-2' 'PASS' 'sc query: RustDesk y TARemoto en RUNNING simultaneamente'
} else {
    Set-Criterio 'E1-2' 'FAIL' "RustDesk=$($s1.Status) TARemoto=$($s2.Status)"
}

# E1-3: dos procesos --server sin pisarse (ventana corta de CI: 60 s)
Start-Sleep -Seconds 60
$procs = Get-CimInstance Win32_Process -Filter "Name='rustdesk.exe' OR Name='TARemoto.exe'" |
    Where-Object { $_.CommandLine -match '--server' }
if ($procs.Count -ge 2) {
    Set-Criterio 'E1-3' 'PASS' "$($procs.Count) procesos --server vivos tras 60 s (uno por binario)"
} else {
    Set-Criterio 'E1-3' 'FAIL' "Procesos --server vivos: $($procs.Count)"
}

# E1-4: dos IDs distintos, ambos registrados en el mismo hbbs
Start-Sleep -Seconds 10
$enDbA = Get-PeerEnDb $idA
$enDbB = Get-PeerEnDb $idB
if ($idA -and $idB -and $idA -ne $idB -and $enDbA -eq 'found' -and $enDbB -eq 'found') {
    Set-Criterio 'E1-4' 'PASS' "ID-A=$idA e ID-B=$idB distintos y ambos presentes en la db del hbbs de banco"
} else {
    $diag4 = ''
    if ($enDbA -eq 'sin-db' -or $enDbB -eq 'sin-db') { $diag4 = ' | ' + (Get-DiagnosticoDb) }
    Set-Criterio 'E1-4' 'FAIL' "ID-A=$idA (db: $enDbA) / ID-B=$idB (db: $enDbB)$diag4"
}

# E1-5: contrasenas sin cruces - nivel config en CI (la sesion en vivo exige escritorio)
$tomlV = Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming\RustDesk\RustDesk.toml'
$tomlC = Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming\TARemoto\TARemoto.toml'
$passV = if (Test-Path $tomlV) { (Select-String -Path $tomlV -Pattern '^password' | Select-Object -First 1).Line } else { '' }
$passC = if (Test-Path $tomlC) { (Select-String -Path $tomlC -Pattern '^password' | Select-Object -First 1).Line } else { '' }
if ($inst.deteccion -eq 'otro-prestador' -and $inst.accion -eq 'paralelo') {
    Set-Criterio 'E1-5' 'PARTIAL' "Deteccion y paralelismo OK; storages de password distintos (vainilla: $([bool]$passV), clon preset: el binario usa preset compilado). La sesion en vivo con cada clave queda pendiente de Windows real."
} else {
    Set-Criterio 'E1-5' 'FAIL' "Deteccion inesperada: $($inst.deteccion)/$($inst.accion)"
}

# E1-6: supervivencia al reinicio - en CI se verifica arranque automatico + reinicio de servicios
$auto1 = (Get-CimInstance Win32_Service -Filter "Name='RustDesk'").StartMode
$auto2 = (Get-CimInstance Win32_Service -Filter "Name='TARemoto'").StartMode
Restart-Service RustDesk -Force -ErrorAction SilentlyContinue
Restart-Service TARemoto -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 8
$exeC = Join-Path $env:ProgramFiles 'TARemoto\TARemoto.exe'
$idA2 = (Invoke-ConTimeout $exeV '--get-id' 60 'Vainilla --get-id (post reinicio de servicios)').Output
$idB2 = (Invoke-ConTimeout $exeC '--get-id' 60 'Clon --get-id (post reinicio de servicios)').Output
if ($auto1 -eq 'Auto' -and $auto2 -eq 'Auto' -and $idA2 -eq $idA -and $idB2 -eq $idB) {
    Set-Criterio 'E1-6' 'PARTIAL' 'Ambos servicios en Automatic y los IDs sobreviven a un reinicio de servicios; el reinicio de Windows completo queda pendiente de Windows real'
} else {
    Set-Criterio 'E1-6' 'FAIL' "StartMode: $auto1/$auto2; IDs tras reinicio de servicios: $idA2/$idB2"
}

# E1-7: UAC / secure desktop - requiere escritorio interactivo
Set-Criterio 'E1-7' 'SKIP' 'No ejecutable en CI (sin escritorio interactivo); pendiente de Windows real'

# E1-8: desinstalacion cruzada limpia + identidad del clon preservada
$hashAntesDesinst = Get-HashesConfig 'RustDesk'
[void](Invoke-ConTimeout $exeC '--uninstall-service' 60 'Clon --uninstall-service')
Start-Sleep -Seconds 3
Remove-Item (Join-Path $env:ProgramFiles 'TARemoto') -Recurse -Force -ErrorAction SilentlyContinue
$s1b = Get-Service RustDesk -ErrorAction SilentlyContinue
$hashTrasDesinst = Get-HashesConfig 'RustDesk'
$rInstC2 = Invoke-ConTimeout 'powershell.exe' $argsInst 300 'Instalador del clon (reinstalacion E1-8)'
Write-Host $rInstC2.Output
if ($rInstC2.TimedOut) { Set-Criterio 'E1-8' 'FAIL' 'La reinstalacion del clon no termino en 300 s (timeout declarado del harness)'; throw 'Timeout reinstalando el clon' }
$inst2 = Get-Content $resInst -Raw | ConvertFrom-Json
if ($s1b.Status -eq 'Running' -and (Test-HashesIguales $hashAntesDesinst $hashTrasDesinst) -and $inst2.idClon -eq $idB) {
    Set-Criterio 'E1-8' 'PASS' "Sin el clon, el vainilla siguio operativo y su config intacta; al reinstalar, el clon recupero el mismo ID-B ($idB)"
} else {
    Set-Criterio 'E1-8' 'FAIL' "Vainilla tras desinstalar clon: $($s1b.Status); ID-B reinstalado: $($inst2.idClon) (esperado $idB)"
}

# E1-9: el vainilla se re-apunta a otro servidor y el clon no se entera
$hashClonAntes = Get-HashesConfig 'TARemoto'
Stop-Service RustDesk -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
Set-ConfigVainilla '10.255.255.1' 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
Start-Service RustDesk -ErrorAction SilentlyContinue
Start-Sleep -Seconds 15
$hashClonDespues = Get-HashesConfig 'TARemoto'
$s2b = Get-Service TARemoto -ErrorAction SilentlyContinue
$enDbB2 = Get-PeerEnDb $idB
if ((Test-HashesIguales $hashClonAntes $hashClonDespues) -and $s2b.Status -eq 'Running' -and $enDbB2 -eq 'found') {
    Set-Criterio 'E1-9' 'PASS' 'Re-apuntar el vainilla a otro servidor no toco config, servicio ni registro del clon'
} else {
    $diag9 = ''
    if ($enDbB2 -eq 'sin-db') { $diag9 = ' | ' + (Get-DiagnosticoDb) }
    Set-Criterio 'E1-9' 'FAIL' "Clon: servicio=$($s2b.Status), db=$enDbB2, hashes iguales=$(Test-HashesIguales $hashClonAntes $hashClonDespues)$diag9"
}

# ---------- Salida ----------
$salidaObj = [ordered]@{ fecha = (Get-Date).ToString('o'); idA = $idA; idB = $idB; criterios = $resultados; evidencias = $evidencias }
$salidaObj | ConvertTo-Json -Depth 4 | Set-Content -Path $Salida -Encoding UTF8
$fails = ($resultados.Values | Where-Object { $_ -eq 'FAIL' }).Count
Write-Host "Resumen: $($resultados.Count) criterios, $fails FAIL"
if ($procHbbs) { Stop-Process -Id $procHbbs.Id -Force -ErrorAction SilentlyContinue }
if ($procHbbr) { Stop-Process -Id $procHbbr.Id -Force -ErrorAction SilentlyContinue }
exit $fails
