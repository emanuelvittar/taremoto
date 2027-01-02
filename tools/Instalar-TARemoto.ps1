# Instalar-TARemoto.ps1 - Instalador del clon TechAlliance Remoto (TARemoto).
#
# Regla de coexistencia / reemplazo (definicion de Ema, 27/12/2026):
#   - Si el RustDesk presente en la PC apunta a NUESTRO servidor (micro-01):
#     es el instalado por TechAlliance -> el pase lo DESINSTALA y queda solo
#     el clon.
#   - Si el RustDesk presente apunta a OTRO servidor (publico u otro
#     prestador): NO se toca (ni config, ni servicio, ni contrasena) y el
#     clon se instala EN PARALELO, con su propio servicio/config/ID.
#   - Si no hay RustDesk: se instala solo el clon.
# La deteccion es por la CONFIGURACION existente (custom-rendezvous-server /
# relay-server / key en RustDesk2.toml de los perfiles de servicio o de
# usuario), nunca por la sola presencia del programa.
# OJO rutas (fix 27/12/2026, hallado en la prueba en Windows real de Tufi):
# RustDesk 1.5.5 guarda RustDesk2.toml en AppData\Roaming\RustDesk\config\,
# NO en la raiz de Roaming\RustDesk (versiones viejas). Se buscan AMBAS
# rutas, y tambien en los perfiles de servicio (systemprofile y
# NetworkService, ademas de LocalService): la config que manda es la del
# perfil bajo el que corre el servicio.
#
# La identidad del clon (TARemoto.toml en su carpeta de config) se PRESERVA
# siempre: este script nunca borra las carpetas de config de TARemoto, asi
# una reinstalacion recupera el mismo ID.
#
# Uso:
#   powershell -ExecutionPolicy Bypass -File Instalar-TARemoto.ps1 [-Paquete <dir>]
# Salida: Resultado-TARemoto.json junto al script (y en -ResultadoPath).

param(
    [string]$Paquete = $PSScriptRoot,
    [string]$ResultadoPath = (Join-Path $PSScriptRoot 'Resultado-TARemoto.json'),
    [ValidateSet('Auto', 'ForzarParalelo', 'ForzarReemplazo')]
    [string]$Modo = 'Auto'
)

$ErrorActionPreference = 'Stop'

# Verificacion de integridad del payload (T7, remediacion F4 de la
# auditoria de seguridad 20270102): este motor instala como servicio
# SYSTEM lo que haya en la carpeta del paquete, asi que ANTES de tocar
# nada comprueba que TARemoto.exe y sciter.dll sean byte a byte los
# binarios firmados por TechAlliance (pares SHA-256 por arquitectura,
# payload rev. 6). Si el par no coincide con ninguna arquitectura
# conocida, la instalacion ABORTA sin instalar nada y el error queda
# en el JSON de resultado (visible y copiable en la via manual).
# El laboratorio de CI parcha estos valores en su copia con los
# hashes de su payload de banco; en produccion valen estos.
$PayloadFirmado = @(
    @{ Arq = 'x64'; Exe = '7be739bf2a44d8227c2506a0bf82799e58a063ab48a308b295a905e43f612074'; Dll = '4d97528e157c55ef1fabe9e37a9697116ab66660d7da6163f90a3a7abf80dd56' },
    @{ Arq = 'x86'; Exe = 'dc1c350a5c4bc65d227503080da48b7aa8f643c1e4d6bc026b2fa3e490fca1af'; Dll = '285f3e6a051a7c61845cd7e4d2120781b6bdf411239f70a85c65b38a52d38f28' }
)

function Get-Sha256Archivo($ruta) {
    # SHA-256 con .NET directamente, sin depender del cmdlet
    # Get-FileHash: en el runner del laboratorio (y potencialmente
    # en sesiones powershell.exe con autoload restringido) ese
    # cmdlet no se resolvio y el motor moria antes de verificar.
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::OpenRead($ruta)
    try {
        $hash = $sha.ComputeHash($fs)
    } finally {
        $fs.Close()
        $sha.Dispose()
    }
    return ([BitConverter]::ToString($hash) -replace '-', '').ToLower()
}

function Test-PayloadIntegro {
    $exe = Join-Path $Paquete 'TARemoto.exe'
    $dll = Join-Path $Paquete 'sciter.dll'
    if (-not (Test-Path $exe)) { throw "ERROR DE INTEGRIDAD DEL PAQUETE: falta TARemoto.exe en $Paquete. Instalacion abortada: no se instalo nada. Vuelva a descargar el kit desde el ERP de TechAlliance." }
    if (-not (Test-Path $dll)) { throw "ERROR DE INTEGRIDAD DEL PAQUETE: falta sciter.dll en $Paquete. Instalacion abortada: no se instalo nada. Vuelva a descargar el kit desde el ERP de TechAlliance." }
    $hExe = Get-Sha256Archivo $exe
    $hDll = Get-Sha256Archivo $dll
    foreach ($p in $PayloadFirmado) {
        if ($hExe -eq $p.Exe -and $hDll -eq $p.Dll) {
            Write-Host "[INSTALADOR] Payload verificado por hash (arquitectura $($p.Arq))"
            return $p.Arq
        }
    }
    throw "ERROR DE INTEGRIDAD DEL PAQUETE: TARemoto.exe y/o sciter.dll no coinciden con los binarios firmados por TechAlliance (TARemoto.exe SHA256=$hExe; sciter.dll SHA256=$hDll). Instalacion abortada: no se instalo nada. Vuelva a descargar el kit desde el ERP de TechAlliance."
}

$NuestroServidor = '159.112.178.92'
$NuestraKey = 'wd4KriLB1g6EQh990jVt7uPTbsACcUToqRizsP7jOU0='
$DirInstClon = Join-Path $env:ProgramFiles 'TARemoto'
$ExeClon = Join-Path $DirInstClon 'TARemoto.exe'

$resultado = [ordered]@{
    equipo       = $env:COMPUTERNAME
    fecha        = (Get-Date).ToString('o')
    deteccion    = 'sin-rustdesk'
    accion       = ''
    idVainilla   = ''
    idClon       = ''
    servicioClon = ''
    payloadArq   = ''
    error        = ''
}

function Get-RustDeskConfigPaths {
    # Busca RustDesk2.toml en las dos rutas conocidas (raiz de Roaming\
    # RustDesk y subcarpeta config\, que es la de 1.5.5) sobre: perfiles de
    # servicio (LocalService, NetworkService, systemprofile en System32 y
    # SysWOW64) y todos los perfiles de usuario.
    $rel = @(
        'AppData\Roaming\RustDesk\RustDesk2.toml',
        'AppData\Roaming\RustDesk\config\RustDesk2.toml'
    )
    $bases = @(
        (Join-Path $env:SystemRoot 'ServiceProfiles\LocalService'),
        (Join-Path $env:SystemRoot 'ServiceProfiles\NetworkService'),
        (Join-Path $env:SystemRoot 'System32\config\systemprofile'),
        (Join-Path $env:SystemRoot 'SysWOW64\config\systemprofile')
    )
    foreach ($u in Get-ChildItem (Join-Path $env:SystemDrive 'Users') -Directory -ErrorAction SilentlyContinue) {
        $bases += $u.FullName
    }
    $paths = @()
    foreach ($b in $bases) {
        foreach ($r in $rel) {
            $p = Join-Path $b $r
            if (Test-Path $p) { $paths += $p }
        }
    }
    return $paths
}

function Test-EsNuestroRustDesk {
    foreach ($p in Get-RustDeskConfigPaths) {
        $txt = Get-Content $p -Raw -ErrorAction SilentlyContinue
        if ($txt -match [regex]::Escape($NuestroServidor) -or $txt -match [regex]::Escape($NuestraKey)) {
            return $true
        }
    }
    return $false
}

function Get-ServiceSafe($name) {
    return Get-Service -Name $name -ErrorAction SilentlyContinue
}

# Invocacion externa CON timeout (iteracion 2 del cierre del lab): las
# llamadas & exe --install-service / --get-id / --uninstall-service no
# tenian limite; si el binario espera IPC o una ventana, el llamador
# quedaba colgado para siempre. Al vencer, se mata el proceso y el
# llamador decide (throw con causa declarada).
function Invoke-ConTimeout($FilePath, $Arguments, $TimeoutSec, $Etiqueta) {
    $tag = [Guid]::NewGuid().ToString('N')
    $outF = Join-Path $env:TEMP "ict-$tag-out.txt"
    $errF = Join-Path $env:TEMP "ict-$tag-err.txt"
    Write-Host "[INSTALADOR] $Etiqueta (timeout $TimeoutSec s)"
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

function Remove-VanillaRustDesk {
    # Desinstala el RustDesk NUESTRO: servicio + programa. No toca configs de
    # TARemoto. Las configs del vainilla son de flota (reproducibles por kit).
    $instDir = Join-Path $env:ProgramFiles 'RustDesk'
    $exe = Join-Path $instDir 'rustdesk.exe'
    if (Test-Path $exe) {
        try { [void](Invoke-ConTimeout $exe '--uninstall-service' 60 'Vainilla --uninstall-service') } catch {}
        Start-Sleep -Seconds 3
    }
    if (Get-ServiceSafe 'RustDesk') {
        try { Stop-Service -Name 'RustDesk' -Force -ErrorAction SilentlyContinue } catch {}
        & sc.exe delete 'RustDesk' | Out-Null
    }
    # Desinstalador registrado (si lo hay). OJO (fix T2, hallado en la
    # primera migracion real, YAMIL 27/12/2026): el UninstallString de
    # RustDesk viene como "<ruta>\rustdesk.exe" --uninstall; el Trim de
    # comillas dejaba una comilla intermedia, Test-Path lanzaba
    # ArgumentException ("Caracteres no validos en la ruta") y con
    # ErrorActionPreference=Stop eso MATABA al instalador a mitad de la
    # baja del vainilla. Ahora: se extrae la ruta del .exe por regex y
    # todo el paso va en try/catch (es best-effort por diseno: el
    # servicio ya se desinstalo y el directorio se borra despues).
    try {
        $uninst = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
            Where-Object { $_.DisplayName -eq 'RustDesk' } | Select-Object -First 1
        if ($uninst -and $uninst.UninstallString) {
            $cmd = ([string]$uninst.UninstallString).Trim()
            if ($cmd -match '^"([^"]+)"') { $cmd = $Matches[1] }
            elseif ($cmd -match '^(.*\.exe)') { $cmd = $Matches[1] }
            Write-Host "[INSTALADOR] Desinstalador registrado del vainilla: $cmd"
            if ($cmd -and (Test-Path -LiteralPath $cmd)) {
                [void](Invoke-ConTimeout $cmd '--silent' 120 'Desinstalador registrado del vainilla')
            }
        }
    } catch {
        Write-Host "[INSTALADOR] Desinstalador registrado omitido: $($_.Exception.Message)"
    }
    # Cierre de procesos del vainilla (fix T6, hallado en el lab del
    # instalador EXE, escenario S2): si queda un rustdesk.exe vivo
    # desde este directorio (el tray de la sesion interactiva o un
    # --server residual tras borrar el servicio), el .exe queda
    # bloqueado y el Remove-Item deja la carpeta atras: el servicio
    # se iba pero "RustDesk nuestro eliminado" quedaba a medias. Se
    # cierran SOLO los procesos cuyo ejecutable es el de este dir
    # (un RustDesk portable o de otra ruta no se toca; y esta funcion
    # solo corre en la ruta de reemplazo, nunca en la de paralelo).
    try {
        Get-CimInstance Win32_Process -Filter "Name='rustdesk.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($instDir, [System.StringComparison]::OrdinalIgnoreCase) } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 2
    } catch {}
    if (Test-Path $instDir) { Remove-Item $instDir -Recurse -Force -ErrorAction SilentlyContinue }
}

function Stop-ClonPrevio {
    # Actualizacion sobre un clon ya instalado (fix T3, hallado al
    # propagar la rev. 4 con branding, 27/12/2026): si el servicio
    # TARemoto esta corriendo, su .exe queda bloqueado y el Copy-Item de
    # Install-Clon muere con "esta siendo utilizado en otro proceso".
    # Se detiene el servicio y se cierran los procesos del clon ANTES de
    # copiar; la identidad (config) no se toca, asi el clon recupera el
    # mismo ID al reinstalar el servicio.
    $svc = Get-ServiceSafe 'TARemoto'
    if ($svc -and $svc.Status -ne 'Stopped') {
        Write-Host '[INSTALADOR] Clon ya instalado: deteniendo su servicio para actualizar'
        try { Stop-Service -Name 'TARemoto' -Force -ErrorAction SilentlyContinue } catch {}
        Start-Sleep -Seconds 3
    }
    Get-Process -Name 'TARemoto' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch {}
    }
    Start-Sleep -Seconds 2
}

function Install-Clon {
    Stop-ClonPrevio
    New-Item -ItemType Directory -Force -Path $DirInstClon | Out-Null
    Copy-Item (Join-Path $Paquete 'TARemoto.exe') $ExeClon -Force
    $dll = Join-Path $Paquete 'sciter.dll'
    if (Test-Path $dll) { Copy-Item $dll (Join-Path $DirInstClon 'sciter.dll') -Force }
    $rSvc = Invoke-ConTimeout $ExeClon '--install-service' 120 'Clon --install-service'
    if ($rSvc.TimedOut) { throw 'Timeout de 120 s en TARemoto --install-service' }
    $deadline = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Seconds 2
        $svc = Get-ServiceSafe 'TARemoto'
    } while ((-not $svc -or $svc.Status -ne 'Running') -and (Get-Date) -lt $deadline)
    if (-not $svc) { throw 'El servicio TARemoto no quedo instalado' }
    if ($svc.Status -ne 'Running') { throw "El servicio TARemoto no arranco (estado: $($svc.Status))" }
    $resultado.servicioClon = 'Running'
    $rId = Invoke-ConTimeout $ExeClon '--get-id' 60 'Clon --get-id'
    if ($rId.TimedOut) { throw 'Timeout de 60 s en TARemoto --get-id' }
    $resultado.idClon = $rId.Output
}

try {
    # T7/F4: la integridad del payload se verifica PRIMERO, antes de
    # detectar, desinstalar o copiar cualquier cosa.
    $resultado.payloadArq = Test-PayloadIntegro
    $svcVainilla = Get-ServiceSafe 'RustDesk'
    $exeVainilla = Join-Path (Join-Path $env:ProgramFiles 'RustDesk') 'rustdesk.exe'
    if ($svcVainilla -or (Test-Path $exeVainilla)) {
        if (Test-Path $exeVainilla) {
            try { $resultado.idVainilla = (Invoke-ConTimeout $exeVainilla '--get-id' 60 'Vainilla --get-id').Output } catch {}
        }
        $esNuestro = Test-EsNuestroRustDesk
        if ($esNuestro) { $resultado.deteccion = 'nuestro' } else { $resultado.deteccion = 'otro-prestador' }
    }

    $debeReemplazar = ($Modo -eq 'ForzarReemplazo') -or ($Modo -eq 'Auto' -and $resultado.deteccion -eq 'nuestro')
    if ($debeReemplazar) {
        Remove-VanillaRustDesk
        $resultado.accion = 'reemplazo'
    } elseif ($resultado.deteccion -eq 'otro-prestador' -or $Modo -eq 'ForzarParalelo') {
        $resultado.accion = 'paralelo'
    } else {
        $resultado.accion = 'instalacion-nueva'
    }

    Install-Clon
    if ($resultado.accion -eq 'paralelo' -and $resultado.idVainilla -and $resultado.idClon -eq $resultado.idVainilla) {
        throw 'El ID del clon coincide con el del vainilla: identidad no separada'
    }
} catch {
    $resultado.error = $_.Exception.Message
}

$resultado | ConvertTo-Json | Set-Content -Path $ResultadoPath -Encoding UTF8
Write-Host ($resultado | ConvertTo-Json)
if ($resultado.error) { exit 1 }
