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
# relay-server / key en RustDesk2.toml del perfil de servicio o de usuario),
# nunca por la sola presencia del programa.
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
    error        = ''
}

function Get-RustDeskConfigPaths {
    $paths = @()
    $svc = Join-Path $env:SystemRoot 'ServiceProfiles\LocalService\AppData\Roaming\RustDesk\RustDesk2.toml'
    if (Test-Path $svc) { $paths += $svc }
    foreach ($u in Get-ChildItem (Join-Path $env:SystemDrive 'Users') -Directory -ErrorAction SilentlyContinue) {
        $p = Join-Path $u.FullName 'AppData\Roaming\RustDesk\RustDesk2.toml'
        if (Test-Path $p) { $paths += $p }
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

function Remove-VanillaRustDesk {
    # Desinstala el RustDesk NUESTRO: servicio + programa. No toca configs de
    # TARemoto. Las configs del vainilla son de flota (reproducibles por kit).
    $instDir = Join-Path $env:ProgramFiles 'RustDesk'
    $exe = Join-Path $instDir 'rustdesk.exe'
    if (Test-Path $exe) {
        try { & $exe --uninstall-service 2>$null | Out-Null } catch {}
        Start-Sleep -Seconds 3
    }
    if (Get-ServiceSafe 'RustDesk') {
        try { Stop-Service -Name 'RustDesk' -Force -ErrorAction SilentlyContinue } catch {}
        & sc.exe delete 'RustDesk' | Out-Null
    }
    # Desinstalador registrado (si lo hay)
    $uninst = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
        Where-Object { $_.DisplayName -eq 'RustDesk' } | Select-Object -First 1
    if ($uninst -and $uninst.UninstallString) {
        $cmd = $uninst.UninstallString.Trim('"')
        if (Test-Path $cmd) { try { & $cmd --silent 2>$null | Out-Null } catch {} }
    }
    if (Test-Path $instDir) { Remove-Item $instDir -Recurse -Force -ErrorAction SilentlyContinue }
}

function Install-Clon {
    New-Item -ItemType Directory -Force -Path $DirInstClon | Out-Null
    Copy-Item (Join-Path $Paquete 'TARemoto.exe') $ExeClon -Force
    $dll = Join-Path $Paquete 'sciter.dll'
    if (Test-Path $dll) { Copy-Item $dll (Join-Path $DirInstClon 'sciter.dll') -Force }
    & $ExeClon --install-service | Out-Null
    $deadline = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Seconds 2
        $svc = Get-ServiceSafe 'TARemoto'
    } while ((-not $svc -or $svc.Status -ne 'Running') -and (Get-Date) -lt $deadline)
    if (-not $svc) { throw 'El servicio TARemoto no quedo instalado' }
    if ($svc.Status -ne 'Running') { throw "El servicio TARemoto no arranco (estado: $($svc.Status))" }
    $resultado.servicioClon = 'Running'
    $id = (& $ExeClon --get-id | Out-String).Trim()
    $resultado.idClon = $id
}

try {
    $svcVainilla = Get-ServiceSafe 'RustDesk'
    $exeVainilla = Join-Path (Join-Path $env:ProgramFiles 'RustDesk') 'rustdesk.exe'
    if ($svcVainilla -or (Test-Path $exeVainilla)) {
        if (Test-Path $exeVainilla) {
            try { $resultado.idVainilla = (& $exeVainilla --get-id | Out-String).Trim() } catch {}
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
