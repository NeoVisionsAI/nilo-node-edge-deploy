# Cuándo usar `bootstrap.sh`, `update.sh` y `deploy.sh`

Directorio típico en el mini PC: `~/nilo-node` (scripts copiados desde `deploy/vm-ghcr/`).

## Resumen rápido

| Comando | Qué hace | ¿Baja la imagen ~800 MB? |
|---------|----------|---------------------------|
| `./bootstrap.sh` | Scripts, compose, ejemplos desde GitHub (sin levantar contenedor) | No |
| `./update.sh scripts` | Igual que bootstrap | No |
| `./update.sh image` | Igual que `./deploy.sh` | Solo si hay versión nueva en GHCR |
| `./update.sh` / `all` | bootstrap **+** deploy | Solo si el digest cambió |
| **`./deploy.sh`** | **Comprueba digest GHCR**, pull solo si cambió + `up` | Solo si hace falta |
| **`./deploy.sh full`** | Siempre `docker compose pull` + `up` | Sí |
| `NILO_SKIP_PULL=1 ./deploy.sh` | Reinicia sin comprobar GHCR | No |

## ¿Cuándo es obligatorio bootstrap?

- **Primera instalación** del mini PC (no tienes `compose.yaml`, `configure.sh`, etc.).
- Tras cambios en **scripts de despliegue**, `compose.yaml`, `post-deploy.sh`, systemd, WiFi en el repo.
- Cuando en el changelog te pidan *«ejecuta update.sh scripts»*.

**No** hace falta bootstrap solo porque hay una nueva imagen de la app: usa `./update.sh image`.

## ¿Cuándo es obligatorio bajar la imagen?

- Hay un **nuevo digest** en GHCR para el tag de `credentials.env` (`NILO_NODE_IMAGE`).
- Cambiaste de tag (p. ej. `:v1.2` → `:v1.3`).
- Quieres repetir pull por precaución: `./deploy.sh full`.

**No** hace falta comprobar nada a mano: `./deploy.sh` decide solo y lo escribe en el log.

## Flujo recomendado tras un push de código

```bash
cd ~/nilo-node
./update.sh scripts      # solo si cambió compose/scripts en el repo
./deploy.sh              # digest automático + reinicio (o ./update.sh image)
```

Primera vez:

```bash
./bootstrap.sh
./configure.sh
./deploy.sh
```

## Configuración cámara (vídeo negro / sintético)

Por defecto el nodo **intenta 1920×1080** y, si la OAK no lo admite (p. ej. OAK-D-SR @ 30 fps), **cae automáticamente** al preset más cercano (720p, 800p, VGA). En logs deberías ver `RGB=1280x720` o similar, no `using synthetic frames`.

Mantén `mock_when_unavailable: false` en producción para no grabar vídeo sintético negro.

## Variables útiles

- `./deploy.sh full` o `NILO_FORCE_PULL=1 ./deploy.sh` — siempre pull.
- `NILO_SKIP_PULL=1` — nunca pull (solo `up`).
- `.nilo-bootstrap.env` — token GitHub para repos privados al bootstrap.