<div align="center">

# 🖥️ TechAlliance Remoto (TARemoto)

![Version](https://img.shields.io/badge/versión-1.5.5--ta.1-blue)
![Plataforma](https://img.shields.io/badge/plataforma-Windows-lightgrey)
![Base](https://img.shields.io/badge/base-RustDesk%201.5.5-orange)
![Licencia](https://img.shields.io/badge/licencia-AGPL--3.0-red)

**El cliente de asistencia remota de TechAlliance S.R.L.: un fork renombrado de RustDesk que convive con el RustDesk que el cliente ya usa, sin pisarlo.**

</div>

---

<div align="center">

[Por qué existe](#-por-qué-existe) · [Funcionalidades](#-funcionalidades) · [Instalación](#-instalación) · [Bajo el capó](#-bajo-el-capó) · [Privacidad](#-privacidad) · [Roadmap](#-roadmap)

</div>

## 🎯 Por qué existe

RustDesk —como AnyDesk o TeamViewer— admite **una sola instalación por equipo**: un servicio, una configuración, un ID. Cuando una empresa ya usa RustDesk por su cuenta (con el servidor público o con otro proveedor) y TechAlliance instala el suyo apuntando a su propio servidor, **una de las dos configuraciones pisa a la otra** y alguien se queda sin asistencia.

> La solución no es otro servidor ni otro protocolo: es **otro programa**. TARemoto es el mismo RustDesk 1.5.5 de código abierto, renombrado de raíz —otro servicio Windows, otra carpeta de configuración, otra identidad (ID propio), otro directorio de instalación— y compilado con el servidor propio de TechAlliance como destino forzado. Se instala **al lado** del RustDesk del cliente y ninguno de los dos se entera de que el otro existe.

Si el RustDesk presente es el que instaló TechAlliance, el instalador del clon lo reemplaza; si es de otro prestador, no lo toca y el clon va en paralelo. La regla completa está en [`tools/Instalar-TARemoto.ps1`](tools/Instalar-TARemoto.ps1).

## ✨ Funcionalidades

- 🔑 **Acceso desatendido** con contraseña permanente de flota (preset compilado, hasheado; nunca en el repo).
- 🆔 **ID numérico propio**, independiente del RustDesk vainilla de la misma PC (no se deriva de la MAC: nace aleatorio para no chocar con el ID del otro).
- 🛰️ **Servidor forzado por compilación**: rendezvous, relay y API apuntan siempre al servidor propio; el usuario no puede re-apuntarlo y una sesión remota tampoco (`allow-remote-config-modification = N`).
- 🚫 **Sin auto-update de upstream** y sin escuchas locales (acceso directo y discovery LAN desactivados): las actualizaciones llegan por el circuito de distribución de TechAlliance, con hashes verificados.
- 🪟 **Servicio Windows propio** (`TARemoto`), con captura de pantalla de login y prompts UAC en secure desktop, como el original.
- 📦 Todo lo que ya trae RustDesk: transferencia de archivos, portapapeles, chat, audio, multi-monitor, impresión remota, terminal, túneles TCP, grabación de sesión y 2FA de conexión.

## 📥 Instalación

La distribución a la flota se hace con el instalador silencioso y su manifiesto de hashes (SHA-256) publicado por TechAlliance:

```powershell
powershell -ExecutionPolicy Bypass -File Instalar-TARemoto.ps1
```

El script detecta el caso (reemplazo / paralelo / instalación nueva), instala el servicio y deja el resultado —incluido el ID del clon— en `Resultado-TARemoto.json`.

## 🔧 Bajo el capó

Fork de [`rustdesk/rustdesk`](https://github.com/rustdesk/rustdesk) **1.5.5** + [`hbb_common`](https://github.com/emanuelvittar/hbb_common) (también fork). El renombrado es superficial a propósito y está inventariado en [`PARCHES.md`](PARCHES.md):

- `APP_NAME` por defecto = `TARemoto` en `hbb_common` → de ahí derivan servicio, config (`%APPDATA%\TARemoto`), identidad (`TARemoto.toml`), pipes IPC, directorio de instalación y deep-link `taremoto://`.
- `gen_id()` aleatorio (plan B de identidad) en `hbb_common`.
- `apply_taremoto_forced_settings()` en `src/common.rs`: settings forzados compilados (servidor, clave pública del servidor propio, API, bloqueos). Los overrides por `option_env!` existen solo para el laboratorio de coexistencia (build de banco contra un hbbs local); el build de release no los define.
- Build clásico (variante sciter, solo cargo) para Windows x64 en GitHub Actions con los mismos pins de toolchain que upstream (Rust 1.75, vcpkg x64-windows-static). Ver [`.github/workflows/taremoto-build.yml`](.github/workflows/taremoto-build.yml).
- Laboratorio de coexistencia automatizado (criterios E1-1…E1-9) en [`.github/workflows/taremoto-lab.yml`](.github/workflows/taremoto-lab.yml) y [`tools/lab/`](tools/lab/).

## 🔒 Privacidad

- El clon solo habla con el servidor de TechAlliance (rendezvous/relay forzados por compilación). Nunca con la red pública de RustDesk.
- La contraseña permanente de flota **no está en este repositorio**: entra al build como secreto de CI y queda compilada como hash con salt (formato preset de upstream). La clave que sí está en el código es la **pública** del servidor, que es pública por diseño (es la que valida la identidad del servidor).
- Sin telemetría agregada: el código es el de upstream más los parches listados en `PARCHES.md`.

## 🗺️ Roadmap

- [x] Etapa 0 — Diseño y factibilidad (renombrado verificado en el código).
- [ ] Etapa 1 — Laboratorio de coexistencia E1-1…E1-9.
- [ ] Etapa 2 — Integración con el Agente de Soporte y el ERP (campo `taremoto_id`, kit con manifiesto).
- [ ] Etapa 3 — Piloto en flota.
- [ ] Etapa 4 — Despliegue general.
- [ ] Etapa 5 — Modo atendido portable tipo QuickSupport, controlador propio, cliente web.

## 📜 Licencia

**GNU AGPL-3.0**, la misma del proyecto original (ver `LICENCE`). TARemoto es un trabajo derivado de RustDesk; el código fuente completo de esta versión modificada es este repositorio. No es un producto de Purslane Tech y no usa las marcas de RustDesk más allá de la atribución que exige la licencia.

---

<div align="center">

**TechAlliance S.R.L.** — Infraestructura IT para PyMEs del NOA argentino.

</div>
