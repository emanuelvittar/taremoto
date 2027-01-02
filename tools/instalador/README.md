# Instalador EXE autocontenido de TARemoto (T5)

Un solo `.exe` por arquitectura que el usuario ejecuta y hace todo
solo: pide elevación (UAC), muestra el avance por fases y deja el
resultado en pantalla (éxito con el ID, o el error en texto copiable).
Es el entregable manual de TARemoto en Descargas del ERP
(`win64-instalador` / `win32-instalador`).

## Piezas

- `InstaladorTARemoto.cs` — el instalador (C# WinForms, .NET
  Framework 4.6.2: de fábrica en Server 2016 / Win10 / Win11).
  Embebe como recursos el payload de la arquitectura
  (`TARemoto.exe` + `sciter.dll`, los binarios FIRMADOS de los kits)
  y el motor `../Instalar-TARemoto.ps1` byte a byte; lo extrae a
  `%ProgramData%\TechAlliance\TARemoto-Setup`, lo corre como proceso
  hijo oculto y sigue las fases por hitos observables (copia del exe
  en Program Files → servicio `TARemoto` Running → `Resultado-TARemoto.json`).
  Con el argumento `/prueba` corre el mismo flujo sin GUI y deja
  `instalador-resultado.log` junto al exe (modo laboratorio).
  Endurecimiento T8 (F3, 02/01/2027): antes de extraer fija en la
  carpeta de setup una ACL sin herencia solo para SYSTEM y
  Administradores (si la ruta preexiste como enlace, la recrea) y la
  relee abortando si un SID no privilegiado conserva escritura; tras
  extraer verifica el SHA-256 de los tres archivos contra los
  valores esperados compilados y aborta antes de ejecutar nada si
  alguno difiere.
- `InstaladorTARemoto.csproj` — proyecto SDK-style; exige
  `-p:PayloadDir=<dir>` y `-p:PlatformTarget=x64|x86`. Compilar cada
  arquitectura con su propio `BaseIntermediateOutputPath` (con el
  `obj/` compartido, MSBuild reutiliza la salida de la primera).
- `app.manifest` — `requireAdministrator` (la elevación la pide
  Windows al doble clic, como cualquier instalador).
- `taremoto.ico` — icono TechAlliance del exe.
- `build-instalador.sh` — build de producción local: payload desde
  los kits publicados de `dist/`, firma con la CA propia.
- `lab-instalador-test.ps1` — laboratorio en Windows limpio (CI):
  S1 instalación nueva, S2 reemplazo (vainilla con config de
  producción, detenido), S3 paralelo (vainilla con config ajena,
  intacto), S4 payload alterado (un byte: el motor T7 aborta sin
  instalar nada) y S5 carpeta de setup pre-plantada con ACL débil
  (el instalador T8 la endurece, reemplaza el script plantado e
  instala). Lo corre `.github/workflows/taremoto-instalador-lab.yml`
  con el payload de banco (127.0.0.1 + hbbs local desechable); nunca
  contra micro-01 ni la flota.

La lógica de instalación NO vive acá: es `Instalar-TARemoto.ps1`,
el mismo motor probado de la flota. La vía del Agente de Soporte
(script sellado de la Cola) no usa este exe y no cambia.

<!-- retrigger lab F3/F4: la corrida 53300997060 quedo trabada en build-payload (gh run download sin progreso tras completar el job x64 del build 53301034565); se re-dispara por push porque el token no puede cancelar ni despachar (403). -->
