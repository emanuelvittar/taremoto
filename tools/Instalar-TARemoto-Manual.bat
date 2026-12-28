@echo off
rem =====================================================================
rem  Instalar-TARemoto-Manual.bat - Lanzador MANUAL de TARemoto.
rem
rem  DOBLE CLIC sobre este archivo para instalar TechAlliance Remoto
rem  viendo el proceso y el resultado en pantalla.
rem
rem  El instalador (Instalar-TARemoto.ps1) es silencioso por diseno
rem  (corre desde el Agente, sin nadie mirando). Este .bat solo delega
rem  en Mostrar-Resultado-TARemoto.ps1, que pide elevacion (UAC),
rem  corre el instalador tal cual y muestra una ventana con las fases
rem  de la instalacion y, al final, el resultado (INSTALADO o el
rem  error en texto seleccionable para copiar).
rem =====================================================================
setlocal
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Mostrar-Resultado-TARemoto.ps1"
endlocal
