# Workflows de CI

`taremoto-build.yml` y `taremoto-lab.yml` son los workflows de GitHub Actions de TARemoto.
Estan versionados en esta carpeta porque la credencial de API usada para la publicacion
automatica no tiene el permiso **Workflows** de GitHub (la API devuelve 403 al crear
archivos bajo `.github/workflows/`).

Para activarlos: copiar ambos archivos a `.github/workflows/` con una cuenta/token con
permiso de Workflows (o desde la UI web de GitHub) y crear los secrets de Actions
`TAREMOTO_FLEET_PASSWORD` y `TAREMOTO_PRESET_SALT`.
