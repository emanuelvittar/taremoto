# Mostrar-Resultado-TARemoto.ps1 - Envoltura MANUAL (para humanos) del
# instalador de TechAlliance Remoto (TARemoto).
#
# El instalador Instalar-TARemoto.ps1 es silencioso por diseno: esta
# pensado para correr desde el Agente de Soporte, sin nadie mirando, y
# su unico resultado es el archivo Resultado-TARemoto.json. En PC
# CECILIA (NDV, 28/12/2026) Ema lo corrio a mano y no vio NADA en
# pantalla. Esta envoltura existe para ese caso: muestra una ventana
# visible DURANTE la instalacion y el resultado al final.
#
# Esta envoltura NO modifica al instalador ni su comportamiento:
#   1. Si no corre como administrador, se relanza elevado (UAC).
#   2. Borra un Resultado-TARemoto.json previo, para que un resultado
#      viejo no se confunda con el de esta corrida.
#   3. Corre Instalar-TARemoto.ps1 tal cual, como proceso hijo
#      (silencioso), mientras la ventana muestra el avance por FASES.
#      Las fases se infieren de hitos REALES observables desde afuera:
#        - Copia del clon: el TARemoto.exe instalado en Program Files
#          aparece / se actualiza (fecha de escritura >= arranque).
#        - Servicio: el servicio TARemoto existe y esta Running.
#        - Verificacion: el instalador termina y deja su JSON.
#      La deteccion (fase 1) se da por terminada cuando se observa la
#      copia, porque el instalador detecta ANTES de copiar. No se
#      inventa ningun porcentaje: la barra avanza por fases cumplidas
#      y el paso actual queda destacado en la lista.
#   4. Al terminar lee Resultado-TARemoto.json:
#      - EXITO: cartel INSTALADO con la accion realizada (reemplazo /
#        paralelo / instalacion nueva) y el ID del clon.
#      - ERROR: el detalle completo en un area de texto de solo
#        lectura, SELECCIONABLE y COPIABLE (Ctrl+C), con el mensaje
#        del instalador, el codigo de salida y la ruta del JSON, para
#        pegarlo en un chat y depurarlo. Si el JSON no existe o esta
#        corrupto, el area muestra un mensaje comprensible con el
#        codigo de salida del instalador.
# La ventana queda abierta hasta que el usuario la cierra.
#
# Requisitos: Windows PowerShell 5.1 (Server 2016 / Win10 / Win11),
# WinForms (viene con Windows), sin dependencias nuevas.
# ASCII puro a proposito: PS 5.1 lee los .ps1 sin BOM como ANSI y
# rompe los caracteres no-ASCII (leccion del proyecto).

param([switch]$Elevado)

$ErrorActionPreference = 'Stop'
$DirKit = $PSScriptRoot
$Instalador = Join-Path $DirKit 'Instalar-TARemoto.ps1'
$ArchivoResultado = Join-Path $DirKit 'Resultado-TARemoto.json'
$ExeInstalado = Join-Path $env:ProgramFiles 'TARemoto\TARemoto.exe'

# --- 1) Elevacion ------------------------------------------------------
$identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identidad)
$esAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $esAdmin) {
    if ($Elevado) {
        Write-Host 'ERROR: se intento elevar y el proceso sigue sin permisos de administrador.'
        Write-Host 'Cierre esta ventana, haga clic derecho sobre Instalar-TARemoto-Manual.bat'
        Write-Host 'y elija "Ejecutar como administrador".'
        [void](Read-Host 'Presione Enter para cerrar')
        exit 1
    }
    Write-Host 'La instalacion necesita permisos de administrador.'
    Write-Host 'Se va a pedir la confirmacion de Windows (UAC)...'
    try {
        $argumentos = '-NoProfile -STA -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Elevado'
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argumentos -Verb RunAs | Out-Null
    } catch {
        Write-Host ''
        Write-Host 'ERROR: no se pudo elevar a administrador.'
        Write-Host $_.Exception.Message
        [void](Read-Host 'Presione Enter para cerrar')
        exit 1
    }
    exit 0
}

# --- 2) Ventana ---------------------------------------------------------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'TechAlliance Remoto - Instalacion'
$form.Size = New-Object System.Drawing.Size(580, 560)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false

$lblTitulo = New-Object System.Windows.Forms.Label
$lblTitulo.Text = 'TechAlliance Remoto (TARemoto)'
$lblTitulo.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$lblTitulo.Location = New-Object System.Drawing.Point(16, 12)
$lblTitulo.Size = New-Object System.Drawing.Size(540, 28)
$form.Controls.Add($lblTitulo)

$lblEstado = New-Object System.Windows.Forms.Label
$lblEstado.Text = 'Instalando...'
$lblEstado.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$lblEstado.Location = New-Object System.Drawing.Point(16, 44)
$lblEstado.Size = New-Object System.Drawing.Size(540, 26)
$form.Controls.Add($lblEstado)

$nombresFases = @(
    'Deteccion del RustDesk presente',
    'Copia del clon (TARemoto)',
    'Instalacion del servicio',
    'Verificacion del ID'
)
$lblFases = @()
for ($i = 0; $i -lt 4; $i++) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = '[    ]  ' + ($i + 1) + '. ' + $nombresFases[$i]
    $lbl.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $lbl.ForeColor = [System.Drawing.Color]::Gray
    $lbl.Location = New-Object System.Drawing.Point(20, (78 + $i * 24))
    $lbl.Size = New-Object System.Drawing.Size(520, 22)
    $form.Controls.Add($lbl)
    $lblFases += $lbl
}

$barra = New-Object System.Windows.Forms.ProgressBar
$barra.Minimum = 0
$barra.Maximum = 4
$barra.Value = 0
$barra.Style = 'Blocks'
$barra.Location = New-Object System.Drawing.Point(16, 178)
$barra.Size = New-Object System.Drawing.Size(532, 22)
$form.Controls.Add($barra)

$txtResultado = New-Object System.Windows.Forms.TextBox
$txtResultado.Multiline = $true
$txtResultado.ReadOnly = $true
$txtResultado.ScrollBars = 'Vertical'
$txtResultado.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$txtResultado.Location = New-Object System.Drawing.Point(16, 212)
$txtResultado.Size = New-Object System.Drawing.Size(532, 248)
$txtResultado.Text = 'Instalando TechAlliance Remoto...' + "`r`n" + 'No cierre esta ventana.'
$form.Controls.Add($txtResultado)

$btnCerrar = New-Object System.Windows.Forms.Button
$btnCerrar.Text = 'Cerrar'
$btnCerrar.Size = New-Object System.Drawing.Size(110, 30)
$btnCerrar.Location = New-Object System.Drawing.Point(438, 472)
$btnCerrar.Enabled = $false
$btnCerrar.Add_Click({ $form.Close() })
$form.Controls.Add($btnCerrar)

# --- 3) Estado de la corrida --------------------------------------------
$script:proc = $null
$script:codigoSalida = $null
$script:terminado = $false
$script:errorArranque = ''
$script:inicio = Get-Date
$script:faseDeteccionOk = $false
$script:faseCopiaOk = $false
$script:faseServicioOk = $false
$script:faseActual = 0

function Actualizar-Fases {
    $ok = @($script:faseDeteccionOk, $script:faseCopiaOk, $script:faseServicioOk, $script:terminado)
    $completas = 0
    for ($i = 0; $i -lt 4; $i++) {
        if ($ok[$i]) {
            $lblFases[$i].Text = '[OK]  ' + ($i + 1) + '. ' + $nombresFases[$i]
            $lblFases[$i].ForeColor = [System.Drawing.Color]::Green
            $lblFases[$i].Font = New-Object System.Drawing.Font('Segoe UI', 10)
            $completas++
        } elseif ($i -eq $script:faseActual -and -not $script:terminado) {
            $lblFases[$i].Text = '[>>]  ' + ($i + 1) + '. ' + $nombresFases[$i]
            $lblFases[$i].ForeColor = [System.Drawing.Color]::Black
            $lblFases[$i].Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
        } else {
            $lblFases[$i].Text = '[    ]  ' + ($i + 1) + '. ' + $nombresFases[$i]
            $lblFases[$i].ForeColor = [System.Drawing.Color]::Gray
            $lblFases[$i].Font = New-Object System.Drawing.Font('Segoe UI', 10)
        }
    }
    $barra.Value = $completas
    if (-not $script:terminado) {
        $lblEstado.Text = 'Instalando... paso ' + ($script:faseActual + 1) + ' de 4: ' + $nombresFases[$script:faseActual]
    }
}

function Finalizar($exito, $titulo, $texto, $color) {
    $script:terminado = $true
    if ($exito) {
        $script:faseDeteccionOk = $true
        $script:faseCopiaOk = $true
        $script:faseServicioOk = $true
    }
    $timer.Stop()
    $lblEstado.Text = $titulo
    $lblEstado.ForeColor = $color
    $txtResultado.Text = $texto
    $btnCerrar.Enabled = $true
    Actualizar-Fases
}

function Mostrar-ResultadoFinal {
    $nl = "`r`n"
    $resultado = $null
    if (Test-Path $ArchivoResultado) {
        try {
            $resultado = (Get-Content $ArchivoResultado -Raw) | ConvertFrom-Json
        } catch {
            $resultado = $null
        }
    }

    if ($null -eq $resultado) {
        $texto = 'ERROR - La instalacion NO se completo.' + $nl + $nl +
            'El instalador termino SIN dejar su archivo de resultado' + $nl +
            '(Resultado-TARemoto.json no existe o esta danado), asi que' + $nl +
            'NO se puede confirmar que la instalacion haya terminado bien.' + $nl + $nl +
            'Codigo de salida del instalador: ' + $script:codigoSalida + $nl +
            'Ruta esperada del resultado: ' + $ArchivoResultado + $nl + $nl +
            'Reintente la instalacion. Si el problema sigue, copie este' + $nl +
            'texto (Ctrl+C) y peguelo en el chat con TechAlliance.'
        Finalizar $false 'ERROR en la instalacion' $texto ([System.Drawing.Color]::Red)
        return
    }

    if ($resultado.error) {
        $texto = 'ERROR - La instalacion NO se completo.' + $nl + $nl +
            'Mensaje del instalador:' + $nl + $resultado.error + $nl + $nl +
            'Codigo de salida del instalador: ' + $script:codigoSalida + $nl +
            'Resultado completo (JSON): ' + $ArchivoResultado + $nl +
            'Equipo: ' + $resultado.equipo + $nl +
            'Accion intentada: ' + $resultado.accion + $nl + $nl +
            'Copie este texto (Ctrl+C) y peguelo en el chat con' + $nl +
            'TechAlliance para que lo revisen.'
        Finalizar $false 'ERROR en la instalacion' $texto ([System.Drawing.Color]::Red)
        return
    }

    $accionTexto = switch ($resultado.accion) {
        'reemplazo'         { 'Reemplazo: esta PC tenia el RustDesk instalado por TechAlliance; se desinstalo y quedo SOLO TechAlliance Remoto.' }
        'paralelo'          { 'Paralelo: esta PC tiene un RustDesk de OTRO prestador; NO se toco y sigue funcionando. TechAlliance Remoto quedo instalado en paralelo, con su propio ID.' }
        'instalacion-nueva' { 'Instalacion nueva: no habia ningun RustDesk en esta PC.' }
        default             { 'Accion realizada: ' + $resultado.accion }
    }
    $texto = 'INSTALADO - TechAlliance Remoto quedo instalado en este equipo.' + $nl + $nl +
        $accionTexto + $nl + $nl +
        'ID de TechAlliance Remoto de este equipo: ' + $resultado.idClon + $nl +
        'Servicio del clon: ' + $resultado.servicioClon + $nl +
        'Equipo: ' + $resultado.equipo
    if ($resultado.accion -eq 'paralelo' -and $resultado.idVainilla) {
        $texto += $nl + 'ID del RustDesk del otro prestador (sigue activo): ' + $resultado.idVainilla
    }
    $texto += $nl + $nl + 'Guarde el ID: es el numero que TechAlliance usa para' + $nl +
        'conectarse a este equipo.'
    Finalizar $true 'INSTALADO' $texto ([System.Drawing.Color]::Green)
}

# --- 4) Arranque del instalador (proceso hijo, silencioso) --------------
if (-not (Test-Path $Instalador)) {
    $script:errorArranque = 'No se encontro Instalar-TARemoto.ps1 en esta carpeta (' + $DirKit + '). El lanzador tiene que estar junto al resto del kit; vuelva a descargar el kit completo desde el ERP.'
} else {
    Remove-Item $ArchivoResultado -Force -ErrorAction SilentlyContinue
    try {
        $script:proc = Start-Process -FilePath 'powershell.exe' -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $Instalador + '"') -PassThru -WindowStyle Hidden
    } catch {
        $script:errorArranque = 'No se pudo ni siquiera lanzar el instalador. Detalle: ' + $_.Exception.Message
    }
}

# --- 5) Timer de seguimiento por hitos ----------------------------------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({
    if ($script:terminado) { return }

    if ($script:errorArranque) {
        $script:codigoSalida = '(sin ejecutar)'
        $texto = 'ERROR - La instalacion NO se completo.' + "`r`n" + "`r`n" +
            $script:errorArranque + "`r`n" + "`r`n" +
            'Copie este texto (Ctrl+C) y peguelo en el chat con TechAlliance.'
        Finalizar $false 'ERROR en la instalacion' $texto ([System.Drawing.Color]::Red)
        return
    }

    # Hitos observables (en orden: cada fase exige la anterior).
    if (-not $script:faseCopiaOk) {
        $script:faseActual = 0
        if (Test-Path $ExeInstalado) {
            try {
                $f = (Get-Item $ExeInstalado).LastWriteTime
                if ($f -ge $script:inicio.AddSeconds(-2)) { $script:faseCopiaOk = $true }
            } catch {}
        }
        if ($script:faseCopiaOk) {
            $script:faseDeteccionOk = $true
            $script:faseActual = 2
        }
    } elseif (-not $script:faseServicioOk) {
        $script:faseActual = 2
        $svc = Get-Service -Name 'TARemoto' -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') {
            $script:faseServicioOk = $true
            $script:faseActual = 3
        }
    } else {
        $script:faseActual = 3
    }

    if ($script:proc -and $script:proc.HasExited) {
        try { $script:codigoSalida = $script:proc.ExitCode } catch { $script:codigoSalida = '(desconocido)' }
        Mostrar-ResultadoFinal
        return
    }

    Actualizar-Fases
})

$form.Add_FormClosing({
    param($sender, $e)
    if (-not $script:terminado) {
        $e.Cancel = $true
        $lblEstado.Text = 'Espere a que termine la instalacion...'
    }
})

Actualizar-Fases
$timer.Start()
[void]$form.ShowDialog()
