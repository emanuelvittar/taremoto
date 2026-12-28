# PARCHES.md — Inventario de divergencias del fork TARemoto

Base: `rustdesk/rustdesk` **1.5.5** (master al momento del fork) +
`rustdesk/hbb_common` en el commit que fija el submódulo de 1.5.5
(`4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae`).

Este inventario es la lista completa de cambios respecto de upstream. Si un
cambio no está acá, no debería estar en el código. Mantenerlo al día es lo
que hace barato el merge de futuras versiones de RustDesk.

## En `hbb_common` (repo fork `emanuelvittar/hbb_common`, rama `main`)

| # | Archivo | Cambio | Motivo |
|---|---|---|---|
| H1 | `src/config.rs` (`APP_NAME`, línea ~71) | Valor por defecto de la global `APP_NAME`: `"RustDesk"` → `"TARemoto"` | Es el renombrado raíz: de `APP_NAME` derivan carpeta de config, archivo de identidad, logs, pipes IPC, nombre del servicio Windows, directorio de instalación y esquema de deep-link (`taremoto://`). Con otro valor, `is_custom_client()` da verdadero, igual que en los clientes custom de upstream. |
| H2 | `src/config.rs` (`Config::gen_id`, desktop) | El ID inicial ya **no** se deriva de la MAC (`get_auto_id`): se genera aleatorio en `1_000_000_000..2_000_000_000` (el mismo rango de `update_id()`) | El ID derivado de MAC es determinista por máquina: el RustDesk vainilla de la misma PC, contra el mismo hbbs, nace con **el mismo número** y distinta PK. Con ID aleatorio el clon nunca colisiona. `get_auto_id()` queda intacto para cualquier otro uso. La identidad persistida no cambia: `gen_id()` solo corre si el `id` guardado está vacío. |

## En el repo principal (este repo)

| # | Archivo | Cambio | Motivo |
|---|---|---|---|
| P1 | `src/common.rs` | Nueva función `apply_taremoto_forced_settings()`, llamada al final de `load_custom_client()` | Settings forzados compilados (ver tabla de abajo). Pisa cualquier valor de disco en cada arranque. |
| P2 | `src/main.rs` | Llamada a `common::apply_taremoto_forced_settings()` al inicio de `main()` (binario no-Flutter), antes de `handle_service_control()` | Que también el modo servicio SCM —que no pasa por `core_main`— nazca con los settings forzados. Idempotente (inserciones en mapas). |
| P3 | `Cargo.toml` `[package.metadata.winres]` | `ProductName`/`FileDescription` = "TechAlliance Remoto", `OriginalFilename` = `TARemoto.exe`, copyright TechAlliance S.R.L. con atribución AGPL | Es lo que ven UAC, el Administrador de tareas y los antivirus: parte del renombrado, no cosmética. |
| P4 | `Cargo.toml` `[package.metadata.bundle]` | `name = "TARemoto"`, `identifier = "com.techalliance.taremoto"` | Que ningún instalador/bundle trate al clon como la misma aplicación que el vainilla. |

## Settings forzados por `apply_taremoto_forced_settings()` (P1)

| Mapa | Clave | Valor | Motivo |
|---|---|---|---|
| `OVERWRITE_SETTINGS` | `custom-rendezvous-server` | `159.112.178.92` (o `option_env!("TAREMOTO_RENDEZVOUS_SERVER")` solo en build de laboratorio) | Siempre el hbbs propio; nunca la red pública |
| `OVERWRITE_SETTINGS` | `relay-server` | el mismo | Relay forzado, como opera la flota |
| `OVERWRITE_SETTINGS` | `key` | clave **pública** del hbbs propio (o `option_env!("TAREMOTO_SERVER_KEY")` en lab) | Sin esto hay «key mismatch» contra el servidor propio |
| `OVERWRITE_SETTINGS` | `api-server` | `http://159.112.178.92:21114` (u override de lab) | El clon figura en la misma API/libreta que usa el ERP |
| `OVERWRITE_SETTINGS` | `allow-remote-config-modification` | `N` | Una sesión remota no puede re-apuntar el clon |
| `OVERWRITE_SETTINGS` | `direct-server` | `N` | Sin escucha local de acceso directo (puerto 21118): evita contención con el vainilla |
| `OVERWRITE_SETTINGS` | `enable-lan-discovery` | `N` | Sin discovery LAN (21119): idem |
| `OVERWRITE_SETTINGS` | `allow-auto-update` | `N` | Las actualizaciones van por el circuito de distribución de TechAlliance |
| `OVERWRITE_LOCAL_SETTINGS` | `enable-check-update` | `N` | Idem |
| `BUILTIN_SETTINGS` | `disable-change-permanent-password` | `Y` | La contraseña permanente es la preset de flota y no se cambia desde la app |
| `HARD_SETTINGS` | `password` / `salt` | `option_env!("TAREMOTO_PRESET_PASSWORD_STORAGE")` / `..._SALT"`, solo si el build los define | Preset de contraseña permanente en el formato de upstream: storage = `"00" + base64(SHA256(password ‖ salt))`. El secreto entra por CI (secret de Actions) y **jamás** está en el repo. Si el build no lo define, el clon queda sin preset (la contraseña se fija por instalador, como en los kits actuales). |

## Branding TechAlliance (aprobado por Ema el 27/12/2026, «Avanza con todo»)

Solo recursos, textos y colores: `APP_NAME` (`TARemoto`) intacto — cero impacto en IDs, rutas de config ni coexistencia. Paleta muestreada del logo oficial: azul `#2A54A4`, magenta `#C6197C`, magenta vivo `#CD1687`. Diseño y maquetas aprobadas en `branding/` del workspace (BRANDING.md).

| # | Archivo | Cambio | Motivo |
|---|---|---|---|
| B1 | `res/icon.ico`, `res/tray-icon.ico`, `res/icon.png`, `res/mac-icon.png`, `res/128x128.png`, `res/128x128@2x.png`, `res/64x64.png`, `res/32x32.png`, `flutter/assets/icon.svg` | Icono de la app reemplazado por el monograma oficial de TechAlliance (pastilla blanca con filete azul; multirresolución 16–1024 generado desde el logo, sin redibujar) | Identidad visual propia en ejecutable, bandeja, accesos directos y launcher Android |
| B2 | `res/logo.svg`, `res/logo-header.svg` | Logo de la UI reemplazado por el monograma / logo completo «TECH ALLIANCE» (PNG oficial embebido en SVG, sin redibujar) | Marca TechAlliance en las superficies que muestran el logo |
| B3 | `src/ui/common.css`, `src/ui/ab.tis`, `src/ui/msgbox.tis`, `src/ui/index.tis`, `src/ui/header.tis` | Acentos sciter con la paleta: `var(button)` → `#C6197C` (magenta = acción principal, p. ej. Conectar), `var(accent)` → `#2A54A4` (azul = identidad/estados), fondo del cuadro About → `#2A54A4`, nombre visible «TechAlliance Remoto» en el menú y título del About (solo display; `get_app_name()` y el esquema `taremoto://` no cambian) | Cosmética de marca en la UI clásica sin tocar lógica |

## Android (app controladora Flutter)

| # | Archivo | Cambio | Motivo |
|---|---|---|---|
| A1 | `flutter/android/app/build.gradle` (namespace/applicationId), `flutter/android/app/src/{main,debug,profile}/AndroidManifest.xml` (package), 17 clases en `flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/` → `com/techalliance/taremoto/`, `flutter/android/app/src/main/kotlin/ffi.kt` (import) | Package propio **`com.techalliance.taremoto`** | El patrón de cliente custom que documenta el `AGENTS.md` de upstream (las clases Kotlin salen de `com.carriez.flutter_hbb`; solo el package `ffi` conserva su nombre y los nativos JNI ya cuelgan de `ffi.FFI`). Sin esto, el APK del clon **no puede convivir** con la app RustDesk vainilla en el mismo teléfono (mismo applicationId, distinta firma: Android rechaza la instalación) — es el equivalente Android del renombrado raíz de Windows (H1/P4). `KeyboardKeyEventMapper.kt` declara `package hbb;` y solo se movió de carpeta. |
| A2 | `flutter/android/app/build.gradle` | `minSdkVersion` 22 → **31** | Pedido de Ema: la app es para **Android 12 en adelante**. `targetSdkVersion`/`compileSdkVersion` 36 intactos. Compila sin tocar nada más del flujo de upstream (verificado en CI). |
| A3 | `flutter/android/app/src/main/AndroidManifest.xml` | Label visible `RustDesk` → **`TechAlliance Remoto`**, label del InputService → `TechAlliance Remoto Input`, scheme de deep-link `rustdesk` → **`taremoto`**, acción `DEBUG_BOOT_COMPLETED` al package nuevo | Nombre y deep-link propios, coherentes con el resto del clon (en escritorio el esquema sale de `APP_NAME`); con el scheme viejo, un enlace `rustdesk://` en un teléfono con las dos apps abriría el selector y podría caer en el vainilla. |
| A4 | `flutter/android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png`, `ic_launcher_round.png`, `ic_launcher_foreground.png`, `ic_stat_logo.png` | Iconos generados desde el branding aprobado (icono-app-1024 y simbolo-techalliance): pastilla para el launcher clásico/redondo, monograma al 66% sobre transparente para el adaptive (fondo `@color/ic_launcher_background` = blanco, ya estaba) y silueta blanca del monograma para el icono de notificación | B1 solo había cubierto `flutter/assets/icon.svg` (icono in-app); el launcher de Android usa los mipmaps, que seguían siendo los de RustDesk. Verificado visualmente sobre el APK final. |

## Herramientas (`tools/`)

| # | Archivo | Cambio | Motivo |
|---|---|---|---|
| T1 | `tools/Instalar-TARemoto.ps1` (`Get-RustDeskConfigPaths`) | Fix de detección (27/12/2026): busca `RustDesk2.toml` en **ambas** rutas (`AppData\Roaming\RustDesk\` y `AppData\Roaming\RustDesk\config\`) y en **todos** los perfiles base relevantes: usuarios, `ServiceProfiles\LocalService`, `ServiceProfiles\NetworkService` y `systemprofile` (`System32\config` y `SysWOW64\config`) | Hallado en la prueba en Windows real (servidor Galería Tufi, 27/12/2026): RustDesk 1.5.5 guarda `RustDesk2.toml` en la subcarpeta `config\`, así que la detección original —que solo miraba la raíz de `Roaming\RustDesk` en LocalService y usuarios— no encontraba la config del servicio y clasificaba un RustDesk **nuestro** como «otro prestador» (paralelo en vez de reemplazo). La config que manda es la del perfil bajo el que corre el servicio. Script en ASCII puro, sintaxis validada con parser de PowerShell (0 errores). |
| T2 | `tools/Instalar-TARemoto.ps1` (`Remove-VanillaRustDesk`) | Fix de robustez en la baja del vainilla (27/12/2026): el paso del desinstalador registrado ahora extrae la ruta del `.exe` del `UninstallString` por regex (entre comillas o hasta `.exe`), usa `Test-Path -LiteralPath` y va envuelto en try/catch (best-effort: si ese paso falla, la baja sigue por servicio + borrado de directorio) | Hallado en la primera migración real por la Cola (YAMIL, TA-182597, 27/12/2026): el `UninstallString` de RustDesk viene como `"<ruta>\rustdesk.exe" --uninstall`; el `Trim('"')` original dejaba una comilla intermedia, `Test-Path` lanzaba ArgumentException («Caracteres no válidos en la ruta de acceso») y con `ErrorActionPreference='Stop'` el instalador moría **después** de desinstalar el servicio del vainilla y **antes** de instalar el clon. El rollback automático del circuito funcionó (vainilla reinstalado con su ID 22024155 verificado en línea), pero la causa raíz es del instalador y se corrige acá. El piloto de Tufi no lo había expuesto porque su instalación fue en modo paralelo (esa función nunca corrió). Script en ASCII puro, sintaxis validada con parser de PowerShell (0 errores). |

| T3 | `tools/Instalar-TARemoto.ps1` (`Stop-ClonPrevio`, llamada desde `Install-Clon`) | Fix de actualización (27/12/2026): antes de copiar los binarios, si ya hay un clon instalado se detiene su servicio y se cierran sus procesos | Hallado al propagar la rev. 4 (branding) sobre YAMIL y NADIM: con el servicio TARemoto corriendo, su `.exe` queda bloqueado y el `Copy-Item` moría con «está siendo utilizado en otro proceso» — la ruta de actualización sobre el propio clon nunca se había ejercitado (las migraciones eran instalaciones nuevas). La identidad/config no se toca: el clon recupera el mismo ID al reinstalar el servicio. Sin este fix, ninguna actualización futura del clon (branding o versión) podría propagarse. Script en ASCII puro. |

## CI del fork (`.github/workflows/`)

| # | Archivo | Cambio | Motivo |
|---|---|---|---|
| C1 | `.github/workflows/ci.yml`, `flutter-ci.yml`, `flutter-nightly.yml`, `update-webpki-roots.yml` | Triggers automáticos eliminados (28/12/2026): quedan solo con `workflow_dispatch` (manual); los `jobs` no se tocaron | Workflows heredados de upstream: se disparaban con cada push a `master` (el nightly y el de raíces también por `schedule`) y morían «at startup» sin correr ningún job — el build del clon es la variante clásica sciter (`taremoto-build.yml`), no Flutter — inundando la casilla de correos de falla y tapando las fallas reales de nuestros workflows. Quedan disponibles para correrlos a mano el día que hagan falta (Android/Mac). `taremoto-build.yml` y `taremoto-lab.yml` no se tocaron. |

| C2 | `.github/workflows/taremoto-build.yml` (job `build-windows-x86`) | Job nuevo (28/12/2026): build Windows **32 bits** (i686-pc-windows-msvc) de la variante clásica, con la receta exacta del `build-for-windows-sciter` de upstream: toolchain host i686 **nightly-2023-10-13** con `--force-non-host` (sciter-rs x86 usa `abi_thiscall`), LLVM de 32 bits (`rustdesk-org/install-llvm-action-32bit`), vcpkg `x86-windows-static`, parche `branch = "dyn"` → `"dyn_x86"` en `Cargo.toml` + `cargo update -p sciter-rs --precise 674e07d3…`, y `sciter.dll` x86 del mismo SDK/commit que la x64 (hash verificado `285f3e6a…`). Mismo preset de flota por secrets y mismo empaquetado que el job x64 (artifact `taremoto-windows-x86`) | TARemoto pasa a ser el instalador por defecto del ERP con las mismas variantes que tenía el RustDesk anterior: faltaba la de Windows 32 bits para los equipos viejos de la flota. El binario se firma con la misma CA propia y script de firma que el x64 y se publica en el ERP como `win32-instalador` y `win32-kit` |
| C3 | `.github/workflows/taremoto-macos.yml` (nuevo; jobs `generate-bridge` + `build-macos`) | Workflow nuevo (28/12/2026): build **macOS** del clon. La app Mac de upstream es la variante **Flutter** (no existe build sciter para macOS): se replica el job `build-for-macOS` de `flutter-build.yml` — bridge con el workflow reusable `bridge.yml`, matriz por arquitectura (x86_64 con Flutter 3.24.5, aarch64 con Flutter 3.44.9 y `screencapturekit`, Rust 1.81, vcpkg `x64-osx`/`arm64-osx`, `./build.py --flutter --hwcodec --unix-file-copy-paste`), **sin** los pasos de firma/notarización de upstream (no hay Developer ID: la app sale sin firmar, instalación manual documentada en el LEEME del kit). Mismo preset de flota por secrets que Windows. La app se empaqueta como `TARemoto.app` en `.zip` con `ditto` (preserva symlinks y resource forks del bundle). Runners: la generación `macos-26` canceló en cola dos veces en esta cuenta y `macos-15-intel` también; quedaron `macos-15` (aarch64, compila OK) y `macos-13` (x86_64) | Variante Mac del kit del ERP (`mac-kit`), con los presets de producción y el branding, para las Mac de clientes (p. ej. Estudio Ick). Workflow separado del de Windows para iterar macOS sin recompilar Windows; los jobs vivieron unas horas dentro de `taremoto-build.yml` y se mudaron acá el mismo día |
| C4 | `.github/workflows/taremoto-android.yml` (nuevo) y `.github/workflows/taremoto-android-universal.yml` (standalone de contingencia) | Build Android dedicado: jobs `build-rustdesk-android` y `build-rustdesk-android-universal` de `flutter-build.yml` adaptados (sin llamar al workflow completo, que arrastraría jobs de otras plataformas y secretos de upstream), `UPLOAD_ARTIFACT` fijo en true, sin publicación a GitHub Releases (la distribución es por el ERP) y **sin** preset de contraseña (no define `TAREMOTO_PRESET_PASSWORD_STORAGE`: la controladora no lleva la contraseña de flota compilada). Firma con keystore propio de TechAlliance (secrets `ANDROID_SIGNING_KEY`, `ANDROID_ALIAS`, `ANDROID_KEY_STORE_PASSWORD`, `ANDROID_KEY_PASSWORD`; el `.p12` vive en `firma/` del workspace, fuera del repo), siempre el mismo para que las actualizaciones se instalen encima. La matriz NO incluye i686: Flutter no compila release para la ABI x86 de 32 bits (`Cannot build release mode for x86 ABI`, run 52329236043; la librería Rust i686 sí compiló). ABIs publicadas: arm64-v8a, armeabi-v7a, x86_64 y el universal con las tres. El standalone universal reutiliza los artefactos del run 52335714132 (su job universal quedó colgado en apt-get en el runner y el token no puede cancelarlo: 403 sin permiso Actions); se puede borrar cuando ese run muera por timeout. |
| C5 | `.github/workflows/fdroid.yml`, `flutter-tag.yml`, `pr-evidence-check.yml` | Triggers automáticos eliminados (28/12/2026, corrección de la auditoría E1): quedan solo con `workflow_dispatch` (manual); los `jobs` no se tocaron | La auditoría del 28/12/2026 detectó que C1 había dejado dos workflows heredados de upstream con `push: tags: v*` — se habrían disparado solos al próximo tag de release, devolviendo los correos de «Run failed» que C1 vino a cortar — y un tercero con `pull_request_target`, que se dispararía si alguien abriera un PR contra el repo público. Con C5, **ningún workflow heredado de upstream conserva triggers automáticos de ningún tipo** (push, pull_request, schedule ni tags); solo los workflows propios de TARemoto definen los suyos. |

## Lo que NO se tocó (a propósito)

- El protocolo, el rendezvous mediator y la criptografía: idénticos a upstream.
- El servidor: se reutiliza el hbbs/hbbr 1.1.16 ya desplegado (con su parche KeyExchange del lado servidor, que no es parte de este fork).
- `get_auto_id()`, `update_id()` y el resto de `hbb_common`: intactos salvo H1/H2.
- Los textos e iconos con marca RustDesk dentro de la UI clásica: reemplazados por el branding TechAlliance (B1–B3, 27/12/2026). Quedan referencias internas a RustDesk donde son funcionales o de atribución AGPL (licencia, créditos de upstream en el About), sin impacto funcional ni de coexistencia.
- El instalador MSI de upstream (`res/msi/`): el clon no se distribuye por MSI; lo instala `tools/Instalar-TARemoto.ps1` con manifiesto de hashes.
