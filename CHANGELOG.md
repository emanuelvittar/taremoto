# Changelog

Todos los cambios notables de TARemoto (fork TechAlliance de RustDesk) se documentan en este archivo.

El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.0.0/) y el versionado es `X.Y.Z-ta.N`, donde `X.Y.Z` es la versión de RustDesk de la que se deriva.

## [1.5.5-ta.1] — 2026-12-27

Primera versión del fork (Etapa 1-A: renombrado + build + laboratorio).

### Agregado

- Renombrado completo a **TARemoto** («TechAlliance Remoto»): `APP_NAME` propio, servicio Windows `TARemoto`, carpeta de config e identidad separadas, deep-link `taremoto://`, metadata winres y de bundle propias. Coexiste con el RustDesk vainilla de la misma PC.
- Settings forzados compilados: rendezvous/relay/API del servidor propio, clave pública del servidor, modificación remota de config bloqueada, acceso directo y discovery LAN desactivados, auto-update de upstream desactivado.
- Contraseña permanente de flota como preset compilado (storage hasheado inyectado por CI desde un secreto; nunca en el repo), con cambio de contraseña deshabilitado.
- Instalador `tools/Instalar-TARemoto.ps1` con la regla de reemplazo/paralelo: si el RustDesk presente es el de TechAlliance se desinstala y queda el clon; si es de otro prestador no se toca y el clon va en paralelo. La identidad del clon se preserva entre reinstalaciones.
- Workflows de CI: build Windows x64 (`taremoto-build.yml`) y laboratorio de coexistencia E1-1…E1-9 contra hbbs de banco (`taremoto-lab.yml`).
- `PARCHES.md` con el inventario completo de divergencias respecto de upstream.

### Cambiado

- `Config::gen_id()` (en el fork de `hbb_common`): el ID inicial ya no se deriva de la MAC; nace aleatorio para no colisionar con el ID del RustDesk vainilla de la misma máquina contra el mismo servidor.

### Notas

- Base: RustDesk 1.5.5 (AGPL-3.0). Servidor: se reutiliza el hbbs/hbbr ya desplegado por TechAlliance, sin cambios.
- Variante compilada: cliente clásico (sciter) para Windows x64. El build x86 queda como objetivo anotado.
