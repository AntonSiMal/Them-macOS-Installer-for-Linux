#!/usr/bin/env bash
# ==============================================================================
# MacGNOME-unificado-corregido.sh — Instalador Definitivo macOS Tahoe para GNOME
# Fusiona gnome.sh (visuales, panel 28px, Global Menu, apps, atajos, Terminal)
# con auditoría estricta, respaldos reversibles, descargas dinámicas vía
# GitHub API (jq), hostname opt-in, --no-sandbox solo en AppImage y
# desinstalación completa.
# Compatible con: Ubuntu/Pop!_OS >= 22.04, Debian >= 12, Zorin OS >= 17
# GNOME Shell: 42–48 (experimental 49–51; liquid-glass requiere >= 46)
# ==============================================================================

set -u
set -o pipefail

# ----------------------------- Colores y logs ---------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { printf "${BLUE}[INFO]${NC} %s\n" "$*"; }
log_ok()    { printf "${GREEN}[OK]${NC} %s\n" "$*"; }
log_warn()  { printf "${YELLOW}[AVISO]${NC} %s\n" "$*"; }
log_err()   { printf "${RED}[ERROR]${NC} %s\n" "$*" >&2; }

# ----------------------- Detección de usuario real ----------------------------
if [[ "${EUID}" -eq 0 && -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    REAL_USER="${SUDO_USER}"
else
    REAL_USER="$(id -un)"
fi
REAL_HOME="$(getent passwd "${REAL_USER}" | cut -d: -f6)"
if [[ -z "${REAL_HOME}" || ! -d "${REAL_HOME}" ]]; then
    log_err "No se pudo determinar el directorio HOME para ${REAL_USER}."
    exit 1
fi
REAL_UID="$(id -u "${REAL_USER}")"
REAL_GID="$(id -g "${REAL_USER}")"

WORKDIR="${REAL_HOME}/.macos-theme-setup"
SRC_DIR="${WORKDIR}/sources"
BACKUP_STAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="${WORKDIR}/backups/${BACKUP_STAMP}"
LOG_FILE="${WORKDIR}/install_${BACKUP_STAMP}.log"
mkdir -p "${SRC_DIR}" "${BACKUP_DIR}"
chown -R "${REAL_USER}:${REAL_GID}" "${WORKDIR}" 2>/dev/null || true

# Gestión y limpieza automática de directorios temporales
TMP_CLEANUP_DIRS=()
register_tmp_dir() {
    [[ -n "${1:-}" ]] && TMP_CLEANUP_DIRS+=("$1")
}
cleanup_tmp() {
    local d
    for d in "${TMP_CLEANUP_DIRS[@]:-}"; do
        [[ -n "${d}" && -d "${d}" ]] && rm -rf "${d}"
    done
}
trap cleanup_tmp EXIT

# Captura real de D-Bus / DISPLAY / Wayland desde gnome-shell (soporta sudo)
GNOME_PID=""
for proc in gnome-shell gsd-xsettings nautilus gnome-session-binary; do
    GNOME_PID="$(pgrep -u "${REAL_USER}" "${proc}" 2>/dev/null | head -n 1 || true)"
    [[ -n "${GNOME_PID}" ]] && break
done
if [[ -n "${GNOME_PID}" && -r "/proc/${GNOME_PID}/environ" ]]; then
    REAL_DBUS="$(tr '\0' '\n' < "/proc/${GNOME_PID}/environ" | grep '^DBUS_SESSION_BUS_ADDRESS=' | cut -d= -f2- || true)"
    REAL_DISPLAY="$(tr '\0' '\n' < "/proc/${GNOME_PID}/environ" | grep '^DISPLAY=' | cut -d= -f2- || true)"
    REAL_WAYLAND="$(tr '\0' '\n' < "/proc/${GNOME_PID}/environ" | grep '^WAYLAND_DISPLAY=' | cut -d= -f2- || true)"
fi
REAL_DBUS="${REAL_DBUS:-unix:path=/run/user/${REAL_UID}/bus}"
REAL_DISPLAY="${REAL_DISPLAY:-${DISPLAY:-:0}}"
REAL_WAYLAND="${REAL_WAYLAND:-${WAYLAND_DISPLAY:-}}"
export XDG_RUNTIME_DIR="/run/user/${REAL_UID}"
export DBUS_SESSION_BUS_ADDRESS="${REAL_DBUS}"
export DISPLAY="${REAL_DISPLAY}"
export WAYLAND_DISPLAY="${REAL_WAYLAND}"

# Preserva el código de salida real y stderr para que los fallbacks y logs funcionen
run_as_user() {
    if [[ "${EUID}" -eq 0 && "${REAL_USER}" != "root" ]]; then
        sudo -u "${REAL_USER}" -H env \
            HOME="${REAL_HOME}" \
            USER="${REAL_USER}" \
            LOGNAME="${REAL_USER}" \
            DISPLAY="${REAL_DISPLAY}" \
            WAYLAND_DISPLAY="${REAL_WAYLAND}" \
            DBUS_SESSION_BUS_ADDRESS="${REAL_DBUS}" \
            XDG_RUNTIME_DIR="/run/user/${REAL_UID}" \
            XDG_CURRENT_DESKTOP="GNOME" \
            "$@"
    else
        "$@"
    fi
}

run_root() {
    if [[ "${EUID}" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

wait_for_apt() {
    local waited=0
    while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || \
          fuser /var/lib/apt/lists/lock >/dev/null 2>&1 || \
          fuser /var/cache/apt/archives/lock >/dev/null 2>&1; do
        [[ "${waited}" -eq 0 ]] && log_info "Esperando a que se libere apt/dpkg..."
        sleep 2
        waited=$((waited + 2))
        if [[ "${waited}" -ge 120 ]]; then
            log_warn "Tiempo de espera agotado para apt/dpkg; continuando."
            break
        fi
    done
}

# Conserva configuraciones existentes del usuario sin sobrescribirlas
preserve_or_write() {
    local target="$1"
    shift
    local content="$*"
    if [[ -e "${target}" && -s "${target}" ]]; then
        log_warn "Conservando archivo existente: ${target}"
        return 0
    fi
    mkdir -p "$(dirname "${target}")"
    printf "%s\n" "${content}" > "${target}"
    chown "${REAL_USER}:${REAL_GID}" "${target}" 2>/dev/null || true
    log_ok "Creado: ${target}"
}

# Reemplaza archivos gestionados por este script (respaldando el previo en BACKUP_DIR)
write_managed_file() {
    local target="$1"
    shift
    local content="$*"
    if [[ -e "${target}" ]]; then
        local rel="${target#"${REAL_HOME}"/}"
        mkdir -p "${BACKUP_DIR}/replaced/$(dirname "${rel}")"
        cp -a "${target}" "${BACKUP_DIR}/replaced/${rel}" 2>/dev/null || true
    fi
    mkdir -p "$(dirname "${target}")"
    printf "%s\n" "${content}" > "${target}"
    chown "${REAL_USER}:${REAL_GID}" "${target}" 2>/dev/null || true
    log_ok "Actualizado: ${target}"
}

append_line_if_missing() {
    local file="$1"
    local match="$2"
    local line="$3"
    mkdir -p "$(dirname "${file}")"
    touch "${file}"
    if ! grep -Fq "${match}" "${file}" 2>/dev/null; then
        printf "%s\n" "${line}" >> "${file}"
    fi
    chown "${REAL_USER}:${REAL_GID}" "${file}" 2>/dev/null || true
}

clone_or_update() {
    local repo_url="$1"
    local dest="$2"
    local name err_out
    name="$(basename "${dest}")"
    mkdir -p "$(dirname "${dest}")"
    run_root chown -R "${REAL_USER}:${REAL_GID}" "$(dirname "${dest}")" 2>/dev/null || true
    if [[ -d "${dest}/.git" ]]; then
        log_info "Actualizando ${name}..."
        if ! run_as_user git -C "${dest}" pull --ff-only >/dev/null 2>&1; then
            log_warn "No se pudo actualizar ${name}; usando copia local."
        fi
    else
        [[ -d "${dest}" ]] && run_root rm -rf "${dest}" 2>/dev/null || true
        log_info "Clonando ${name}..."
        err_out="$(run_as_user git clone --depth=1 "${repo_url}" "${dest}" 2>&1)" || {
            log_warn "Fallo al clonar ${repo_url}: $(printf '%s' "${err_out}" | tail -n 1)"
            return 1
        }
    fi
    return 0
}

fetch_latest_github_asset() {
    local repo="$1"
    local pattern="$2"
    local out_file="$3"
    local api_url="https://api.github.com/repos/${repo}/releases/latest"
    local json download_url

    json="$(curl -fsSL -H "User-Agent: MacGNOME-Installer/1.0" "${api_url}" || true)"
    if [[ -z "${json}" ]]; then
        log_warn "No se pudo consultar la API de GitHub para ${repo} (red o límite de peticiones)."
        return 1
    fi

    if command -v jq >/dev/null 2>&1; then
        download_url="$(printf '%s' "${json}" | jq -r --arg pat "${pattern}" '
            (.assets // [])[]?.browser_download_url | select(test($pat))
        ' 2>/dev/null | head -n 1 || true)"
    else
        log_warn "jq no disponible; usando fallback con grep para ${repo}."
        download_url="$(printf '%s' "${json}" \
            | grep -Eo '"browser_download_url":[[:space:]]*"[^"]+"' \
            | cut -d'"' -f4 \
            | grep -E "${pattern}" \
            | head -n 1 || true)"
    fi

    if [[ -z "${download_url}" ]]; then
        log_warn "No se encontró asset (${pattern}) en ${repo}."
        return 1
    fi
    curl -fsSL -L -A "MacGNOME-Installer/1.0" "${download_url}" -o "${out_file}"
}

# Descarga un icono real desde URLs externas (SVG o PNG) validando que no sea un HTML de error.
# Devuelve la ruta final descargada por stdout, o retorna 1 si ninguna URL funcionó.
download_valid_icon() {
    local base_out="$1"
    shift
    local url clean_url ext tmp first_bytes
    for url in "$@"; do
        clean_url="${url%%\?*}"
        ext="${clean_url##*.}"
        ext="${ext,,}"
        case "${ext}" in
            svg|png) ;;
            *) ext="svg" ;;
        esac
        tmp="${base_out}.tmp.${ext}"
        if curl -fsSL -L --max-time 20 -A "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36" "${url}" -o "${tmp}" 2>/dev/null && [[ -s "${tmp}" ]]; then
            if [[ "${ext}" == "svg" ]]; then
                if grep -qiE '<svg|<\?xml' "${tmp}"; then
                    mv -f "${tmp}" "${base_out}.svg"
                    echo "${base_out}.svg"
                    return 0
                fi
            else
                first_bytes="$(od -An -tx1 -N4 "${tmp}" 2>/dev/null | tr -d ' \n')"
                if [[ "${first_bytes}" == "89504e47" ]]; then
                    mv -f "${tmp}" "${base_out}.png"
                    echo "${base_out}.png"
                    return 0
                fi
            fi
        fi
        rm -f "${tmp}"
    done
    return 1
}

install_gnome_ext() {
    local UUID="$1"
    local EXT_DIR="${REAL_HOME}/.local/share/gnome-shell/extensions"
    log_info "Instalando extensión desde extensions.gnome.org: ${UUID}"
    if ! run_as_user python3 - "${UUID}" "${EXT_DIR}" << 'EOF'
import sys, os, json, urllib.request, zipfile, io, subprocess, re

uuid, ext_dir = sys.argv[1], sys.argv[2]
ver_out = subprocess.getoutput("gnome-shell --version")
m = re.search(r'(\d+)', ver_out)
shell_ver = m.group(1) if m else "46"

info_url = f"https://extensions.gnome.org/extension-info/?uuid={uuid}&shell_version={shell_ver}"
try:
    req = urllib.request.Request(info_url, headers={"User-Agent": "MacGNOME-Installer/1.0"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        data = json.loads(resp.read().decode())
    dl_path = data.get("download_url")
    if not dl_path:
        raise ValueError(f"Sin download_url para shell_version={shell_ver}")
    dl_url = "https://extensions.gnome.org" + dl_path
    req_zip = urllib.request.Request(dl_url, headers={"User-Agent": "MacGNOME-Installer/1.0"})
    with urllib.request.urlopen(req_zip, timeout=30) as zresp:
        target = os.path.join(ext_dir, uuid)
        os.makedirs(target, exist_ok=True)
        with zipfile.ZipFile(io.BytesIO(zresp.read())) as zf:
            zf.extractall(target)
except Exception as exc:
    print(f"Error instalando {uuid}: {exc}", file=sys.stderr)
    sys.exit(1)
EOF
    then
        log_warn "No se pudo instalar la extensión ${UUID}."
        return 1
    fi
    if [[ -d "${EXT_DIR}/${UUID}/schemas" ]]; then
        run_as_user glib-compile-schemas "${EXT_DIR}/${UUID}/schemas/" || \
            log_warn "No se pudieron compilar los schemas de ${UUID}."
    fi
    return 0
}

# --------------------------- Opciones CLI -------------------------------------
INSTALL_PLYMOUTH=true
INSTALL_LIQUID_GLASS=false
INSTALL_APPS=true
INSTALL_GDM=false
ENABLE_DYNAMIC_HD=false
SET_HOSTNAME=false
USE_MACTAHOE_CURSOR=false
KEEP_FIREFOX=false

for arg in "$@"; do
    case "${arg}" in
        --no-plymouth)      INSTALL_PLYMOUTH=false ;;
        --with-liquid-glass) INSTALL_LIQUID_GLASS=true ;;
        --no-liquid-glass)   INSTALL_LIQUID_GLASS=false ;;
        --no-apps)          INSTALL_APPS=false ;;
        --with-gdm)         INSTALL_GDM=true ;;
        --dynamic-hd)       ENABLE_DYNAMIC_HD=true ;;
        --set-hostname)     SET_HOSTNAME=true ;;
        --cursor-mactahoe)  USE_MACTAHOE_CURSOR=true ;;
        --keep-firefox)     KEEP_FIREFOX=true ;;
        -h|--help)
            cat <<EOF
Uso: ./gnome.sh [opciones]
  --no-plymouth      Omite la instalación del tema de arranque Plymouth
  --with-liquid-glass Activa ryohsuke1231/liquid-glass (experimental; puede cerrar sesión en Wayland GNOME 46)
  --no-liquid-glass  Omite la extensión ryohsuke1231/liquid-glass (valor por defecto)
  --no-apps          Omite LocalSend, Zuno (Apple Music), IPTVnator (Apple TV) y ONLYOFFICE
  --with-gdm         Aplica MacTahoe también al inicio de sesión GDM
  --dynamic-hd       Clona saint-13/Linux_Dynamic_Wallpapers y activa Night Shift
  --set-hostname     Cambia el hostname del equipo a MacBook-Pro (opt-in)
  --cursor-mactahoe  Usa el cursor nativo de MacTahoe en lugar de WhiteSur-cursors
  --keep-firefox     Conserva el Firefox actual (sin desinstalación previa) y aplica el tema Safari
EOF
            exit 0
            ;;
    esac
done

exec > >(tee -a "${LOG_FILE}") 2>&1

printf "${CYAN}╔══════════════════════════════════════════════════════════════════╗${NC}\n"
printf "${CYAN}║      🍏 MacGNOME Unificado — macOS Tahoe Edition para GNOME      ║${NC}\n"
printf "${CYAN}╚══════════════════════════════════════════════════════════════════╝${NC}\n"
log_info "Usuario: ${REAL_USER} (UID: ${REAL_UID}) | DISPLAY: ${REAL_DISPLAY}"

# ==============================================================================
# FASE 1: AUDITORÍA ESTRICTA DE COMPATIBILIDAD
# ==============================================================================
log_info "=== [1/15] Auditoría de compatibilidad ==="

ARCH="$(uname -m)"
if [[ "${ARCH}" != "x86_64" ]]; then
    log_err "Arquitectura no soportada: ${ARCH} (se requiere x86_64)."
    exit 1
fi

if ! command -v apt >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
    log_err "Se requiere un sistema basado en Debian/Ubuntu con apt y dpkg."
    exit 1
fi

if [[ ! -r /etc/os-release ]]; then
    log_err "No se encontró /etc/os-release."
    exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
DISTRO_ID="${ID:-unknown}"
DISTRO_VER="${VERSION_ID:-0}"
VER_MAJOR="${DISTRO_VER%%.*}"

SUPPORTED_DISTRO=false
case "${DISTRO_ID}" in
    ubuntu|pop) [[ "${VER_MAJOR}" -ge 22 ]] && SUPPORTED_DISTRO=true ;;
    debian)     [[ "${VER_MAJOR}" -ge 12 ]] && SUPPORTED_DISTRO=true ;;
    zorin)      [[ "${VER_MAJOR}" -ge 17 ]] && SUPPORTED_DISTRO=true ;;
    linuxmint)  log_warn "Linux Mint detectado; este script está optimizado para GNOME y no está validado en Mint." ;;
esac
if [[ "${SUPPORTED_DISTRO}" != "true" ]]; then
    log_warn "Distro/versión no validada oficialmente: ${DISTRO_ID} ${DISTRO_VER}. Continuando bajo tu responsabilidad (como gnome (1).sh)."
fi

if ! command -v gnome-shell >/dev/null 2>&1; then
    log_err "GNOME Shell no detectado."
    exit 1
fi
GNOME_VER_RAW="$(gnome-shell --version | grep -Eo '[0-9]+(\.[0-9]+)*' | head -n 1 || echo "0")"
GNOME_MAJOR="${GNOME_VER_RAW%%.*}"
if [[ "${GNOME_MAJOR}" -lt 42 || "${GNOME_MAJOR}" -gt 51 ]]; then
    log_err "Versión de GNOME Shell fuera de rango: ${GNOME_VER_RAW} (soportado: 42–48, experimental 49–51)."
    exit 1
fi

if ! curl -s --head --max-time 8 https://github.com >/dev/null 2>&1; then
    log_err "Sin conexión a internet (no se pudo contactar a GitHub)."
    exit 1
fi

AVAIL_MB="$(df -Pm "${REAL_HOME}" 2>/dev/null | awk 'NR==2 {print $4}')"
if [[ -n "${AVAIL_MB}" && "${AVAIL_MB}" -lt 2048 ]]; then
    log_warn "Espacio libre bajo (${AVAIL_MB} MB). Se recomiendan al menos 2048 MB."
fi

SESSION_TYPE="${XDG_SESSION_TYPE:-unknown}"
if [[ "${SESSION_TYPE}" == "unknown" ]]; then
    SESSION_TYPE="$(loginctl show-session "$(loginctl | awk -v u="${REAL_USER}" '$3==u{print $1; exit}')" -p Type --value 2>/dev/null || echo "unknown")"
fi
log_ok "${DISTRO_ID} ${DISTRO_VER} | ${ARCH} | GNOME ${GNOME_VER_RAW} | Sesión: ${SESSION_TYPE} | Libre: ${AVAIL_MB:-OK} MB"

if [[ "${SESSION_TYPE}" == "wayland" ]]; then
    log_warn "Sesión Wayland detectada: herramientas X11 (xdotool, wmctrl, xkill y atajos de fusuma) tienen soporte limitado en ventanas Wayland nativas."
fi

# ==============================================================================
# FASE 2: RESPALDO AUTOMÁTICO, DIRECTORIOS Y LOGOS SVG
# ==============================================================================
log_info "=== [2/15] Creando respaldo completo en ${BACKUP_DIR} ==="

run_as_user dconf dump / > "${BACKUP_DIR}/dconf-full.ini" 2>/dev/null || true
run_as_user dconf dump /org/gnome/desktop/wm/keybindings/ > "${BACKUP_DIR}/wm-keybindings.ini" 2>/dev/null || true
run_as_user dconf dump /org/gnome/settings-daemon/plugins/media-keys/ > "${BACKUP_DIR}/media-keys.ini" 2>/dev/null || true
run_as_user gnome-extensions list --enabled > "${BACKUP_DIR}/extensions-enabled.txt" 2>/dev/null || true
run_as_user gnome-extensions list > "${BACKUP_DIR}/extensions-installed.txt" 2>/dev/null || true

for d in gtk-2.0 gtk-3.0 gtk-4.0 rofi fusuma fontconfig; do
    [[ -d "${REAL_HOME}/.config/${d}" ]] && cp -a "${REAL_HOME}/.config/${d}" "${BACKUP_DIR}/config-${d}" 2>/dev/null || true
done
[[ -f "${REAL_HOME}/.gtkrc-2.0" ]] && cp -a "${REAL_HOME}/.gtkrc-2.0" "${BACKUP_DIR}/gtkrc-2.0" 2>/dev/null || true
for sysf in /etc/hostname /etc/hosts /etc/environment; do
    [[ -f "${sysf}" ]] && cp -a "${sysf}" "${BACKUP_DIR}/$(basename "${sysf}").bak" 2>/dev/null || true
done

cat > "${BACKUP_DIR}/gsettings-snapshot.sh" <<EOF
#!/usr/bin/env bash
gsettings set org.gnome.desktop.interface gtk-theme "$(run_as_user gsettings get org.gnome.desktop.interface gtk-theme 2>/dev/null || echo "'Adwaita'")"
gsettings set org.gnome.desktop.interface icon-theme "$(run_as_user gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null || echo "'Adwaita'")"
gsettings set org.gnome.desktop.interface cursor-theme "$(run_as_user gsettings get org.gnome.desktop.interface cursor-theme 2>/dev/null || echo "'Adwaita'")"
gsettings set org.gnome.desktop.interface color-scheme "$(run_as_user gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || echo "'default'")"
gsettings set org.gnome.desktop.wm.preferences button-layout "$(run_as_user gsettings get org.gnome.desktop.wm.preferences button-layout 2>/dev/null || echo "':minimize,maximize,close'")"
gsettings set org.gnome.desktop.sound theme-name "$(run_as_user gsettings get org.gnome.desktop.sound theme-name 2>/dev/null || echo "'freedesktop'")"
EOF
chmod +x "${BACKUP_DIR}/gsettings-snapshot.sh"

cat > "${BACKUP_DIR}/restore.sh" <<'EOF'
#!/usr/bin/env bash
set -e
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "Restaurando configuración GNOME desde ${DIR}..."

# Deshabilitar extensiones activadas actualmente que no estaban en el respaldo
if [[ -f "${DIR}/extensions-enabled.txt" ]] && command -v gnome-extensions >/dev/null 2>&1; then
    while IFS= read -r ext; do
        [[ -z "${ext}" ]] && continue
        if ! grep -Fxq "${ext}" "${DIR}/extensions-enabled.txt"; then
            gnome-extensions disable "${ext}" 2>/dev/null || true
        fi
    done < <(gnome-extensions list --enabled 2>/dev/null || true)
fi

[[ -f "${DIR}/dconf-full.ini" ]] && dconf load / < "${DIR}/dconf-full.ini"
for d in gtk-2.0 gtk-3.0 gtk-4.0 rofi fusuma fontconfig; do
    if [[ -d "${DIR}/config-${d}" ]]; then
        rm -rf "${HOME}/.config/${d}"
        cp -a "${DIR}/config-${d}" "${HOME}/.config/${d}"
    fi
done
[[ -f "${DIR}/gtkrc-2.0" ]] && cp -a "${DIR}/gtkrc-2.0" "${HOME}/.gtkrc-2.0"
if [[ -f "${DIR}/extensions-enabled.txt" ]]; then
    while IFS= read -r ext; do
        [[ -n "${ext}" ]] && gnome-extensions enable "${ext}" 2>/dev/null || true
    done < "${DIR}/extensions-enabled.txt"
fi
echo "Restauración completada. Cierra y vuelve a iniciar sesión para aplicar todos los cambios."
EOF
chmod +x "${BACKUP_DIR}/restore.sh"

mkdir -p "${REAL_HOME}/.local/share/applications" \
         "${REAL_HOME}/.local/share/icons/hicolor/256x256/apps" \
         "${REAL_HOME}/.local/share/icons/hicolor/scalable/apps" \
         "${REAL_HOME}/.local/share/fonts" \
         "${REAL_HOME}/.local/share/sounds" \
         "${REAL_HOME}/.local/share/themes" \
         "${REAL_HOME}/.local/share/gnome-shell/extensions" \
         "${REAL_HOME}/.local/share/backgrounds/WhiteSur" \
         "${REAL_HOME}/.local/share/backgrounds/Mojave-Dynamic" \
         "${REAL_HOME}/.local/bin" \
         "${REAL_HOME}/.themes" "${REAL_HOME}/.icons" \
         "${REAL_HOME}/.config/rofi" "${REAL_HOME}/.config/autostart" \
         "${REAL_HOME}/.config/gtk-3.0" "${REAL_HOME}/.config/gtk-4.0" \
         "${REAL_HOME}/.config/fusuma" "${REAL_HOME}/.config/iptvnator" \
         "${REAL_HOME}/.config/fontconfig"
run_root mkdir -p /usr/share/themes /usr/share/icons /usr/share/sounds \
                  /usr/share/backgrounds/Dynamic_Wallpapers \
                  /usr/share/gnome-background-properties /usr/share/pixmaps

if ! download_valid_icon "/tmp/apple-logo"     "https://cdn.simpleicons.org/apple/FFFFFF" >/dev/null; then
    if curl -fsSL -L --max-time 15 "https://cdn.jsdelivr.net/npm/simple-icons@latest/icons/apple.svg" -o /tmp/apple-logo.raw.svg 2>/dev/null && grep -qi '<svg' /tmp/apple-logo.raw.svg; then
        sed 's/<svg /<svg fill="#FFFFFF" /' /tmp/apple-logo.raw.svg > /tmp/apple-logo.svg
        rm -f /tmp/apple-logo.raw.svg
    else
        cat > /tmp/apple-logo.svg << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="100%" height="100%" fill="#FFFFFF">
  <path d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"/>
</svg>
EOF
    fi
fi
run_root mv /tmp/apple-logo.svg /usr/share/pixmaps/apple-logo.svg
run_root chmod 644 /usr/share/pixmaps/apple-logo.svg

cat > /tmp/launchpad-dark.svg << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <defs><linearGradient id="bg" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#3A3A3C"/><stop offset="100%" stop-color="#1C1C1E"/></linearGradient></defs>
  <rect width="512" height="512" rx="115" fill="url(#bg)"/>
  <rect x="92" y="92" width="90" height="90" rx="22" fill="#FF3B30"/>
  <rect x="211" y="92" width="90" height="90" rx="22" fill="#FF9500"/>
  <rect x="330" y="92" width="90" height="90" rx="22" fill="#FFCC00"/>
  <rect x="92" y="211" width="90" height="90" rx="22" fill="#34C759"/>
  <rect x="211" y="211" width="90" height="90" rx="22" fill="#5AC8FA"/>
  <rect x="330" y="211" width="90" height="90" rx="22" fill="#0A84FF"/>
  <rect x="92" y="330" width="90" height="90" rx="22" fill="#5856D6"/>
  <rect x="211" y="330" width="90" height="90" rx="22" fill="#AF52DE"/>
  <rect x="330" y="330" width="90" height="90" rx="22" fill="#FF2D55"/>
</svg>
EOF
run_root mv /tmp/launchpad-dark.svg /usr/share/pixmaps/launchpad-dark.svg
run_root chmod 644 /usr/share/pixmaps/launchpad-dark.svg
log_ok "Respaldo listo (reversión: ${BACKUP_DIR}/restore.sh)"

# Escaneo previo de temas, iconos, punteros y entornos macOS/WhiteSur existentes
OLD_THEMES_MANIFEST="${BACKUP_DIR}/old-macos-themes-found.txt"
SCAN_MARKER="${WORKDIR}/.install_marker"
: > "${OLD_THEMES_MANIFEST}"
touch "${SCAN_MARKER}"

python3 - "${REAL_HOME}" "${OLD_THEMES_MANIFEST}" << 'EOF'
import os, re, sys

real_home, out_path = sys.argv[1], sys.argv[2]
pattern = re.compile(
    r'(?:^|[-_.\s])(macos|mactahoe|mac|whitesur|white-sur|tahoe|big[-_]?sur|'
    r'sonoma|ventura|monterey|catalina|mojave|mcmojave|mccatalina|cupertino|'
    r'apple|osx|os-x)(?:$|[-_.\s])',
    re.IGNORECASE,
)

search_roots = [
    os.path.join(real_home, ".themes"),
    os.path.join(real_home, ".local/share/themes"),
    "/usr/share/themes",
    os.path.join(real_home, ".icons"),
    os.path.join(real_home, ".local/share/icons"),
    "/usr/share/icons",
]

found = []
for root in search_roots:
    if not os.path.isdir(root):
        continue
    try:
        entries = sorted(os.listdir(root))
    except OSError:
        continue
    for name in entries:
        full = os.path.join(root, name)
        if not os.path.isdir(full) and not os.path.islink(full):
            continue
        if name.lower() == "hicolor":
            continue
        if pattern.search(name):
            found.append(full)

with open(out_path, "w", encoding="utf-8") as f:
    for item in found:
        f.write(item + "\n")
EOF

OLD_THEMES_COUNT="$(wc -l < "${OLD_THEMES_MANIFEST}" | tr -d ' ')"
if [[ "${OLD_THEMES_COUNT}" -gt 0 ]]; then
    log_warn "Se detectaron ${OLD_THEMES_COUNT} tema(s)/icono(s)/puntero(s) previos de macOS o WhiteSur (se limpiarán al finalizar la instalación):"
    head -n 20 "${OLD_THEMES_MANIFEST}" | sed 's/^/  - /'
    [[ "${OLD_THEMES_COUNT}" -gt 20 ]] && log_info "  ... (lista completa en ${OLD_THEMES_MANIFEST})"
else
    log_ok "No se detectaron temas previos de macOS o WhiteSur."
fi

# ==============================================================================
# FASE 3: DEPENDENCIAS DEL SISTEMA, GLOBAL MENU, SUSHI, ROFI Y FUSUMA
# ==============================================================================
log_info "=== [3/15] Instalando dependencias del sistema ==="
wait_for_apt
run_root apt-get update -qq 2>/dev/null || true

PKGS=(
    wget curl git unzip jq sassc libglib2.0-dev-bin libxml2-utils
    gtk2-engines-murrine gtk2-engines-pixbuf libgdk-pixbuf2.0-dev imagemagick optipng
    wmctrl xdotool x11-utils xinput libinput-tools ruby ruby-dev
    rofi fd-find qt5ct qt6ct qt5-style-kvantum qt6-style-kvantum qt5-style-plugins dconf-cli plymouth plymouth-themes ufw flatpak
    python3 python3-gi python3-pip python3-dbus gir1.2-gtk-3.0 libnotify-bin
    appmenu-gtk2-module appmenu-gtk3-module bamfdaemon gir1.2-bamf-3 libkeybinder-3.0-0
    gir1.2-dbusmenu-glib-0.4
    alsa-utils pulseaudio-utils sox ffmpeg libcanberra-gtk-module libcanberra-gtk3-module
    gnome-terminal gnome-shell-extensions gnome-tweaks gnome-sushi gnome-shell-extension-manager
    xdg-desktop-portal xdg-desktop-portal-gtk mpv
    gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-libav
)
FAILED_PKGS=()
for pkg in "${PKGS[@]}"; do
    wait_for_apt
    if ! DEBIAN_FRONTEND=noninteractive run_root apt-get install -y -qq "${pkg}" >/dev/null 2>&1; then
        FAILED_PKGS+=("${pkg}")
    fi
done
if [[ "${#FAILED_PKGS[@]}" -gt 0 ]]; then
    log_warn "No se pudieron instalar estos paquetes opcionales: ${FAILED_PKGS[*]}"
fi
wait_for_apt
DEBIAN_FRONTEND=noninteractive run_root apt-get install -y -qq libfuse2 >/dev/null 2>&1 || \
DEBIAN_FRONTEND=noninteractive run_root apt-get install -y -qq libfuse2t64 >/dev/null 2>&1 || true

run_root flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
log_ok "Dependencias y módulos de Menú Global instalados."

# ==============================================================================
# FASE 4: FUENTES APPLE (SFWindows) Y FONTCONFIG (NO DESTRUCTIVO)
# ==============================================================================
log_info "=== [4/15] Instalando fuentes San Francisco y New York ==="
FONT_DIR="/usr/share/fonts/truetype/apple-fonts"
run_root mkdir -p "${FONT_DIR}"

SF_OK=true
for pair in \
    "SF-Pro.ttf|https://github.com/bradleyhodges/SFWindows/raw/refs/heads/main/SF%20Pro/SF-Pro.ttf" \
    "SF-Compact.ttf|https://github.com/bradleyhodges/SFWindows/raw/refs/heads/main/SF%20Compact/SF-Compact.ttf" \
    "NewYork.ttf|https://github.com/bradleyhodges/SFWindows/raw/refs/heads/main/New%20York/NewYork.ttf"; do
    fname="${pair%%|*}"
    furl="${pair#*|}"
    if [[ ! -s "${FONT_DIR}/${fname}" ]]; then
        run_root curl -fsSL -L -A "MacGNOME-Installer/1.0" "${furl}" -o "${FONT_DIR}/${fname}" || SF_OK=false
    fi
done
if [[ "${SF_OK}" != "true" ]]; then
    log_warn "Descarga directa de TTF incompleta; usando clonado completo de SFWindows como respaldo."
    if clone_or_update "https://github.com/bradleyhodges/SFWindows.git" "${SRC_DIR}/SFWindows" || \
       clone_or_update "https://github.com/sahibjotsaggu/San-Francisco-Pro-Fonts.git" "${SRC_DIR}/SFWindows"; then
        run_root find "${SRC_DIR}/SFWindows" -type f \( -iname "*.ttf" -o -iname "*.otf" \) -exec cp -u {} "${FONT_DIR}/" \; 2>/dev/null || true
    fi
fi

write_managed_file "${REAL_HOME}/.config/fontconfig/fonts.conf" '<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <match target="font">
    <edit name="antialias" mode="assign"><bool>true</bool></edit>
    <edit name="hinting" mode="assign"><bool>true</bool></edit>
    <edit name="hintstyle" mode="assign"><const>hintslight</const></edit>
    <edit name="rgba" mode="assign"><const>rgb</const></edit>
    <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>
  </match>
</fontconfig>'

if ! fc-list : family 2>/dev/null | grep -qi 'SF Mono'; then
    log_info "Instalando fuente SF Mono..."
    if clone_or_update "https://github.com/supercomputra/SF-Mono-Font.git" "${SRC_DIR}/SF-Mono-Font"; then
        run_root find "${SRC_DIR}/SF-Mono-Font" -type f \( -iname "*.otf" -o -iname "*.ttf" \) -exec cp -f {} "${FONT_DIR}/" \; 2>/dev/null || true
    fi
fi

run_root fc-cache -f >/dev/null 2>&1 || true

UI_FONT_FAMILY="$(fc-list : family 2>/dev/null | grep -iE '^SF Pro Text$' | head -n1 || true)"
[[ -z "${UI_FONT_FAMILY}" ]] && UI_FONT_FAMILY="$(fc-list : family 2>/dev/null | grep -iE '^SF Pro$' | head -n1 || true)"
UI_FONT_FAMILY="${UI_FONT_FAMILY:-SF Pro}"

DOC_FONT_FAMILY="$(fc-list : family 2>/dev/null | grep -iE '^New York$' | head -n1 || true)"
DOC_FONT_FAMILY="${DOC_FONT_FAMILY:-New York}"

MONO_FONT_FAMILY="$(fc-list : family 2>/dev/null | grep -iE '^SF Mono$' | head -n1 || true)"
MONO_FONT_FAMILY="${MONO_FONT_FAMILY:-SF Mono}"

run_as_user gsettings set org.gnome.desktop.interface font-name "${UI_FONT_FAMILY} 11" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface document-font-name "${DOC_FONT_FAMILY} 11" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface monospace-font-name "${MONO_FONT_FAMILY} 11" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.preferences titlebar-font "${UI_FONT_FAMILY} Bold 11" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface font-antialiasing 'rgba' 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface font-hinting 'slight' 2>/dev/null || true
log_ok "Fuentes Apple activadas."

# ==============================================================================
# FASE 5: TEMA MACTAHOE (-a alt), PANEL 28PX SIN CÁPSULA, BORDES 1PX Y GTK2/3/4
# ==============================================================================
log_info "=== [5/15] Instalando MacTahoe GTK/Shell, Iconos y Cursores ==="

SCREEN_WIDTH="$(xrandr --current 2>/dev/null | grep '*' | head -1 | awk '{print $1}' | cut -d'x' -f1 || echo "1920")"
ICON_BOLD_FLAG=""
[[ "${SCREEN_WIDTH:-1920}" -ge 3840 ]] && ICON_BOLD_FLAG="-b"

if clone_or_update "https://github.com/vinceliuice/MacTahoe-gtk-theme.git" "${SRC_DIR}/MacTahoe-gtk-theme" || \
   clone_or_update "https://github.com/vinceliuice/WhiteSur-gtk-theme.git" "${SRC_DIR}/MacTahoe-gtk-theme"; then
    (
        cd "${SRC_DIR}/MacTahoe-gtk-theme"
        find . -type f -name "*.sh" -exec sed -i 's/xfce4-panel -r/true/g' {} + 2>/dev/null || true
        run_as_user bash ./install.sh -d "${REAL_HOME}/.themes" -c dark -c light -t default -a alt --round --shell -i apple -h smaller -sf -ns || \
            run_as_user bash ./install.sh -d "${REAL_HOME}/.themes" -c dark -c light -t default -a alt --round || \
            run_as_user bash ./install.sh -d "${REAL_HOME}/.themes" -c dark -c light -t default --round || true
        run_as_user bash ./install.sh -l -c dark -t default -a alt --round || \
            run_as_user bash ./install.sh -l -c dark || true
        if [[ -f "./wallpaper/MacTahoe-day.jpeg" ]]; then
            cp -u "./wallpaper/MacTahoe-day.jpeg" "${REAL_HOME}/.local/share/backgrounds/WhiteSur/" 2>/dev/null || true
        fi

        cp -ru "${REAL_HOME}/.themes"/* "${REAL_HOME}/.local/share/themes/" 2>/dev/null || true
        run_root cp -ru "${REAL_HOME}/.themes"/* /usr/share/themes/ 2>/dev/null || true

        if [[ -f "./tweaks.sh" ]]; then
            [[ "${INSTALL_GDM}" == "true" ]] && run_root bash ./tweaks.sh -g -i apple -t blue >/dev/null 2>&1 || true
            # Quitar el logotipo "ZORIN" de la pantalla de inicio de sesión (GDM)
            if [[ -d /etc/gdm3 || -f /etc/gdm3/greeter.dconf-defaults ]]; then
                log_info "Quitando el logotipo de Zorin en la pantalla de inicio de sesión (GDM)..."
                if [[ -f /etc/gdm3/greeter.dconf-defaults ]]; then
                    run_root cp -a /etc/gdm3/greeter.dconf-defaults "${BACKUP_DIR}/greeter.dconf-defaults.bak" 2>/dev/null || true
                    run_root sed -i "s|^logo=.*zorin.*|logo=''|I" /etc/gdm3/greeter.dconf-defaults 2>/dev/null || true
                    if [[ "${INSTALL_GDM}" != "true" ]]; then
                        run_root sed -i "s|^logo=.*|logo=''|" /etc/gdm3/greeter.dconf-defaults 2>/dev/null || true
                    fi
                fi
                if [[ "${INSTALL_GDM}" != "true" ]]; then
                    run_root mkdir -p /etc/dconf/db/gdm.d
                    printf "[org/gnome/login-screen]\nlogo=''\n" | run_root tee /etc/dconf/db/gdm.d/01-no-logo >/dev/null
                fi
                run_root dconf update 2>/dev/null || true
                log_ok "Logotipo de Zorin desactivado en GDM (respaldo en ${BACKUP_DIR}/greeter.dconf-defaults.bak)."
            fi
            if command -v flatpak >/dev/null 2>&1; then
                run_as_user bash ./tweaks.sh -F >/dev/null 2>&1 || true
                run_root flatpak override --filesystem=xdg-config/gtk-3.0 2>/dev/null || true
                run_root flatpak override --filesystem=xdg-config/gtk-4.0 2>/dev/null || true
            fi
            run_root bash ./tweaks.sh -s >/dev/null 2>&1 || true
            # ------------------------------------------------------------------
            # Respaldo de perfiles Firefox (chrome/ y user.js) en todas las rutas
            # antes de cualquier limpieza o instalación de tema Safari.
            # ------------------------------------------------------------------
            FF_PROFILE_BASES=(
                "${REAL_HOME}/.mozilla/firefox"
                "${REAL_HOME}/.var/app/org.mozilla.firefox/.mozilla/firefox"
                "${REAL_HOME}/snap/firefox/common/.mozilla/firefox"
            )
            FF_BACKUP_ROOT="${BACKUP_DIR}/firefox-chrome"
            FF_BACKED_UP=0
            for ff_base in "${FF_PROFILE_BASES[@]}"; do
                [[ -d "${ff_base}" ]] || continue
                while IFS= read -r -d '' ff_chrome; do
                    ff_profile="${ff_chrome%/chrome}"
                    ff_rel="${ff_profile#"${ff_base}/"}"
                    mkdir -p "${FF_BACKUP_ROOT}/${ff_rel}"
                    cp -a "${ff_chrome}" "${FF_BACKUP_ROOT}/${ff_rel}/"
                    if [[ -f "${ff_profile}/user.js" ]]; then
                        cp -a "${ff_profile}/user.js" "${FF_BACKUP_ROOT}/${ff_rel}/"
                    fi
                    log_info "Respaldo de perfil Firefox: ${ff_rel}"
                    FF_BACKED_UP=$((FF_BACKED_UP + 1))
                done < <(find "${ff_base}" -mindepth 2 -maxdepth 2 -type d -name chrome -print0 2>/dev/null)
            done
            if [[ "${FF_BACKED_UP}" -gt 0 ]]; then
                chown -R "${REAL_USER}:${REAL_GID}" "${FF_BACKUP_ROOT}" 2>/dev/null || true
                log_ok "Se respaldaron ${FF_BACKED_UP} perfil(es) de Firefox en ${FF_BACKUP_ROOT}."
            fi

            # ------------------------------------------------------------------
            # Firefox limpio (opcional si no se usa --keep-firefox): desinstalar
            # variantes previas e instalar Firefox nativo (.deb oficial de Mozilla).
            # ------------------------------------------------------------------
            if [[ "${KEEP_FIREFOX}" != "true" ]]; then
                log_warn "Eliminando por completo Firefox previo (.deb, Snap, Flatpak, AppImage) y todas sus carpetas/perfiles..."
                pkill -x firefox 2>/dev/null || true
                pkill -x firefox-bin 2>/dev/null || true
                pkill -x firefox-esr 2>/dev/null || true
                sleep 1
                pkill -9 -x firefox 2>/dev/null || true
                pkill -9 -x firefox-bin 2>/dev/null || true
                pkill -9 -x firefox-esr 2>/dev/null || true

                # 1) Snap
                if command -v snap >/dev/null 2>&1 && snap list firefox >/dev/null 2>&1; then
                    log_info "Desinstalando Firefox (Snap)..."
                    run_root snap remove --purge firefox >/dev/null 2>&1 || true
                fi

                # 2) Flatpak (sistema y usuario)
                if command -v flatpak >/dev/null 2>&1; then
                    if flatpak info org.mozilla.firefox >/dev/null 2>&1; then
                        log_info "Desinstalando Firefox (Flatpak sistema)..."
                        run_root flatpak uninstall -y --delete-data org.mozilla.firefox >/dev/null 2>&1 || true
                    fi
                    if run_as_user flatpak info org.mozilla.firefox >/dev/null 2>&1; then
                        log_info "Desinstalando Firefox (Flatpak usuario)..."
                        run_as_user flatpak uninstall -y --delete-data org.mozilla.firefox >/dev/null 2>&1 || true
                    fi
                fi

                # 3) APT / .deb
                wait_for_apt
                if dpkg-query -W -f='${Status}' firefox 2>/dev/null | grep -q "install ok installed" ||                    dpkg-query -W -f='${Status}' firefox-esr 2>/dev/null | grep -q "install ok installed"; then
                    log_info "Desinstalando Firefox (.deb/APT)..."
                    DEBIAN_FRONTEND=noninteractive run_root apt-get purge -y                         firefox firefox-esr 'firefox-l10n-*' 'firefox-locale-*' >/dev/null 2>&1 || true
                    wait_for_apt
                    DEBIAN_FRONTEND=noninteractive run_root apt-get autoremove -y >/dev/null 2>&1 || true
                fi

                # 4) AppImage / binarios manuales / accesos directos .desktop
                for ff_scan_dir in                     "${REAL_HOME}/.local/bin"                     "${REAL_HOME}/Applications"                     "${REAL_HOME}/Downloads"                     "${REAL_HOME}/Descargas"                     "/usr/local/bin"; do
                    if [[ -d "${ff_scan_dir}" ]]; then
                        run_root find "${ff_scan_dir}" -maxdepth 2 \( -iname "*firefox*.AppImage" -o -iname "firefox" -o -iname "firefox-esr" \) -delete 2>/dev/null || true
                    fi
                done
                run_root rm -f                     "/usr/share/applications/firefox.desktop"                     "/usr/share/applications/firefox-esr.desktop"                     "/var/lib/snapd/desktop/applications/firefox_firefox.desktop"                     "${REAL_HOME}/.local/share/applications/firefox.desktop"                     "${REAL_HOME}/.local/share/applications/firefox-esr.desktop"                     "${REAL_HOME}/.local/share/applications/firefox_firefox.desktop"                     "${REAL_HOME}/.local/share/applications/org.mozilla.firefox.desktop"                     "${REAL_HOME}/.local/share/applications/safari.desktop" 2>/dev/null || true

                # 5) Eliminar rastros de carpetas, perfiles y cachés
                run_root rm -rf                     "${REAL_HOME}/.mozilla/firefox"                     "${REAL_HOME}/.mozilla/extensions"                     "${REAL_HOME}/.cache/mozilla/firefox"                     "${REAL_HOME}/.var/app/org.mozilla.firefox"                     "${REAL_HOME}/snap/firefox"                     "/etc/firefox"                     "/etc/firefox-esr"                     "/usr/lib/firefox"                     "/usr/lib/firefox-esr"                     "/opt/firefox"                     "/opt/firefox-esr"                     "/root/.mozilla/firefox"                     "/root/.cache/mozilla/firefox" 2>/dev/null || true
                rmdir "${REAL_HOME}/.mozilla" 2>/dev/null || true
                rmdir "${REAL_HOME}/.cache/mozilla" 2>/dev/null || true
                log_ok "Limpieza completa de Firefox realizada."

                # 6) Instalar Firefox nativo (.deb oficial de Mozilla con pinning APT)
                log_info "Instalando Firefox nativo (.deb oficial de Mozilla)..."
                run_root install -d -m 0755 /etc/apt/keyrings
                MOZ_APT_OK=false
                if run_root wget -q https://packages.mozilla.org/apt/repo-signing-key.gpg -O /etc/apt/keyrings/packages.mozilla.org.asc 2>/dev/null &&                    [[ -s /etc/apt/keyrings/packages.mozilla.org.asc ]]; then
                    echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" |                         run_root tee /etc/apt/sources.list.d/mozilla.list >/dev/null
                    printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' |                         run_root tee /etc/apt/preferences.d/mozilla >/dev/null
                    wait_for_apt
                    run_root apt-get update -qq 2>/dev/null || true
                    wait_for_apt
                    if DEBIAN_FRONTEND=noninteractive run_root apt-get install -y firefox >/dev/null 2>&1; then
                        MOZ_APT_OK=true
                        log_ok "Firefox nativo (.deb de Mozilla) instalado."
                    fi
                fi

                if [[ "${MOZ_APT_OK}" != "true" ]]; then
                    log_warn "No se pudo instalar desde el repo oficial de Mozilla; intentando firefox-esr (.deb)..."
                    wait_for_apt
                    DEBIAN_FRONTEND=noninteractive run_root apt-get install -y firefox-esr >/dev/null 2>&1 || true
                fi
            else
                log_info "Conservando Firefox actual (--keep-firefox); cerrando instancias para aplicar el tema Safari..."
                pkill -x firefox 2>/dev/null || true
                pkill -x firefox-bin 2>/dev/null || true
                pkill -x firefox-esr 2>/dev/null || true
                sleep 1
            fi

            FF_BIN_CMD=""
            if command -v firefox >/dev/null 2>&1; then
                FF_BIN_CMD="firefox"
            elif command -v firefox-esr >/dev/null 2>&1; then
                FF_BIN_CMD="firefox-esr"
            fi

            if [[ -z "${FF_BIN_CMD}" ]]; then
                log_warn "No se encontró el binario de Firefox; omitiendo tema Safari para Firefox."
            else
                # 7) Generar un perfil limpio automáticamente si no existe ninguno
                if [[ -z "$(ls -d "${REAL_HOME}/.mozilla/firefox/"*.default* 2>/dev/null || true)" ]]; then
                    log_info "Creando perfil limpio de Firefox..."
                    run_as_user "${FF_BIN_CMD}" --headless -CreateProfile "default-release" >/dev/null 2>&1 ||                         timeout 8 run_as_user "${FF_BIN_CMD}" --headless >/dev/null 2>&1 || true
                    sleep 1
                fi

                # 8) Tema principal: vinceliuice/WhiteSur-firefox-theme
                WS_FF_OK=false
                WS_FF_TMP="$(mktemp -d)"
                register_tmp_dir "${WS_FF_TMP}"
                chown -R "${REAL_USER}:${REAL_GID}" "${WS_FF_TMP}" 2>/dev/null || true
                log_info "Instalando WhiteSur-firefox-theme (tema Safari principal)..."
                if clone_or_update "https://github.com/vinceliuice/WhiteSur-firefox-theme.git" "${WS_FF_TMP}/theme" &&                    [[ -f "${WS_FF_TMP}/theme/install.sh" ]]; then
                    if (cd "${WS_FF_TMP}/theme" && run_as_user bash ./install.sh); then
                        WS_FF_OK=true
                        log_ok "WhiteSur-firefox-theme instalado correctamente en Firefox."
                    else
                        log_warn "El instalador oficial de WhiteSur-firefox-theme falló; usando fallback Safari-Theme-for-Firefox..."
                    fi
                else
                    log_warn "No se pudo clonar WhiteSur-firefox-theme; usando fallback Safari-Theme-for-Firefox..."
                fi

                # 9) Fallback: diedummydie/Safari-Theme-for-Firefox
                if [[ "${WS_FF_OK}" != "true" ]]; then
                    SAFARI_FF_SRC="${SRC_DIR}/Safari-Theme-for-Firefox"
                    if ! clone_or_update "https://github.com/diedummydie/Safari-Theme-for-Firefox.git" "${SAFARI_FF_SRC}"; then
                        log_warn "Clonado de Safari-Theme-for-Firefox falló; intentando descarga ZIP..."
                        FF_ZIP_TMP="$(mktemp -d)"
                        register_tmp_dir "${FF_ZIP_TMP}"
                        if curl -fsSL -L "https://github.com/diedummydie/Safari-Theme-for-Firefox/archive/master.zip" --max-time 60 -o "${FF_ZIP_TMP}/safari-ff.zip" && [[ -s "${FF_ZIP_TMP}/safari-ff.zip" ]]; then
                            unzip -q -o "${FF_ZIP_TMP}/safari-ff.zip" -d "${FF_ZIP_TMP}/extract" 2>/dev/null || true
                            EXTRACTED_FF="$(find "${FF_ZIP_TMP}/extract" -maxdepth 2 -type f -name "userChrome.css" -exec dirname {} \; | head -n 1 || true)"
                            if [[ -n "${EXTRACTED_FF}" ]]; then
                                rm -rf "${SAFARI_FF_SRC}"
                                mv "${EXTRACTED_FF}" "${SAFARI_FF_SRC}"
                                chown -R "${REAL_USER}:${REAL_GID}" "${SAFARI_FF_SRC}" 2>/dev/null || true
                            fi
                        fi
                    fi

                    if [[ ! -f "${SAFARI_FF_SRC}/userChrome.css" || ! -d "${SAFARI_FF_SRC}/lib" ]]; then
                        log_warn "No se encontraron userChrome.css o lib en ${SAFARI_FF_SRC}; omitiendo tema Safari para Firefox."
                    else
                        FF_PROFILE_COUNT=0
                        for pf_glob in "${REAL_HOME}/.mozilla/firefox/"*.default*; do
                            [[ -d "${pf_glob}" ]] || continue
                            FF_PROFILE_COUNT=$((FF_PROFILE_COUNT + 1))
                            mkdir -p "${pf_glob}/chrome"
                            cp -f "${SAFARI_FF_SRC}/userChrome.css" "${pf_glob}/chrome/userChrome.css"
                            rm -rf "${pf_glob}/chrome/lib"
                            cp -a "${SAFARI_FF_SRC}/lib" "${pf_glob}/chrome/lib"
                            append_line_if_missing "${pf_glob}/user.js" "toolkit.legacyUserProfileCustomizations.stylesheets" 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'
                            chown -R "${REAL_USER}:${REAL_GID}" "${pf_glob}/chrome" "${pf_glob}/user.js" 2>/dev/null || true
                        done
                        if [[ "${FF_PROFILE_COUNT}" -eq 0 ]]; then
                            log_warn "No se pudo localizar el perfil de Firefox en ${REAL_HOME}/.mozilla/firefox/."
                        else
                            log_ok "Safari-Theme-for-Firefox (fallback) instalado en ${FF_PROFILE_COUNT} perfil(es) de Firefox."
                        fi
                    fi
                fi

                log_info "Temas de color recomendados para Firefox (instálalos desde Mozilla Add-ons):"
                log_info "  - Safari Adaptive Light: https://addons.mozilla.org/en-US/firefox/addon/safari-adapt-light/"
                log_info "  - Safari Adaptive Dark:  https://addons.mozilla.org/en-US/firefox/addon/safari-adapt-dark/"
                log_info "  - (Opcional) Reload in address bar: https://addons.mozilla.org/en-US/firefox/addon/reload-in-address-bar/"
            fi
        fi
    )
fi

# CSS: Panel delgado 28px sin cápsula en Quick Settings y logo Apple
run_root python3 - "${REAL_HOME}" << 'EOF'
import sys, glob, re

real_home = sys.argv[1]
NEW_CSS = """
/* MACOS_SLIM_PANEL_28PX: Barra superior delgada estilo macOS sin cápsula Quick Settings */
#panel {
    height: 28px !important;
    min-height: 28px !important;
    font-size: 9.5pt !important;
    font-weight: 500 !important;
}
#panel .panel-button {
    padding: 0 8px !important;
    margin: 0 !important;
    min-height: 28px !important;
    -natural-hpadding: 8px !important;
    -minimum-hpadding: 6px !important;
    background-color: transparent !important;
    border: none !important;
    box-shadow: none !important;
    border-radius: 6px !important;
}
#panel .panel-button:hover,
#panel .panel-button:active,
#panel .panel-button:checked {
    background-color: rgba(255, 255, 255, 0.14) !important;
    box-shadow: none !important;
}
#panel .clock-display, #panel .clock-display StLabel, #panel .clock {
    padding: 0 8px 0 4px !important;
    margin: 0 !important;
    font-size: 9.5pt !important;
    font-weight: 600 !important;
    font-feature-settings: "tnum" 1 !important;
    font-variant-numeric: tabular-nums !important;
    text-align: right !important;
    color: #FFFFFF !important;
}
#panel .panel-button .system-status-icon {
    icon-size: 14px !important;
    padding: 0 4px !important;
}
#panel #panelActivities,
#panel #panelActivities.panel-button {
    width: 0px !important;
    min-width: 0px !important;
    max-width: 0px !important;
    height: 0px !important;
    padding: 0px !important;
    margin: 0px !important;
    background-image: none !important;
    background-color: transparent !important;
    color: transparent !important;
    opacity: 0 !important;
}
#panel #panelActivities.panel-button *,
#panel #panelActivities.panel-button .workspace-dots,
#panel #panelActivities.panel-button .workspace-dot {
    background-color: transparent !important;
    background-image: none !important;
    border: none !important;
    box-shadow: none !important;
    color: transparent !important;
    width: 0px !important; height: 0px !important;
    min-width: 0px !important; min-height: 0px !important;
    margin: 0px !important; padding: 0px !important; spacing: 0px !important;
}
"""
POPUP_DARK_CSS = """
/* Quick Settings (Wi-Fi, Sonido, Brillo) y menús emergentes más opacos y legibles */
.quick-settings,
.popup-menu-content,
.popup-menu-boxpointer .popup-menu-content,
.candidate-popup-content,
.osd-window,
.modal-dialog {
    background-color: rgba(30, 30, 32, 0.90) !important;
    border: 1px solid rgba(255, 255, 255, 0.14) !important;
    box-shadow: 0 12px 32px rgba(0, 0, 0, 0.45) !important;
}
.quick-toggle-menu,
.quick-menu-toggle .quick-toggle-menu {
    background-color: rgba(40, 40, 44, 0.95) !important;
    border: 1px solid rgba(255, 255, 255, 0.12) !important;
}
"""
POPUP_LIGHT_CSS = """
/* Quick Settings (Wi-Fi, Sonido, Brillo) y menús emergentes claros más opacos */
.quick-settings,
.popup-menu-content,
.popup-menu-boxpointer .popup-menu-content,
.candidate-popup-content,
.osd-window,
.modal-dialog {
    background-color: rgba(245, 245, 247, 0.92) !important;
    border: 1px solid rgba(0, 0, 0, 0.12) !important;
    box-shadow: 0 12px 32px rgba(0, 0, 0, 0.22) !important;
}
.quick-toggle-menu,
.quick-menu-toggle .quick-toggle-menu {
    background-color: rgba(252, 252, 254, 0.96) !important;
    border: 1px solid rgba(0, 0, 0, 0.10) !important;
}
"""
for pat in [
    f"{real_home}/.local/share/themes/*/gnome-shell/gnome-shell.css",
    f"{real_home}/.themes/*/gnome-shell/gnome-shell.css",
    "/usr/share/themes/*/gnome-shell/gnome-shell.css",
]:
    for path in glob.glob(pat):
        if "Tahoe" not in path and "WhiteSur" not in path:
            continue
        popup_css = POPUP_LIGHT_CSS if "Light" in path or "light" in path else POPUP_DARK_CSS
        content = open(path, "r", encoding="utf-8", errors="ignore").read()
        content = re.sub(r"\n/\* MACOS_SLIM_PANEL_.*", "", content, flags=re.S)
        DOCK_CSS = """
/* MACOS_TAHOE_26_DOCK: Cápsula Liquid Glass casi transparente, sin contorno blanco */
#dashtodockContainer.bottom #dash .dash-background,
#dashtodockContainer.bottom.shrink #dash .dash-background,
#dashtodockContainer .dash-background,
#dockContainer .dash-background,
#dash .dash-background,
.dash-background {
    background-color: rgba(255, 255, 255, 0.08) !important;
    border: 0px none transparent !important;
    outline: none !important;
    border-radius: 22px !important;
    box-shadow: 0 4px 16px rgba(0, 0, 0, 0.12) !important;
    margin-bottom: 6px !important;
    padding: 4px 10px !important;
}
#dashtodockContainer .app-well-app-running-dot,
.dash-item-container .app-well-app-running-dot {
    width: 4px !important;
    height: 4px !important;
    margin-bottom: 3px !important;
    border-radius: 99px !important;
    background-color: rgba(255, 255, 255, 0.85) !important;
}
"""
        with open(path, "w", encoding="utf-8") as f:
            f.write(content.rstrip() + "\n" + NEW_CSS + "\n" + popup_css + "\n" + DOCK_CSS)
EOF

GTK_THEME_DARK="MacTahoe-Dark"
GTK_THEME_LIGHT="MacTahoe-Light"
for t in "MacTahoe-Dark-alt" "MacTahoe-Dark" "MacTahoe-dark" "MacTahoe-Dark-solid-alt" "WhiteSur-Dark-alt" "WhiteSur-Dark" "WhiteSur-dark"; do
    [[ -d "${REAL_HOME}/.themes/${t}" || -d "/usr/share/themes/${t}" ]] && { GTK_THEME_DARK="${t}"; break; }
done
for t in "MacTahoe-Light-alt" "MacTahoe-Light" "MacTahoe-light" "MacTahoe-Light-solid-alt" "WhiteSur-Light-alt" "WhiteSur-Light" "WhiteSur-light"; do
    [[ -d "${REAL_HOME}/.themes/${t}" || -d "/usr/share/themes/${t}" ]] && { GTK_THEME_LIGHT="${t}"; break; }
done
# Respaldo con comodín si las variantes usan otro sufijo
if [[ ! -d "${REAL_HOME}/.themes/${GTK_THEME_DARK}" && ! -d "/usr/share/themes/${GTK_THEME_DARK}" ]]; then
    _FOUND_DARK="$(find "${REAL_HOME}/.themes" /usr/share/themes -maxdepth 1 -type d \( -iname "MacTahoe*Dark*" -o -iname "WhiteSur*Dark*" \) ! -iname "*hdpi*" -printf "%f\n" 2>/dev/null | sort | head -n 1 || true)"
    [[ -n "${_FOUND_DARK}" ]] && GTK_THEME_DARK="${_FOUND_DARK}"
fi
if [[ ! -d "${REAL_HOME}/.themes/${GTK_THEME_LIGHT}" && ! -d "/usr/share/themes/${GTK_THEME_LIGHT}" ]]; then
    _FOUND_LIGHT="$(find "${REAL_HOME}/.themes" /usr/share/themes -maxdepth 1 -type d \( -iname "MacTahoe*Light*" -o -iname "WhiteSur*Light*" \) ! -iname "*hdpi*" -printf "%f\n" 2>/dev/null | sort | head -n 1 || true)"
    [[ -n "${_FOUND_LIGHT}" ]] && GTK_THEME_LIGHT="${_FOUND_LIGHT}"
fi

if clone_or_update "https://github.com/vinceliuice/MacTahoe-icon-theme.git" "${SRC_DIR}/MacTahoe-icon-theme" || \
   clone_or_update "https://github.com/vinceliuice/WhiteSur-icon-theme.git" "${SRC_DIR}/MacTahoe-icon-theme"; then
    (
        cd "${SRC_DIR}/MacTahoe-icon-theme"
        run_as_user bash ./install.sh -d "${REAL_HOME}/.icons" -t blue ${ICON_BOLD_FLAG} || \
            run_as_user bash ./install.sh -d "${REAL_HOME}/.icons" ${ICON_BOLD_FLAG} || true
        run_root cp -ru "${REAL_HOME}/.icons"/* /usr/share/icons/ 2>/dev/null || true
    )
fi

ICON_THEME_NAME="MacTahoe-dark"
for i in "MacTahoe-blue-dark" "MacTahoe-dark" "MacTahoe" "WhiteSur-dark" "WhiteSur"; do
    [[ -d "${REAL_HOME}/.icons/${i}" || -d "/usr/share/icons/${i}" ]] && { ICON_THEME_NAME="${i}"; break; }
done

CURSOR_THEME_NAME="WhiteSur-cursors"
MACTAHOE_CURSOR_FOUND=""
for mc in "MacTahoe-cursors" "MacTahoe-blue-cursors" "MacTahoe-dark-cursors"; do
    if [[ -d "${REAL_HOME}/.icons/${mc}" || -d "/usr/share/icons/${mc}" ]]; then
        MACTAHOE_CURSOR_FOUND="${mc}"
        break
    fi
done
if [[ "${USE_MACTAHOE_CURSOR}" == "true" && -n "${MACTAHOE_CURSOR_FOUND}" ]]; then
    CURSOR_THEME_NAME="${MACTAHOE_CURSOR_FOUND}"
    log_ok "Usando cursor nativo de MacTahoe: ${CURSOR_THEME_NAME}"
else
    if [[ "${USE_MACTAHOE_CURSOR}" == "true" ]]; then
        log_warn "No se encontró el cursor nativo de MacTahoe; usando WhiteSur-cursors como respaldo."
    fi
    if clone_or_update "https://github.com/vinceliuice/WhiteSur-cursors.git" "${SRC_DIR}/WhiteSur-cursors"; then
        if [[ -d "${SRC_DIR}/WhiteSur-cursors/dist" ]]; then
            cp -ru "${SRC_DIR}/WhiteSur-cursors/dist" "${REAL_HOME}/.icons/WhiteSur-cursors" 2>/dev/null || true
            run_root cp -ru "${SRC_DIR}/WhiteSur-cursors/dist" /usr/share/icons/WhiteSur-cursors 2>/dev/null || true
        fi
    fi
fi

run_as_user gsettings set org.gnome.desktop.interface accent-color 'blue' 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface clock-show-date true 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface gtk-theme "${GTK_THEME_DARK}" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.preferences theme "${GTK_THEME_DARK}" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface icon-theme "${ICON_THEME_NAME}" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface cursor-theme "${CURSOR_THEME_NAME}" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface cursor-size 24 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.preferences button-layout 'close,minimize,maximize:' 2>/dev/null || true

# Acento Azul (#0A84FF) + Bordes finos 1px en GTK3/GTK4 sin borrar reglas propias
python3 - "${REAL_HOME}" << 'EOF'
import sys, os, re

real_home = sys.argv[1]
ACCENT_CSS = """
/* MACOS_ACCENT_BLUE: Color de resalte Azul oficial de macOS (#0A84FF) */
@define-color accent_color #0A84FF;
@define-color accent_bg_color #0A84FF;
@define-color accent_fg_color #FFFFFF;
@define-color theme_selected_bg_color #0A84FF;
@define-color theme_selected_fg_color #FFFFFF;
selection { background-color: #0A84FF; color: #FFFFFF; }
"""
BORDERS_CSS = """
/* MACOS_THIN_BORDERS: Bordes finos (1px) y barras compactas estilo macOS (sin !important para GTK3/4) */
window.csd, window.csd decoration, window.solid-csd decoration {
    border: 1px solid rgba(255, 255, 255, 0.14);
    outline: none;
    box-shadow: 0 10px 30px rgba(0, 0, 0, 0.45), 0 0 0 1px rgba(0, 0, 0, 0.35);
}
headerbar, .titlebar { min-height: 32px; padding-top: 0px; padding-bottom: 0px; }
headerbar button, .titlebar button { margin-top: 2px; margin-bottom: 2px; }
"""
for rel in [".config/gtk-3.0/gtk.css", ".config/gtk-4.0/gtk.css"]:
    path = os.path.join(real_home, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    content = open(path, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(path) else ""
    content = re.sub(r"\n/\* MACOS_ACCENT_BLUE:.*", "", content, flags=re.S)
    content = re.sub(r"\n/\* MACOS_THIN_BORDERS:.*", "", content, flags=re.S)
    with open(path, "w", encoding="utf-8") as f:
        f.write(content.rstrip() + "\n" + ACCENT_CSS + "\n" + BORDERS_CSS)
EOF

# Merge no destructivo en gtk-3.0/settings.ini y .gtkrc-2.0
python3 - "${REAL_HOME}/.config/gtk-3.0/settings.ini" "${GTK_THEME_DARK}" "${ICON_THEME_NAME}" "${CURSOR_THEME_NAME}" << 'EOF'
import sys, os, configparser
path, theme, icon, cursor = sys.argv[1:5]
os.makedirs(os.path.dirname(path), exist_ok=True)
cp = configparser.RawConfigParser()
cp.optionxform = str
if os.path.exists(path):
    cp.read(path, encoding="utf-8")
if not cp.has_section("Settings"):
    cp.add_section("Settings")
cp.set("Settings", "gtk-theme-name", theme)
cp.set("Settings", "gtk-icon-theme-name", icon)
cp.set("Settings", "gtk-font-name", "SF Pro Text 11")
cp.set("Settings", "gtk-cursor-theme-name", cursor)
cp.set("Settings", "gtk-cursor-theme-size", "24")
cp.set("Settings", "gtk-application-prefer-dark-theme", "1")
cp.set("Settings", "gtk-decoration-layout", "close,minimize,maximize:")
existing_mods = cp.get("Settings", "gtk-modules").strip('"') if cp.has_option("Settings", "gtk-modules") else ""
mods = [m.strip() for m in existing_mods.split(":") if m.strip()]
if "appmenu-gtk-module" not in mods:
    mods.append("appmenu-gtk-module")
cp.set("Settings", "gtk-modules", '"' + ":".join(mods) + '"')
with open(path, "w", encoding="utf-8") as f:
    cp.write(f, space_around_delimiters=False)
EOF

write_managed_file "${REAL_HOME}/.gtkrc-2.0" "gtk-theme-name=\"${GTK_THEME_DARK}\"
gtk-icon-theme-name=\"${ICON_THEME_NAME}\"
gtk-font-name=\"SF Pro Text 11\"
gtk-cursor-theme-name=\"${CURSOR_THEME_NAME}\"
gtk-cursor-theme-size=24
gtk-modules=\"appmenu-gtk-module\""
append_line_if_missing "${REAL_HOME}/.gtkrc-2.0" "appmenu-gtk-module" 'gtk-modules="appmenu-gtk-module"'

# Tema Kvantum estilo macOS para aplicaciones Qt5/Qt6 (VLC, OBS, qBittorrent, etc.)
KVANTUM_DIR="${REAL_HOME}/.config/Kvantum"
KVANTUM_THEME_DARK=""
KVANTUM_THEME_LIGHT=""
mkdir -p "${KVANTUM_DIR}" "${REAL_HOME}/.config/qt5ct" "${REAL_HOME}/.config/qt6ct"
run_root mkdir -p /usr/share/Kvantum

if clone_or_update "https://github.com/vinceliuice/MacTahoe-kde.git" "${SRC_DIR}/MacTahoe-kde" ||    clone_or_update "https://github.com/vinceliuice/WhiteSur-kde.git" "${SRC_DIR}/MacTahoe-kde"; then
    if [[ -d "${SRC_DIR}/MacTahoe-kde/Kvantum" ]]; then
        cp -ru "${SRC_DIR}/MacTahoe-kde/Kvantum/"* "${KVANTUM_DIR}/" 2>/dev/null || true
        run_root cp -ru "${SRC_DIR}/MacTahoe-kde/Kvantum/"* /usr/share/Kvantum/ 2>/dev/null || true
    fi
fi

# Detectar variantes dark/light instaladas en Kvantum
for kt in "MacTahoeDark" "MacTahoe-Dark" "MacTahoe" "WhiteSurDark" "WhiteSur-dark" "WhiteSur"; do
    if [[ -d "${KVANTUM_DIR}/${kt}" || -d "/usr/share/Kvantum/${kt}" ]]; then
        KVANTUM_THEME_DARK="${kt}"
        break
    fi
done
for kt in "MacTahoeLight" "MacTahoe-Light" "MacTahoe" "WhiteSurLight" "WhiteSur"; do
    if [[ -d "${KVANTUM_DIR}/${kt}" || -d "/usr/share/Kvantum/${kt}" ]]; then
        KVANTUM_THEME_LIGHT="${kt}"
        break
    fi
done

if [[ -n "${KVANTUM_THEME_DARK}" ]]; then
    write_managed_file "${KVANTUM_DIR}/kvantum.kvconfig" "[General]
theme=${KVANTUM_THEME_DARK}"
    write_managed_file "${REAL_HOME}/.config/qt5ct/qt5ct.conf" "[Appearance]
icon_theme=${ICON_THEME_NAME}
style=kvantum

[Fonts]
fixed=\"SF Mono,11,-1,5,50,0,0,0,0,0\"
general=\"SF Pro Text,11,-1,5,50,0,0,0,0,0\""
    write_managed_file "${REAL_HOME}/.config/qt6ct/qt6ct.conf" "[Appearance]
icon_theme=${ICON_THEME_NAME}
style=kvantum

[Fonts]
fixed=\"SF Mono,11,-1,5,50,0,0,0,0,0\"
general=\"SF Pro Text,11,-1,5,50,0,0,0,0,0\""
    run_root chown -R "${REAL_USER}:${REAL_GID}" "${KVANTUM_DIR}" "${REAL_HOME}/.config/qt5ct" "${REAL_HOME}/.config/qt6ct" 2>/dev/null || true
    log_ok "Kvantum configurado con tema ${KVANTUM_THEME_DARK} (Qt5/Qt6)."
else
    log_warn "No se pudo obtener un tema Kvantum macOS (MacTahoe/WhiteSur)."
fi

if ! grep -q "^QT_STYLE_OVERRIDE=kvantum$" /etc/environment 2>/dev/null; then
    echo "QT_STYLE_OVERRIDE=kvantum" | run_root tee -a /etc/environment >/dev/null 2>&1 || true
fi
if ! grep -q "^QT_QPA_PLATFORMTHEME=qt5ct$" /etc/environment 2>/dev/null; then
    echo "QT_QPA_PLATFORMTHEME=qt5ct" | run_root tee -a /etc/environment >/dev/null 2>&1 || true
fi
log_ok "MacTahoe (${GTK_THEME_DARK}), panel 28px, bordes 1px e íconos aplicados."

# ==============================================================================
# FASE 6: LIMPIEZA DE EXTENSIONES CONFLICTIVAS
# ==============================================================================
log_info "=== [6/15] Limpiando extensiones conflictivas ==="
EXT_DIR="${REAL_HOME}/.local/share/gnome-shell/extensions"
if [[ -d "${EXT_DIR}/lg-driver@liquid-glass.test" ]]; then
    run_as_user gnome-extensions disable lg-driver@liquid-glass.test 2>/dev/null || true
    rm -rf "${EXT_DIR}/lg-driver@liquid-glass.test"
    log_ok "Eliminada extensión defectuosa lg-driver@liquid-glass.test"
fi
run_as_user gnome-extensions disable custom-accent-colors@demiskp 2>/dev/null || true
run_as_user gnome-extensions disable rounded-window-corners@fxgn 2>/dev/null || true
run_as_user gnome-extensions disable search-light@icedman.github.com 2>/dev/null || true
run_as_user gnome-extensions disable spotlight@nin 2>/dev/null || true
if [[ "${INSTALL_LIQUID_GLASS}" != "true" ]]; then
    run_as_user gnome-extensions disable liquid-glass@thinkingcoding1231.gmail.com 2>/dev/null || true
fi

# ==============================================================================
# FASE 7: EXTENSIONES GNOME (BARRA, GLOBAL MENU, MAGIC LAMP, LIQUID GLASS, DOCK)
# ==============================================================================
log_info "=== [7/15] Instalando extensiones GNOME ==="

MAGIC_UUID="compiz-alike-magic-lamp-effect@hermes83.github.com"
if clone_or_update "https://github.com/hermes83/compiz-alike-magic-lamp-effect.git" "${SRC_DIR}/compiz-alike-magic-lamp-effect"; then
    if [[ -f "${SRC_DIR}/compiz-alike-magic-lamp-effect/install.sh" ]]; then
        (cd "${SRC_DIR}/compiz-alike-magic-lamp-effect" && run_as_user bash ./install.sh) || {
            log_warn "Falló install.sh de Magic Lamp; copiando manualmente."
            rm -rf "${EXT_DIR}/${MAGIC_UUID}"
            cp -a "${SRC_DIR}/compiz-alike-magic-lamp-effect" "${EXT_DIR}/${MAGIC_UUID}"
            rm -rf "${EXT_DIR}/${MAGIC_UUID}/.git"
        }
    else
        rm -rf "${EXT_DIR}/${MAGIC_UUID}"
        cp -a "${SRC_DIR}/compiz-alike-magic-lamp-effect" "${EXT_DIR}/${MAGIC_UUID}"
        rm -rf "${EXT_DIR}/${MAGIC_UUID}/.git"
    fi
    [[ -d "${EXT_DIR}/${MAGIC_UUID}/schemas" ]] && run_as_user glib-compile-schemas "${EXT_DIR}/${MAGIC_UUID}/schemas/" || true
else
    install_gnome_ext "${MAGIC_UUID}" || true
fi

LG_UUID=""
if [[ "${INSTALL_LIQUID_GLASS}" == "true" ]]; then
    if [[ "${GNOME_MAJOR}" -ge 46 ]]; then
        if clone_or_update "https://github.com/ryohsuke1231/liquid-glass.git" "${SRC_DIR}/liquid-glass"; then
            CAND="liquid-glass@thinkingcoding1231.gmail.com"
            if [[ -d "${SRC_DIR}/liquid-glass/${CAND}" ]]; then
                rm -rf "${EXT_DIR}/${CAND}"
                cp -a "${SRC_DIR}/liquid-glass/${CAND}" "${EXT_DIR}/${CAND}"
                LG_UUID="${CAND}"
                log_ok "Liquid Glass (${LG_UUID}) instalado."
            fi
        fi
    else
        log_warn "ryohsuke1231/liquid-glass requiere GNOME Shell >= 46 (detectado ${GNOME_VER_RAW})."
    fi
fi

FILDEM_UUID="fildemGMenu@gonza.com"
if clone_or_update "https://github.com/sglbl/fildem-for-gnome46.git" "${SRC_DIR}/fildem-gnome46"; then
    if [[ -d "${SRC_DIR}/fildem-gnome46/${FILDEM_UUID}" ]]; then
        rm -rf "${EXT_DIR}/${FILDEM_UUID}"
        cp -a "${SRC_DIR}/fildem-gnome46/${FILDEM_UUID}" "${EXT_DIR}/${FILDEM_UUID}"
        [[ -d "${EXT_DIR}/${FILDEM_UUID}/schemas" ]] && run_as_user glib-compile-schemas "${EXT_DIR}/${FILDEM_UUID}/schemas/" || true
    fi
    run_as_user pip3 install --user --break-system-packages "${SRC_DIR}/fildem-gnome46" >/dev/null 2>&1 || \
        run_as_user pip3 install --user "${SRC_DIR}/fildem-gnome46" >/dev/null 2>&1 || true
fi

for u in \
    "just-perfection-desktop@just-perfection" \
    "logomenu@aryan_k" \
    "window-title-is-back@fthx" \
    "blur-my-shell@aunetx" \
    "clipboard-indicator@tudmotu.com"; do
    install_gnome_ext "${u}" || true
done

USE_ZORIN_DASH=false
if run_as_user gnome-extensions list 2>/dev/null | grep -q "zorin-dash@zorinos.com"; then
    USE_ZORIN_DASH=true
    log_ok "Se conservará zorin-dash@zorinos.com como Dock principal."
else
    install_gnome_ext "dash2dock-lite@icedman.github.com" || true
fi

run_root chown -R "${REAL_USER}:${REAL_GID}" "${EXT_DIR}" 2>/dev/null || true
run_as_user gsettings set org.gnome.shell disable-user-extensions false 2>/dev/null || true
run_as_user gnome-extensions disable ubuntu-dock@ubuntu.com 2>/dev/null || true
run_as_user gnome-extensions disable dash-to-dock@micxgx.gmail.com 2>/dev/null || true
run_as_user gnome-extensions disable app-menu-is-back@fthx 2>/dev/null || true
run_as_user gnome-extensions disable zorin-taskbar@zorinos.com 2>/dev/null || true
run_as_user gnome-extensions disable zorin-menu@zorinos.com 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/zorin-taskbar/panel-element-positions-monitors-sync true 2>/dev/null || true
CURRENT_DISABLED="$(run_as_user gsettings get org.gnome.shell disabled-extensions 2>/dev/null || echo "[]")"
UPDATED_DISABLED="$(python3 - "${CURRENT_DISABLED}" << 'PYDIS'
import sys, ast
raw = sys.argv[1].replace("@as ", "").strip()
try:
    lst = ast.literal_eval(raw) if raw else []
except Exception:
    lst = []
for ext in ["ubuntu-dock@ubuntu.com", "dash-to-dock@micxgx.gmail.com", "app-menu-is-back@fthx", "zorin-taskbar@zorinos.com", "zorin-menu@zorinos.com"]:
    if ext not in lst:
        lst.append(ext)
print(str(lst))
PYDIS
)"
run_as_user gsettings set org.gnome.shell disabled-extensions "${UPDATED_DISABLED}" 2>/dev/null || true

CORE_EXTS=(
    "user-theme@gnome-shell-extensions.gcampax.github.com"
    "compiz-alike-magic-lamp-effect@hermes83.github.com"
    "just-perfection-desktop@just-perfection"
    "logomenu@aryan_k"
    "window-title-is-back@fthx"
    "blur-my-shell@aunetx"
    "clipboard-indicator@tudmotu.com"
)
CURRENT_EXTS="$(run_as_user gsettings get org.gnome.shell enabled-extensions 2>/dev/null || echo "[]")"
UPDATED_EXTS="$(python3 - "${CURRENT_EXTS}" "${USE_ZORIN_DASH}" "${SESSION_TYPE}" "${FILDEM_UUID}" "${LG_UUID}" "${CORE_EXTS[@]}" << 'PYEXT'
import sys, ast
raw = sys.argv[1].replace("@as ", "").strip()
use_zorin = sys.argv[2] == "true"
session_type = sys.argv[3]
fildem_uuid = sys.argv[4]
lg_uuid = sys.argv[5]
core_exts = list(sys.argv[6:])
try:
    lst = ast.literal_eval(raw) if raw else []
except Exception:
    lst = []
for old in ["ubuntu-dock@ubuntu.com", "dash-to-dock@micxgx.gmail.com", "app-menu-is-back@fthx", "zorin-taskbar@zorinos.com", "zorin-menu@zorinos.com"]:
    if old in lst:
        lst.remove(old)
if session_type != "x11" and fildem_uuid in lst:
    lst.remove(fildem_uuid)
elif session_type == "x11" and fildem_uuid:
    core_exts.append(fildem_uuid)
if lg_uuid:
    core_exts.append(lg_uuid)
core_exts.append("zorin-dash@zorinos.com" if use_zorin else "dash2dock-lite@icedman.github.com")
for ext in core_exts:
    if ext and ext not in lst:
        lst.append(ext)
print(str(lst))
PYEXT
)"
run_as_user gsettings set org.gnome.shell enabled-extensions "${UPDATED_EXTS}" 2>/dev/null || true
for ext in "${CORE_EXTS[@]}"; do
    run_as_user gnome-extensions enable "${ext}" 2>/dev/null || true
done
if [[ "${SESSION_TYPE}" == "x11" ]]; then
    run_as_user gnome-extensions enable "${FILDEM_UUID}" 2>/dev/null || true
else
    run_as_user gnome-extensions disable "${FILDEM_UUID}" 2>/dev/null || true
    log_warn "Fildem Global Menu desactivado en Wayland para evitar cierres de sesión o bloqueos del Resumen."
fi
[[ -n "${LG_UUID}" ]] && run_as_user gnome-extensions enable "${LG_UUID}" 2>/dev/null || true

run_as_user gsettings set org.gnome.shell.extensions.user-theme name "${GTK_THEME_DARK}" 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/user-theme/name "'${GTK_THEME_DARK}'" 2>/dev/null || true

run_as_user gsettings set org.gnome.desktop.interface clock-show-weekday true 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface clock-show-date true 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.interface clock-show-seconds false 2>/dev/null || true
# Anclar el reloj en el extremo derecho absoluto (como macOS Tahoe)
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/panel-position 0 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/clock-menu-position 1 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/clock-menu-position-offset 20 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/activities-button false 2>/dev/null || true

run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/menu-button-icon-size 16 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/hide-icon-shadow true 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/use-custom-icon true 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/custom-icon-path "'/usr/share/pixmaps/apple-logo.svg'" 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/menu-button-position 0 2>/dev/null || true

run_as_user dconf write /org/gnome/shell/extensions/window-title-is-back/show-icon false 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/window-title-is-back/show-app true 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/window-title-is-back/show-title false 2>/dev/null || true

run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/panel/blur true 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/overview/blur true 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/dash-to-dock/blur false 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/applications/blur false 2>/dev/null || true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/popup/blur false 2>/dev/null || true

if [[ "${USE_ZORIN_DASH}" == "true" ]]; then
    run_as_user gnome-extensions enable zorin-dash@zorinos.com 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash dock-position 'BOTTOM' 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash extend-height false 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash dock-fixed false 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash autohide true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash intellihide true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash intellihide-mode 'FOCUS_APPLICATION_WINDOWS' 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash require-pressure-to-show false 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash dash-max-icon-size 48 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash show-apps-at-top true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash apply-custom-theme true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash custom-theme-shrink true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash animate-show-apps true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash show-trash true 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash transparency-mode 'FIXED' 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell.extensions.zorin-dash background-opacity 0.05 2>/dev/null || true
else
    run_as_user gnome-extensions enable dash2dock-lite@icedman.github.com 2>/dev/null || true
    D2D="/org/gnome/shell/extensions/dash2dock-lite"
    run_as_user dconf write "${D2D}/dock-location" 0 2>/dev/null || true
    run_as_user dconf write "${D2D}/icon-size" 44 2>/dev/null || true
    run_as_user dconf write "${D2D}/autohide-dash" true 2>/dev/null || true
    run_as_user dconf write "${D2D}/show-apps-icon" true 2>/dev/null || true
    run_as_user dconf write "${D2D}/apps-icon-front" true 2>/dev/null || true
    run_as_user dconf write "${D2D}/animation-magnify" 0.5 2>/dev/null || true
    run_as_user dconf write "${D2D}/animation-bounce" true 2>/dev/null || true
    run_as_user dconf write "${D2D}/apps-icon" "'/usr/share/pixmaps/launchpad-dark.svg'" 2>/dev/null || true
fi

# ==============================================================================
# FASE 8: SONIDOS macOS BIG SUR Y STARTUP CHIME
# ==============================================================================
log_info "=== [8/15] Instalando sonidos macOS Big Sur ==="
SOUND_DEST="${REAL_HOME}/.local/share/sounds/bigsur"
if clone_or_update "https://github.com/gxanshu/macos-bigsur-sound-theme-linux.git" "${SRC_DIR}/bigsur-sound"; then
    FOUND_SOUND="$(find "${SRC_DIR}/bigsur-sound" -type d -name "bigsur" | head -n 1 || true)"
    if [[ -n "${FOUND_SOUND}" ]]; then
        run_root cp -ru "${FOUND_SOUND}" /usr/share/sounds/ 2>/dev/null || true
        rm -rf "${SOUND_DEST}" && cp -a "${FOUND_SOUND}" "${SOUND_DEST}"
    fi
else
    log_warn "Clonado de sonidos falló; intentando descarga directa bigsur.zip..."
    rm -rf /tmp/bigsur.zip /tmp/bigsur-extract
    if curl -fsSL "https://github.com/gxanshu/macos-bigsur-sound-theme-linux/archive/refs/heads/main.zip" --max-time 60 -o /tmp/bigsur.zip && [[ -s /tmp/bigsur.zip ]]; then
        unzip -q -o /tmp/bigsur.zip -d /tmp/bigsur-extract 2>/dev/null || true
        FOUND_SOUND="$(find /tmp/bigsur-extract -type d -name "bigsur" | head -n 1 || true)"
        if [[ -n "${FOUND_SOUND}" ]]; then
            run_root cp -ru "${FOUND_SOUND}" /usr/share/sounds/ 2>/dev/null || true
            rm -rf "${SOUND_DEST}" && cp -a "${FOUND_SOUND}" "${SOUND_DEST}"
        fi
        rm -rf /tmp/bigsur.zip /tmp/bigsur-extract
    fi
fi
run_as_user gsettings set org.gnome.desktop.sound theme-name 'bigsur' 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.sound event-sounds true 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.sound input-feedback-sounds true 2>/dev/null || true

write_managed_file "${REAL_HOME}/.config/autostart/macos-startup-chime.desktop" '[Desktop Entry]
Type=Application
Name=macOS Startup Chime
Exec=sh -c "paplay /usr/share/sounds/bigsur/stereo/desktop-login.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/service-login.oga 2>/dev/null || true"
X-GNOME-Autostart-enabled=true'

# ==============================================================================
# FASE 9: PLYMOUTH (PANTALLA DE ARRANQUE APPLE)
# ==============================================================================
if [[ "${INSTALL_PLYMOUTH}" == "true" ]]; then
    log_info "=== [9/15] Instalando tema Apple Mac Plymouth ==="
    if clone_or_update "https://github.com/navisjayaseelan/apple-mac-plymouth.git" "${SRC_DIR}/apple-mac-plymouth"; then
        PLY_SRC="${SRC_DIR}/apple-mac-plymouth/apple-mac-plymouth"
        if [[ -d "${PLY_SRC}" ]]; then
            run_root cp -ru "${PLY_SRC}" /usr/share/plymouth/themes/
            PLY_FILE="$(find /usr/share/plymouth/themes/apple-mac-plymouth -name "*.plymouth" | head -n 1 || true)"
            if [[ -n "${PLY_FILE}" ]]; then
                run_root update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth "${PLY_FILE}" 100
                run_root update-alternatives --set default.plymouth "${PLY_FILE}"
                command -v update-initramfs >/dev/null 2>&1 && run_root update-initramfs -u >/dev/null 2>&1 || true
                log_ok "Plymouth macOS instalado."
            fi
        fi
    fi
else
    log_info "=== [9/15] Plymouth omitido (--no-plymouth) ==="
fi

# ==============================================================================
# FASE 10: APPS CON DESCARGA DINÁMICA (LOCALSEND, APPLE TV, APPLE MUSIC, OFFICE)
#          --no-sandbox se aplica únicamente al fallback de AppImage
# ==============================================================================
APP_DIR="${REAL_HOME}/.local/share/applications"
APP_ICON_DIR="${REAL_HOME}/.local/share/icons/hicolor/256x256/apps"
SCALABLE_APP_DIR="${REAL_HOME}/.local/share/icons/hicolor/scalable/apps"
BIN_DIR="${REAL_HOME}/.local/bin"
IPTV_CFG_DIR="${REAL_HOME}/.config/iptvnator"

if [[ "${INSTALL_APPS}" == "true" ]]; then
    log_info "=== [10/15] Instalando LocalSend, Apple TV, Apple Music, Office, Safari y Finder ==="

    # Descarga de iconos reales de alta calidad (SVG/PNG) desde fuentes externas (dashboard-icons)
    # con fallback local embebido solo si no hay conexión o el recurso no responde.
    log_info "Descargando iconos reales para el Dock (Apple TV, Apple Music, Safari, Office, LocalSend)..."

    ICON_APPLEMUSIC="$(download_valid_icon "${APP_ICON_DIR}/applemusic"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/apple-music.svg"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/apple-music.png" || true)"
    if [[ -z "${ICON_APPLEMUSIC}" ]]; then
        cat > "${APP_ICON_DIR}/applemusic.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="am" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#FF5E7E"/><stop offset="100%" stop-color="#FF2D55"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#am)"/><path fill="#FFF" d="M368 122c0-10.5-9.2-18.3-19.6-16.3l-152 29c-8.3 1.6-14.4 8.9-14.4 17.4v185.3c-10.2-6.8-23.3-10.4-37.3-9.1-27.1 2.5-48.7 23.6-50.5 50.1-2.1 31.2 22.8 56.6 53.8 56.6 29.8 0 54-23.7 54-53.5V212l134-25.6v118c-10.2-6.8-23.3-10.4-37.3-9.1-27.1 2.5-48.7 23.6-50.5 50.1-2.1 31.2 22.8 56.6 53.8 56.6 29.8 0 54-23.7 54-53.5V122z"/></svg>
EOF
        ICON_APPLEMUSIC="${APP_ICON_DIR}/applemusic.svg"
    fi

    ICON_APPLETV="$(download_valid_icon "${APP_ICON_DIR}/appletv" \
        "https://thumb.wikimedia.org/wikipedia/commons/thumb/9/91/Apple_TV.png/960px-Apple_TV.png?utm_source=commons.wikimedia.org&utm_campaign=index&utm_content=thumbnail&_=20251106192233" \
        "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/apple-tv-plus.svg" \
        "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/apple-tv-plus.png" \
        "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/apple-tv.svg" \
        "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/apple-tv.png" || true)"
    if [[ -n "${ICON_APPLETV}" ]]; then
        if [[ "${ICON_APPLETV}" == *.png ]]; then
            rm -f "${APP_ICON_DIR}/appletv.svg" "${SCALABLE_APP_DIR}/appletv.svg" 2>/dev/null || true
        fi
        log_ok "Logo de Apple TV descargado: ${ICON_APPLETV}"
    else
        log_warn "No se pudo descargar el logo externo de Apple TV; usando SVG embebido de respaldo."
        cat > "${APP_ICON_DIR}/appletv.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="atv" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#2C2C2E"/><stop offset="100%" stop-color="#000000"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#atv)"/><path fill="#FFF" d="M168.5 190c-12 21-29 20-29 20s-2-15 9-29c10-13 26-14 26-14s3 11-6 23zm-6.5 29c14 0 20 9 30 9s18-9 31-9c12 0 25 7 32 18-28 16-23 53 5 64-7 17-16 33-28 45-11 11-18 11-28 4-11-6-21-6-32 0-10 6-18 6-28-4-16-16-29-46-29-73 0-32 21-54 47-54zm95-14h28v26h23v21h-23v55c0 11 5 16 15 16 4 0 8-1 8-1v21s-6 2-15 2c-22 0-36-12-36-35v-58h-16v-21h16v-26zm62 26h29l23 82h1l23-82h28l-37 110h-30l-37-110z"/></svg>
EOF
        ICON_APPLETV="${APP_ICON_DIR}/appletv.svg"
    fi

    ICON_OFFICE="$(download_valid_icon "${APP_ICON_DIR}/office"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/microsoft-office.svg"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/microsoft-office.png"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/onlyoffice.svg"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/onlyoffice.png" || true)"
    if [[ -z "${ICON_OFFICE}" ]]; then
        cat > "${APP_ICON_DIR}/office.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="off" x1="0%" y1="0%" x2="100%" y2="100%"><stop offset="0%" stop-color="#FF6A00"/><stop offset="100%" stop-color="#D83B01"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#off)"/><path fill="#FFF" d="M148 156l142-48 82 26v244l-82 24-142-50 142 18V168l-92 22v138l-50 28V156z"/></svg>
EOF
        ICON_OFFICE="${APP_ICON_DIR}/office.svg"
    fi

    ICON_SAFARI="$(download_valid_icon "${APP_ICON_DIR}/safari"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/safari.svg"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/safari.png" || true)"
    if [[ -z "${ICON_SAFARI}" ]]; then
        cat > "${APP_ICON_DIR}/safari.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="saf" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#1E90FF"/><stop offset="100%" stop-color="#0066CC"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="#FFF"/><circle cx="256" cy="256" r="210" fill="url(#saf)"/><polygon points="256,256 365,147 285,285" fill="#FF3B30"/><polygon points="256,256 147,365 227,227" fill="#FFF"/></svg>
EOF
        ICON_SAFARI="${APP_ICON_DIR}/safari.svg"
    fi

    ICON_LOCALSEND="$(download_valid_icon "${APP_ICON_DIR}/localsend"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/localsend.svg"         "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/localsend.png" || true)"
    if [[ -z "${ICON_LOCALSEND}" ]]; then
        cat > "${APP_ICON_DIR}/localsend.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><rect width="512" height="512" rx="115" fill="#008080"/><circle cx="256" cy="256" r="150" fill="none" stroke="#FFF" stroke-width="28"/><circle cx="256" cy="256" r="85" fill="none" stroke="#FFF" stroke-width="28"/><circle cx="256" cy="256" r="32" fill="#FFF"/></svg>
EOF
        ICON_LOCALSEND="${APP_ICON_DIR}/localsend.svg"
    fi

    cp -f "${APP_ICON_DIR}"/*.svg "${SCALABLE_APP_DIR}/" 2>/dev/null || true

    # LocalSend (Flatpak -> .deb -> AppImage con --no-sandbox solo en AppImage)
    LOCALSEND_CMD=""
    if command -v flatpak >/dev/null 2>&1; then
        log_info "Instalando LocalSend desde Flathub (puede tardar unos minutos)..."
        if run_root flatpak install -y --noninteractive flathub org.localsend.localsend_app >/dev/null 2>&1; then
            LOCALSEND_CMD="flatpak run org.localsend.localsend_app"
        fi
    fi
    if [[ -z "${LOCALSEND_CMD}" ]]; then
        if [[ -x "/usr/bin/localsend_app" ]]; then
            LOCALSEND_CMD="/usr/bin/localsend_app"
        elif fetch_latest_github_asset "localsend/localsend" "linux-x86[-_]64\.deb$" "/tmp/localsend.deb"; then
            wait_for_apt
            run_root dpkg -i /tmp/localsend.deb >/dev/null 2>&1 || run_root apt-get install -f -y -qq >/dev/null 2>&1 || true
            rm -f /tmp/localsend.deb
            command -v localsend_app >/dev/null 2>&1 && LOCALSEND_CMD="$(command -v localsend_app)"
        fi
    fi
    if [[ -z "${LOCALSEND_CMD}" ]]; then
        if [[ ! -s "${BIN_DIR}/localsend" ]]; then
            fetch_latest_github_asset "localsend/localsend" "linux-x86[-_]64\.AppImage$" "${BIN_DIR}/localsend" ||                 curl -fsSL -L "https://github.com/localsend/localsend/releases/download/v1.15.4/LocalSend-1.15.4-linux-x86_64.AppImage" -o "${BIN_DIR}/localsend" || true
            chmod +x "${BIN_DIR}/localsend" 2>/dev/null || true
        fi
        LOCALSEND_CMD="${BIN_DIR}/localsend --no-sandbox"
    fi
    if command -v ufw >/dev/null 2>&1; then
        run_root ufw allow 53317/tcp >/dev/null 2>&1 || true
        run_root ufw allow 53317/udp >/dev/null 2>&1 || true
    fi

    # Apple TV (IPTVnator: .deb prioritario sin --no-sandbox; AppImage con --no-sandbox)
    if [[ ! -x "/usr/bin/iptvnator" && ! -x "${BIN_DIR}/iptvnator" ]]; then
        if fetch_latest_github_asset "4gray/iptvnator" "(amd64|x86_64).*\.deb$" "/tmp/iptvnator.deb"; then
            wait_for_apt
            run_root dpkg -i /tmp/iptvnator.deb >/dev/null 2>&1 || run_root apt-get install -f -y -qq >/dev/null 2>&1 || true
            rm -f /tmp/iptvnator.deb
        fi
    fi
    IPTV_SANDBOX_FLAG=""
    if [[ -x "/usr/bin/iptvnator" ]]; then
        IPTV_BIN="/usr/bin/iptvnator"
    elif [[ -x "${BIN_DIR}/iptvnator" ]]; then
        IPTV_BIN="${BIN_DIR}/iptvnator"
        IPTV_SANDBOX_FLAG="--no-sandbox "
    else
        fetch_latest_github_asset "4gray/iptvnator" "(x86_64|amd64).*\.AppImage$" "${BIN_DIR}/iptvnator" ||             curl -fsSL -L "https://github.com/4gray/iptvnator/releases/download/v0.16.0/iptvnator-0.16.0-linux-x86_64.AppImage" -o "${BIN_DIR}/iptvnator" ||             curl -fsSL -L "https://github.com/4gray/iptvnator/releases/download/v0.14.0/iptvnator-0.14.0-linux-x86_64.AppImage" -o "${BIN_DIR}/iptvnator" || true
        chmod +x "${BIN_DIR}/iptvnator" 2>/dev/null || true
        IPTV_BIN="${BIN_DIR}/iptvnator"
        IPTV_SANDBOX_FLAG="--no-sandbox "
    fi
    IPTV_EXEC="${IPTV_BIN} ${IPTV_SANDBOX_FLAG}--ozone-platform=x11 %U"

    preserve_or_write "${IPTV_CFG_DIR}/store.json" '{"playlists": [{"id": "spa", "name": "📺 Canales en Español", "url": "https://iptv-org.github.io/iptv/languages/spa.m3u", "autoRefresh": true}], "settings": {"player": "html5", "theme": "dark"}}'

    # Apple Music (Zuno: .deb prioritario sin --no-sandbox; AppImage con --no-sandbox)
    if [[ ! -x "/usr/bin/zuno" && ! -x "${BIN_DIR}/zuno" ]]; then
        if fetch_latest_github_asset "noFAYZ/zuno" "(amd64|x86_64).*\.deb$" "/tmp/zuno.deb"; then
            wait_for_apt
            run_root dpkg -i /tmp/zuno.deb >/dev/null 2>&1 || run_root apt-get install -f -y -qq >/dev/null 2>&1 || true
            rm -f /tmp/zuno.deb
        fi
    fi
    ZUNO_SANDBOX_FLAG=""
    if [[ -x "/usr/bin/zuno" ]]; then
        ZUNO_BIN="/usr/bin/zuno"
    elif [[ -x "${BIN_DIR}/zuno" ]]; then
        ZUNO_BIN="${BIN_DIR}/zuno"
        ZUNO_SANDBOX_FLAG="--no-sandbox "
    else
        fetch_latest_github_asset "noFAYZ/zuno" "(amd64|x86_64).*\.AppImage$" "${BIN_DIR}/zuno" ||             curl -fsSL -L "https://github.com/noFAYZ/zuno/releases/download/v1.4.0/Zuno_1.4.0_amd64.AppImage" -o "${BIN_DIR}/zuno" || true
        chmod +x "${BIN_DIR}/zuno" 2>/dev/null || true
        ZUNO_BIN="${BIN_DIR}/zuno"
        ZUNO_SANDBOX_FLAG="--no-sandbox "
    fi
    if [[ "${SESSION_TYPE}" == "wayland" ]]; then
        ZUNO_ENV="env __NV_DISABLE_EXPLICIT_SYNC=1"
    else
        ZUNO_ENV="env WEBKIT_DISABLE_DMABUF_RENDERER=1"
    fi

    # ONLYOFFICE Flatpak
    if command -v flatpak >/dev/null 2>&1; then
        log_info "Instalando ONLYOFFICE desde Flathub (puede tardar unos minutos)..."
        run_root flatpak install -y --noninteractive flathub org.onlyoffice.desktopeditors >/dev/null 2>&1 || true
    fi

    write_managed_file "${APP_DIR}/localsend.desktop" "[Desktop Entry]
Name=LocalSend (AirDrop)
GenericName=Transferencia de Archivos
Comment=Comparte archivos en red local al estilo AirDrop
Exec=${LOCALSEND_CMD} %U
Icon=${ICON_LOCALSEND}
Terminal=false
Type=Application
Categories=Network;FileTransfer;
StartupNotify=true"

    write_managed_file "${REAL_HOME}/.config/autostart/localsend.desktop" "[Desktop Entry]
Type=Application
Name=LocalSend (AirDrop en bandeja)
Comment=Inicia LocalSend oculto en la bandeja del sistema
Exec=${LOCALSEND_CMD} --hidden
Icon=${ICON_LOCALSEND}
X-GNOME-Autostart-enabled=true"

    write_managed_file "${APP_DIR}/appletv.desktop" "[Desktop Entry]
Name=Apple TV
GenericName=Reproductor de Video
Comment=Apple TV powered by IPTVnator
Exec=${IPTV_EXEC}
Icon=${ICON_APPLETV}
StartupWMClass=iptvnator
Terminal=false
Type=Application
Categories=AudioVideo;Video;Player;
MimeType=video/*;
StartupNotify=true"

    if [[ -f "/usr/share/applications/iptvnator.desktop" ]]; then
        cp "/usr/share/applications/iptvnator.desktop" "${APP_DIR}/iptvnator.desktop"
        grep -q "^NoDisplay=" "${APP_DIR}/iptvnator.desktop" \
            && sed -i 's/^NoDisplay=.*/NoDisplay=true/' "${APP_DIR}/iptvnator.desktop" \
            || echo "NoDisplay=true" >> "${APP_DIR}/iptvnator.desktop"
    fi

    write_managed_file "${APP_DIR}/applemusic.desktop" "[Desktop Entry]
Name=Apple Music
GenericName=Reproductor de Música
Comment=Apple Music powered by Zuno
Exec=${ZUNO_ENV} ${ZUNO_BIN} ${ZUNO_SANDBOX_FLAG}%U
Icon=${ICON_APPLEMUSIC}
Terminal=false
Type=Application
Categories=Audio;Music;Player;AudioVideo;
MimeType=audio/*;
StartupNotify=true"

    write_managed_file "${APP_DIR}/office.desktop" "[Desktop Entry]
Name=Office
GenericName=Suite de Oficina
Comment=ONLYOFFICE Desktop Editors
Exec=flatpak run org.onlyoffice.desktopeditors %U
Icon=${ICON_OFFICE}
Terminal=false
Type=Application
Categories=Office;
MimeType=application/vnd.openxmlformats-officedocument.*;
StartupNotify=true"

    # Detectar binario real de Firefox (nativo, ESR, Flatpak o Snap) y WMClass
    FF_EXEC="firefox %u"
    FF_WMCLASS="firefox"
    if ! command -v firefox >/dev/null 2>&1; then
        if command -v firefox-esr >/dev/null 2>&1; then
            FF_EXEC="firefox-esr %u"
            FF_WMCLASS="firefox-esr"
        elif command -v flatpak >/dev/null 2>&1 && run_as_user flatpak info org.mozilla.firefox >/dev/null 2>&1; then
            FF_EXEC="flatpak run org.mozilla.firefox %u"
            FF_WMCLASS="org.mozilla.firefox"
        fi
    fi

    # Sobrescribir los .desktop reales de Firefox en ~/.local/share/applications
    # (incluyendo Name[...] localizados) para que GNOME muestre icono y nombre "Safari"
    # tanto en el menú de aplicaciones como en la ventana abierta del Dock.
    SAFARI_OVERRIDDEN=false
    for sys_ff in         "/usr/share/applications/firefox.desktop"         "/usr/share/applications/firefox-esr.desktop"         "/var/lib/snapd/desktop/applications/firefox_firefox.desktop"         "/var/lib/flatpak/exports/share/applications/org.mozilla.firefox.desktop"         "${REAL_HOME}/.local/share/flatpak/exports/share/applications/org.mozilla.firefox.desktop"; do
        if [[ -f "${sys_ff}" ]]; then
            dest_ff="${APP_DIR}/$(basename "${sys_ff}")"
            cp -f "${sys_ff}" "${dest_ff}"
            # Quitar nombres/iconos/comentarios localizados que pisan el renombre a Safari
            sed -i '/^Name\[/d; /^GenericName\[/d; /^Comment\[/d' "${dest_ff}"
            # Actualizar entradas en la sección [Desktop Entry] (primera coincidencia)
            sed -i '0,/^Name=.*/s//Name=Safari/' "${dest_ff}"
            sed -i '0,/^GenericName=.*/s//GenericName=Navegador Web/' "${dest_ff}"
            sed -i "0,/^Icon=.*/s||Icon=${ICON_SAFARI}|" "${dest_ff}"
            chmod +x "${dest_ff}" 2>/dev/null || true
            chown "${REAL_USER}:${REAL_GID}" "${dest_ff}" 2>/dev/null || true
            SAFARI_OVERRIDDEN=true
        fi
    done

    SAFARI_NODISPLAY="false"
    [[ "${SAFARI_OVERRIDDEN}" == "true" ]] && SAFARI_NODISPLAY="true"

    write_managed_file "${APP_DIR}/safari.desktop" "[Desktop Entry]
Name=Safari
GenericName=Navegador Web
Comment=Firefox personalizado como Safari
Exec=${FF_EXEC}
Icon=${ICON_SAFARI}
Terminal=false
Type=Application
Categories=Network;WebBrowser;
StartupWMClass=${FF_WMCLASS}
StartupNotify=true
NoDisplay=${SAFARI_NODISPLAY}"

    if [[ -f "/usr/share/applications/org.gnome.Nautilus.desktop" ]]; then
        cp "/usr/share/applications/org.gnome.Nautilus.desktop" "${APP_DIR}/org.gnome.Nautilus.desktop"
        sed -i 's/^Name=.*/Name=Finder/g' "${APP_DIR}/org.gnome.Nautilus.desktop"
    fi
    chmod +x "${APP_DIR}/"*.desktop 2>/dev/null || true
    run_as_user update-desktop-database "${APP_DIR}" 2>/dev/null || true
    run_as_user gtk-update-icon-cache -f "${REAL_HOME}/.local/share/icons/hicolor" 2>/dev/null || true
    run_as_user gsettings set org.gnome.shell favorite-apps "['org.gnome.Nautilus.desktop', 'safari.desktop', 'applemusic.desktop', 'appletv.desktop', 'office.desktop', 'localsend.desktop', 'org.gnome.Terminal.desktop']" 2>/dev/null || true
    log_ok "Aplicaciones configuradas en el Dock."
else
    log_info "=== [10/15] Apps omitidas (--no-apps) ==="
fi

# ==============================================================================
# FASE 11: FONDOS (WHITESUR + MOJAVE + OPCIONAL LINUX_DYNAMIC_WALLPAPERS)
# ==============================================================================
log_info "=== [11/15] Instalando fondos de pantalla ==="
BG_DIR="${REAL_HOME}/.local/share/backgrounds"
run_root timedatectl set-ntp true 2>/dev/null || true

if clone_or_update "https://github.com/vinceliuice/WhiteSur-wallpapers.git" "${SRC_DIR}/WhiteSur-wallpapers"; then
    (
        cd "${SRC_DIR}/WhiteSur-wallpapers"
        WS_SCREEN="1080p"
        [[ "${SCREEN_WIDTH:-1920}" -ge 2560 ]] && WS_SCREEN="2k"
        [[ "${SCREEN_WIDTH:-1920}" -ge 3840 ]] && WS_SCREEN="4k"
        if [[ -f "./install-wallpapers.sh" ]]; then
            run_as_user bash ./install-wallpapers.sh -s "${WS_SCREEN}" >/dev/null 2>&1 || true
        fi
        if [[ -f "./install-gnome-backgrounds.sh" ]]; then
            run_root bash ./install-gnome-backgrounds.sh -s "${WS_SCREEN}" >/dev/null 2>&1 || true
        fi
        cp -ru "${SRC_DIR}/WhiteSur-wallpapers/4k/"* "${BG_DIR}/WhiteSur/" 2>/dev/null || \
            find "${SRC_DIR}/WhiteSur-wallpapers" -maxdepth 2 \( -iname "*.jpg" -o -iname "*.png" \) -exec cp -u {} "${BG_DIR}/WhiteSur/" \; 2>/dev/null || true
    )
fi
if clone_or_update "https://github.com/japamax/gnome-kde-dynamic-wallpaper-mojave.git" "${SRC_DIR}/mojave-dynamic"; then
    cp -ru "${SRC_DIR}/mojave-dynamic/"* "${BG_DIR}/Mojave-Dynamic/" 2>/dev/null || true
    if [[ -d "${SRC_DIR}/mojave-dynamic/mojave" ]]; then
        run_root mkdir -p /usr/share/dynamicwallpapers/mojave-solar/contents/images \
                         /usr/share/dynamicwallpapers/mojave-timed/contents \
                         /usr/share/backgrounds/macOS \
                         /usr/share/gnome-background-properties
        run_root cp -ru "${SRC_DIR}/mojave-dynamic/mojave/"* /usr/share/dynamicwallpapers/mojave-solar/contents/images/ 2>/dev/null || true
        run_root chmod 755 /usr/share/dynamicwallpapers/mojave-solar/contents/images 2>/dev/null || true
        run_root chmod 644 /usr/share/dynamicwallpapers/mojave-solar/contents/images/* 2>/dev/null || true
        run_root ln -sfn /usr/share/dynamicwallpapers/mojave-solar/contents/images /usr/share/dynamicwallpapers/mojave-timed/contents/images
        run_root ln -sfn /usr/share/dynamicwallpapers/mojave-solar/contents/images /usr/share/backgrounds/macOS/mojave
        [[ -f "${SRC_DIR}/mojave-dynamic/mojave-solar.json" ]] && {
            run_root cp -f "${SRC_DIR}/mojave-dynamic/mojave-solar.json" /usr/share/dynamicwallpapers/mojave-solar/metadata.json
            run_root chmod 644 /usr/share/dynamicwallpapers/mojave-solar/metadata.json
        }
        [[ -f "${SRC_DIR}/mojave-dynamic/mojave-timed.json" ]] && {
            run_root cp -f "${SRC_DIR}/mojave-dynamic/mojave-timed.json" /usr/share/dynamicwallpapers/mojave-timed/metadata.json
            run_root chmod 644 /usr/share/dynamicwallpapers/mojave-timed/metadata.json
        }
        [[ -f "${SRC_DIR}/mojave-dynamic/mojave-timed.xml" ]] && {
            run_root cp -f "${SRC_DIR}/mojave-dynamic/mojave-timed.xml" /usr/share/backgrounds/macOS/mojave-timed.xml
            run_root chmod 644 /usr/share/backgrounds/macOS/mojave-timed.xml
        }
        [[ -f "${SRC_DIR}/mojave-dynamic/mojave.xml" ]] && {
            run_root cp -f "${SRC_DIR}/mojave-dynamic/mojave.xml" /usr/share/gnome-background-properties/mojave.xml
            run_root chmod 644 /usr/share/gnome-background-properties/mojave.xml
        }
        log_ok "Mojave dinámico registrado en Configuración -> Fondo (mojave.xml)."
    fi
fi

if [[ "${ENABLE_DYNAMIC_HD}" == "true" ]]; then
    run_as_user gsettings set org.gnome.settings-daemon.plugins.color night-light-enabled true 2>/dev/null || true
    run_as_user gsettings set org.gnome.settings-daemon.plugins.color night-light-schedule-automatic true 2>/dev/null || true
    if clone_or_update "https://github.com/saint-13/Linux_Dynamic_Wallpapers.git" "${SRC_DIR}/Linux_Dynamic_Wallpapers"; then
        [[ -d "${SRC_DIR}/Linux_Dynamic_Wallpapers/Dynamic_Wallpapers" ]] && \
            run_root cp -ru "${SRC_DIR}/Linux_Dynamic_Wallpapers/Dynamic_Wallpapers/"* /usr/share/backgrounds/Dynamic_Wallpapers/ 2>/dev/null || true
        [[ -d "${SRC_DIR}/Linux_Dynamic_Wallpapers/xml" ]] && \
            run_root cp -ru "${SRC_DIR}/Linux_Dynamic_Wallpapers/xml/"* /usr/share/gnome-background-properties/ 2>/dev/null || true
    fi
    DYN_XML="$(find /usr/share/backgrounds/Dynamic_Wallpapers -type f -iname "*.xml" \( -iname "*Mojave*" -o -iname "*Catalina*" -o -iname "*Big*" \) | head -n 1 || true)"
    if [[ -n "${DYN_XML}" ]]; then
        run_as_user gsettings set org.gnome.desktop.background picture-uri "file://${DYN_XML}" 2>/dev/null || true
        run_as_user gsettings set org.gnome.desktop.background picture-uri-dark "file://${DYN_XML}" 2>/dev/null || true
        run_as_user gsettings set org.gnome.desktop.background picture-options 'zoom' 2>/dev/null || true
    fi
else
    run_as_user gsettings set org.gnome.settings-daemon.plugins.color night-light-enabled false 2>/dev/null || true
    INITIAL_WP="$(find "${BG_DIR}/WhiteSur" \( -iname "*.jpg" -o -iname "*.png" \) | sort | head -n 1 || true)"
    if [[ -n "${INITIAL_WP}" ]]; then
        run_as_user gsettings set org.gnome.desktop.background picture-uri "file://${INITIAL_WP}" 2>/dev/null || true
        run_as_user gsettings set org.gnome.desktop.background picture-uri-dark "file://${INITIAL_WP}" 2>/dev/null || true
        run_as_user gsettings set org.gnome.desktop.background picture-options 'zoom' 2>/dev/null || true
    fi
fi

# ==============================================================================
# FASE 12: ROFI SPOTLIGHT, ACERCA DE ESTE MAC, CLI CUSTOMIZE-MACTAHOE Y HOSTNAME
# ==============================================================================
log_info "=== [12/15] Configurando Rofi Spotlight, Acerca de este Mac y CLI ==="
ROFI_SPOT_DIR="${REAL_HOME}/.local/share/rofi-spotlight"
if clone_or_update "https://github.com/eromatiya/rofi-spotlight.git" "${SRC_DIR}/rofi-spotlight"; then
    rm -rf "${ROFI_SPOT_DIR}"
    cp -a "${SRC_DIR}/rofi-spotlight" "${ROFI_SPOT_DIR}"
    rm -rf "${ROFI_SPOT_DIR}/.git"
    chmod +x "${ROFI_SPOT_DIR}/rofi-spotlight.sh" 2>/dev/null || true
fi
if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
    ln -sf "$(command -v fdfind)" "${BIN_DIR}/fd"
    log_ok "Enlace simbólico creado: ${BIN_DIR}/fd -> $(command -v fdfind) (para rofi-spotlight)."
fi

write_managed_file "${REAL_HOME}/.config/rofi/config.rasi" 'configuration {
    modi: "drun,run,filebrowser";
    show-icons: true;
    display-drun: "🔍 Spotlight";
    font: "SF Pro Text 13";
    drun-display-format: "{name}";
}
window { width: 620px; border: 1px; border-color: #ffffff33; border-radius: 14px; background-color: #1e1e1ee6; padding: 16px; }
mainbox { background-color: transparent; }
inputbar { background-color: #2d2d2d; text-color: #ffffff; border-radius: 10px; padding: 10px 14px; children: [ prompt, entry ]; }
prompt { background-color: transparent; text-color: #aaaaaa; margin: 0 10px 0 0; }
entry { background-color: transparent; text-color: #ffffff; placeholder: "Buscar en este Mac..."; }
listview { background-color: transparent; lines: 7; margin: 12px 0 0 0; spacing: 4px; }
element { padding: 8px 12px; border-radius: 8px; background-color: transparent; text-color: #eaeaea; }
element selected { background-color: #0a84ff; text-color: #ffffff; }
element-icon { size: 28px; margin: 0 12px 0 0; background-color: transparent; }
element-text { background-color: transparent; text-color: inherit; vertical-align: 0.5; }'

cat > "${BIN_DIR}/about-this-mac" << 'EOF'
#!/usr/bin/env python3
import gi, os, subprocess, platform
gi.require_version('Gtk', '3.0')
from gi.repository import Gtk, GdkPixbuf, GLib

class AboutThisMac(Gtk.Window):
    def __init__(self):
        super().__init__(title="Acerca de este Mac")
        self.set_default_size(340, 420)
        self.set_resizable(False)
        self.set_position(Gtk.WindowPosition.CENTER)
        vbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        vbox.set_margin_top(24); vbox.set_margin_bottom(24)
        vbox.set_margin_start(28); vbox.set_margin_end(28)
        self.add(vbox)
        icon_path = "/usr/share/pixmaps/apple-logo.svg"
        if os.path.exists(icon_path):
            pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_scale(icon_path, 72, 72, True)
            vbox.pack_start(Gtk.Image.new_from_pixbuf(pixbuf), False, False, 4)
        title = Gtk.Label()
        title.set_markup("<span size='x-large' weight='bold'>macOS Tahoe</span>")
        vbox.pack_start(title, False, False, 0)
        vbox.pack_start(Gtk.Label(label="Versión 26.0 (GNOME Edition)"), False, False, 6)
        cpu = subprocess.getoutput("grep -m1 'model name' /proc/cpuinfo | cut -d: -f2-").strip() or platform.processor()
        ram = subprocess.getoutput("free -h | awk '/^Mem:/ {print $2}'").strip()
        gpu = subprocess.getoutput("lspci | grep -i 'vga\\|3d' | head -n1 | cut -d: -f3-").strip()
        specs = Gtk.Label()
        specs.set_justify(Gtk.Justification.CENTER)
        esc = GLib.markup_escape_text
        specs.set_markup(f"<b>Equipo:</b> {esc(platform.node())}\n<b>Procesador:</b> {esc(cpu[:34])}\n<b>Memoria:</b> {esc(ram)}\n<b>Gráficos:</b> {esc(gpu[:34])}\n<b>Kernel:</b> {esc(platform.release())}")
        vbox.pack_start(specs, True, True, 8)
        btn = Gtk.Button(label="Actualización de software...")
        btn.connect("clicked", self.on_update)
        vbox.pack_start(btn, False, False, 4)
    def on_update(self, _w):
        for cmd in ["update-manager", "gnome-software"]:
            if subprocess.call(["which", cmd], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) == 0:
                subprocess.Popen([cmd]); return
        subprocess.Popen(["gnome-terminal", "--", "bash", "-c", "sudo apt update && sudo apt upgrade; read -p 'Enter...'"])

win = AboutThisMac()
win.connect("destroy", Gtk.main_quit)
win.show_all()
Gtk.main()
EOF
chmod +x "${BIN_DIR}/about-this-mac"
run_root ln -sf "${BIN_DIR}/about-this-mac" /usr/local/bin/about-this-mac 2>/dev/null || true

cat > "${BIN_DIR}/customize-mactahoe" << EOF
#!/usr/bin/env bash
apply_macos_gtk_tweaks() {
    python3 - "\${HOME}" << 'PYEOF'
import sys, os, re
home = sys.argv[1]
accent_css = """
/* MACOS_ACCENT_BLUE: Color de resalte Azul oficial de macOS (#0A84FF) */
@define-color accent_color #0A84FF;
@define-color accent_bg_color #0A84FF;
@define-color accent_fg_color #FFFFFF;
@define-color theme_selected_bg_color #0A84FF;
@define-color theme_selected_fg_color #FFFFFF;
selection { background-color: #0A84FF; color: #FFFFFF; }
"""
borders_css = """
/* MACOS_THIN_BORDERS: Bordes finos (1px) y barras compactas estilo macOS (sin !important para GTK3/4) */
window.csd, window.csd decoration, window.solid-csd decoration {
    border: 1px solid rgba(255, 255, 255, 0.14);
    outline: none;
    box-shadow: 0 10px 30px rgba(0, 0, 0, 0.45), 0 0 0 1px rgba(0, 0, 0, 0.35);
}
headerbar, .titlebar { min-height: 32px; padding-top: 0px; padding-bottom: 0px; }
headerbar button, .titlebar button { margin-top: 2px; margin-bottom: 2px; }
"""
for rel in [".config/gtk-3.0/gtk.css", ".config/gtk-4.0/gtk.css"]:
    path = os.path.join(home, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    content = open(path, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(path) else ""
    content = re.sub(r"\n/\* MACOS_ACCENT_BLUE:.*", "", content, flags=re.S)
    content = re.sub(r"\n/\* MACOS_THIN_BORDERS:.*", "", content, flags=re.S)
    with open(path, "w", encoding="utf-8") as f:
        f.write(content.rstrip() + "\n" + accent_css + "\n" + borders_css)
PYEOF
}

case "\${1:-}" in
    dark)
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
        gsettings set org.gnome.desktop.interface gtk-theme "${GTK_THEME_DARK}"
        gsettings set org.gnome.desktop.wm.preferences theme "${GTK_THEME_DARK}"
        gsettings set org.gnome.shell.extensions.user-theme name "${GTK_THEME_DARK}"
        if [[ -n "${KVANTUM_THEME_DARK}" && -d "\${HOME}/.config/Kvantum" ]]; then
            printf '[General]\ntheme=${KVANTUM_THEME_DARK}\n' > "\${HOME}/.config/Kvantum/kvantum.kvconfig"
        fi
        echo "✓ Modo oscuro (${GTK_THEME_DARK}) y Kvantum aplicados."
        ;;
    light)
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-light'
        gsettings set org.gnome.desktop.interface gtk-theme "${GTK_THEME_LIGHT}"
        gsettings set org.gnome.desktop.wm.preferences theme "${GTK_THEME_LIGHT}"
        gsettings set org.gnome.shell.extensions.user-theme name "${GTK_THEME_LIGHT}"
        if [[ -n "${KVANTUM_THEME_LIGHT}" && -d "\${HOME}/.config/Kvantum" ]]; then
            printf '[General]\ntheme=${KVANTUM_THEME_LIGHT}\n' > "\${HOME}/.config/Kvantum/kvantum.kvconfig"
        fi
        echo "✓ Modo claro (${GTK_THEME_LIGHT}) y Kvantum aplicados."
        ;;
    accent)
        COLOR="\${2:-blue}"
        gsettings set org.gnome.desktop.interface accent-color "\$COLOR" 2>/dev/null || true
        echo "✓ Color de acento cambiado a: \$COLOR"
        ;;
    *)
        echo "Uso: customize-mactahoe [dark | light | accent <blue|teal|green|yellow|orange|red|pink|purple|slate>]"
        ;;
esac
EOF
chmod +x "${BIN_DIR}/customize-mactahoe"
run_root ln -sf "${BIN_DIR}/customize-mactahoe" /usr/local/bin/customize-mactahoe 2>/dev/null || true

# Cambio automático día/noche (07:00–18:59 claro, 19:00–06:59 oscuro)
cat > "${BIN_DIR}/macos-day-night-gnome" << EOF
#!/usr/bin/env bash
HOUR=\$(date +%H)
STATE_FILE="\${HOME}/.macos-theme-setup/.last_theme_mode"
if [[ "10#\${HOUR}" -ge 7 && "10#\${HOUR}" -lt 19 ]]; then
    TARGET="light"
else
    TARGET="dark"
fi
LAST="\$(cat "\${STATE_FILE}" 2>/dev/null || true)"
if [[ "\${LAST}" != "\${TARGET}" ]]; then
    mkdir -p "\${HOME}/.macos-theme-setup"
    "${BIN_DIR}/customize-mactahoe" "\${TARGET}" >/dev/null 2>&1 || true
    printf '%s\n' "\${TARGET}" > "\${STATE_FILE}"
fi
EOF
chmod +x "${BIN_DIR}/macos-day-night-gnome"

mkdir -p "${REAL_HOME}/.config/systemd/user"
write_managed_file "${REAL_HOME}/.config/systemd/user/macos-day-night.service" "[Unit]
Description=Cambio automático día/noche macOS Tahoe (GNOME)

[Service]
Type=oneshot
ExecStart=${BIN_DIR}/macos-day-night-gnome"

write_managed_file "${REAL_HOME}/.config/systemd/user/macos-day-night.timer" "[Unit]
Description=Ejecutar cambio día/noche macOS Tahoe cada 5 minutos

[Timer]
OnBootSec=1min
OnUnitActiveSec=5min
Persistent=true

[Install]
WantedBy=timers.target"

run_as_user systemctl --user daemon-reload 2>/dev/null || true
run_as_user systemctl --user enable --now macos-day-night.timer 2>/dev/null || true
run_as_user "${BIN_DIR}/macos-day-night-gnome" 2>/dev/null || true
log_ok "Cambio automático día/noche activado (07:00 claro / 19:00 oscuro)."

if [[ "${SET_HOSTNAME}" == "true" ]]; then
    CURRENT_HOST="$(hostname)"
    case "${CURRENT_HOST}" in
        *mint*|*ubuntu*|*debian*|*zorin*)
            run_root hostnamectl set-hostname "MacBook-Pro" 2>/dev/null || true
            echo "MacBook-Pro" | run_root tee /etc/hostname >/dev/null 2>&1 || true
            run_root sed -i "s/127\.0\.1\.1.*/127.0.1.1\tMacBook-Pro/g" /etc/hosts 2>/dev/null || true
            log_ok "Hostname cambiado a MacBook-Pro (--set-hostname)."
            ;;
        *)
            log_info "Hostname actual (${CURRENT_HOST}) conservado."
            ;;
    esac
else
    log_info "Hostname sin cambios (usa --set-hostname para renombrarlo a MacBook-Pro)."
fi

# ==============================================================================
# FASE 13: TERMINAL macOS (88% OPACIDAD), FILDEM Y FUSUMA
# ==============================================================================
log_info "=== [13/15] Configurando Terminal, Fildem y Fusuma ==="

FILDEM_BIN="${BIN_DIR}/fildem"
[[ -x "${FILDEM_BIN}" ]] || FILDEM_BIN="fildem"
write_managed_file "${REAL_HOME}/.config/autostart/fildem.desktop" "[Desktop Entry]
Type=Application
Name=Fildem Global Menu Daemon
Exec=${FILDEM_BIN}
X-GNOME-Autostart-enabled=true
NoDisplay=true"

run_as_user gsettings set org.gnome.desktop.peripherals.touchpad send-events 'enabled' 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.peripherals.touchpad natural-scroll true 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.peripherals.mouse natural-scroll true 2>/dev/null || true

TERM_PROFILE="$(run_as_user gsettings get org.gnome.Terminal.ProfilesList default 2>/dev/null | tr -d "'" || true)"
if [[ -n "${TERM_PROFILE}" ]]; then
    TPATH="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:${TERM_PROFILE}/"
    run_as_user gsettings set "${TPATH}" visible-name 'macOS Tahoe' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" use-theme-colors false 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" background-color '#1E1E1E' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" foreground-color '#E6E6E6' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" use-transparent-background true 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" background-transparency-percent 12 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" bold-color-same-as-fg false 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" bold-color '#FFFFFF' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" cursor-colors-set true 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" cursor-background-color '#0A84FF' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" cursor-foreground-color '#FFFFFF' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" highlight-colors-set true 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" highlight-background-color '#0A84FF' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" highlight-foreground-color '#FFFFFF' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" use-system-font false 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" font 'SF Mono Regular 11' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" cursor-shape 'ibeam' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" cursor-blink-mode 'off' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" palette "['#1e1e1e', '#ff453a', '#32d74b', '#ffd60a', '#0a84ff', '#bf5af2', '#5ac8fa', '#e6e6e6', '#636366', '#ff6961', '#30db5b', '#ffd426', '#409cff', '#da8fff', '#70d7ff', '#ffffff']" 2>/dev/null || true
fi
run_as_user gsettings set org.gnome.Console use-system-font false 2>/dev/null || true
run_as_user gsettings set org.gnome.Console custom-font 'SF Mono Regular 11' 2>/dev/null || true
run_as_user gsettings set org.gnome.Console theme 'night' 2>/dev/null || true
run_as_user gsettings set org.gnome.Ptyxis use-system-font false 2>/dev/null || true
run_as_user gsettings set org.gnome.Ptyxis font-name 'SF Mono Regular 11' 2>/dev/null || true
run_as_user gsettings set org.gnome.Ptyxis cursor-shape 'ibeam' 2>/dev/null || true

# Marcadores GTK3 omitidos para no interferir con la barra lateral del usuario

run_root usermod -aG input "${REAL_USER}" 2>/dev/null || true
if command -v gem >/dev/null 2>&1 && ! command -v fusuma >/dev/null 2>&1; then
    run_root gem install fusuma --no-document >/dev/null 2>&1 || true
fi
preserve_or_write "${REAL_HOME}/.config/fusuma/config.yml" 'swipe:
  3:
    left:
      command: "xdotool key ctrl+alt+Right"
    right:
      command: "xdotool key ctrl+alt+Left"
    up:
      command: "xdotool key Super_L"
    down:
      command: "xdotool key super+d"
  4:
    left:
      command: "xdotool key ctrl+alt+Right"
    right:
      command: "xdotool key ctrl+alt+Left"'
FUSUMA_BIN="$(command -v fusuma 2>/dev/null || true)"
if [[ -n "${FUSUMA_BIN}" ]]; then
    FUSUMA_REAL="$(readlink -f "${FUSUMA_BIN}" 2>/dev/null || echo "${FUSUMA_BIN}")"
    mkdir -p "${REAL_HOME}/.config/systemd/user"
    write_managed_file "${REAL_HOME}/.config/systemd/user/fusuma.service" "[Unit]
Description=Fusuma (multitouch gesture recognizer)
Documentation=https://github.com/iberianpig/fusuma
PartOf=graphical-session.target
After=graphical-session.target

[Service]
Type=simple
ExecStart=${FUSUMA_REAL}
Restart=on-failure
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=graphical-session.target"
    run_as_user systemctl --user daemon-reload 2>/dev/null || true
    rm -f "${REAL_HOME}/.config/autostart/fusuma.desktop" 2>/dev/null || true
    run_as_user systemctl --user enable --now fusuma.service 2>/dev/null || true
else
    write_managed_file "${REAL_HOME}/.config/autostart/fusuma.desktop" '[Desktop Entry]
Type=Application
Name=Fusuma Multitouch Gestures
Exec=fusuma -d
X-GNOME-Autostart-enabled=true'
fi

# ==============================================================================
# FASE 14: SCRIPTS DE VENTANAS, ATAJOS macOS Y UNINSTALL.SH COMPLETO
# ==============================================================================
log_info "=== [14/15] Configurando scripts de ventanas y atajos macOS ==="

cat > "${BIN_DIR}/macos-center-window" << 'EOF'
#!/usr/bin/env bash
WIN_ID=$(xdotool getactivewindow 2>/dev/null)
[ -z "$WIN_ID" ] && exit 0
eval "$(xdotool getwindowgeometry --shell "$WIN_ID")"
SCREEN_W=$(xdpyinfo 2>/dev/null | awk '/dimensions:/ {split($2,a,"x"); print a[1]}')
SCREEN_H=$(xdpyinfo 2>/dev/null | awk '/dimensions:/ {split($2,a,"x"); print a[2]}')
[ -z "$SCREEN_W" ] && exit 0
NEW_X=$(( (SCREEN_W - WIDTH) / 2 ))
NEW_Y=$(( (SCREEN_H - HEIGHT) / 2 ))
wmctrl -i -r "$WIN_ID" -b remove,maximized_vert,maximized_horz
xdotool windowmove "$WIN_ID" "$NEW_X" "$NEW_Y"
EOF

cat > "${BIN_DIR}/macos-spotlight" << 'EOF'
#!/usr/bin/env bash
SPOT="${HOME}/.local/share/rofi-spotlight/rofi-spotlight.sh"
CONF="${HOME}/.local/share/rofi-spotlight/rofi.rasi"
if command -v rofi >/dev/null 2>&1 && [ -x "$SPOT" ] && [ -f "$CONF" ]; then
    rofi -modi "Global Search:${SPOT}" -show "Global Search" -config "$CONF"
elif command -v rofi >/dev/null 2>&1; then
    rofi -show drun
else
    xdotool key Super_L
fi
EOF
chmod +x "${BIN_DIR}/macos-"*

run_as_user gsettings set org.gnome.desktop.wm.preferences num-workspaces 4 2>/dev/null || true
run_as_user gsettings set org.gnome.mutter dynamic-workspaces false 2>/dev/null || true
for i in 1 2 3 4; do
    run_as_user gsettings set org.gnome.shell.keybindings "switch-to-application-${i}" "[]" 2>/dev/null || true
done
# Restaurar tecla Super (overlay-key), Resumen y buscador de aplicaciones de GNOME
run_as_user gsettings set org.gnome.mutter overlay-key 'Super_L' 2>/dev/null || true
run_as_user dconf write /org/gnome/mutter/overlay-key "'Super_L'" 2>/dev/null || true
run_as_user gsettings reset org.gnome.desktop.wm.keybindings panel-main-menu 2>/dev/null || true
run_as_user gsettings set org.gnome.shell.keybindings toggle-overview "['<Super>s']" 2>/dev/null || true
run_as_user gsettings set org.gnome.shell.keybindings toggle-application-view "['<Super>a']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings close "['<Super>q', '<Alt>F4']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings minimize "['<Super>m']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings toggle-maximized "['<Super>Up']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings unmaximize "['<Super>Down']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings show-desktop "['<Super>d']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-applications "['<Super>Tab', '<Alt>Tab']" 2>/dev/null || true
run_as_user gsettings set org.gnome.mutter.keybindings toggle-tiled-left "['<Super>Left']" 2>/dev/null || true
run_as_user gsettings set org.gnome.mutter.keybindings toggle-tiled-right "['<Super>Right']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-1 "['<Super>1']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-2 "['<Super>2']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-3 "['<Super>3']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-4 "['<Super>4']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-1 "['<Super><Shift>1']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-2 "['<Super><Shift>2']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-3 "['<Super><Shift>3']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-4 "['<Super><Shift>4']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-left "['<Primary><Alt>Left']" 2>/dev/null || true
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-right "['<Primary><Alt>Right']" 2>/dev/null || true
run_as_user gsettings set org.gnome.shell.keybindings screenshot "['<Super><Shift>3']" 2>/dev/null || true
run_as_user gsettings set org.gnome.shell.keybindings show-screenshot-ui "['<Super><Shift>4', 'Print']" 2>/dev/null || true
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys home "['<Super>e']" 2>/dev/null || true
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys terminal "['<Primary><Alt>t']" 2>/dev/null || true
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys screensaver "['<Super>l']" 2>/dev/null || true

add_gnome_shortcut() {
    local id="$1" name="$2" cmd="$3" binding="$4"
    local path="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/${id}/"
    run_as_user gsettings set "${path}" name "${name}" 2>/dev/null || true
    run_as_user gsettings set "${path}" command "${cmd}" 2>/dev/null || true
    run_as_user gsettings set "${path}" binding "${binding}" 2>/dev/null || true
}
add_gnome_shortcut "macos-spotlight" "Spotlight (macOS)" "${BIN_DIR}/macos-spotlight" "<Primary>space"
add_gnome_shortcut "macos-about" "Acerca de este Mac" "${BIN_DIR}/about-this-mac" "<Super>i"
add_gnome_shortcut "macos-center" "Centrar ventana" "${BIN_DIR}/macos-center-window" "<Super>c"
add_gnome_shortcut "macos-xkill" "Forzar cierre de app (xkill)" "xkill" "<Primary><Alt>Escape"

CURRENT_CUSTOM="$(run_as_user gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings 2>/dev/null || echo "[]")"
UPDATED_CUSTOM="$(python3 - "${CURRENT_CUSTOM}" << 'EOF'
import sys, ast
raw = sys.argv[1].replace("@as ", "").strip()
try:
    lst = ast.literal_eval(raw) if raw else []
except Exception:
    lst = []
for slot in ["macos-spotlight", "macos-about", "macos-center", "macos-xkill"]:
    p = f"/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/{slot}/"
    if p not in lst:
        lst.append(p)
print(str(lst))
EOF
)"
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "${UPDATED_CUSTOM}" 2>/dev/null || true

cat > "${WORKDIR}/uninstall.sh" << 'EOF'
#!/usr/bin/env bash
set -u

echo "=== Desinstalando MacGNOME Unificado ==="

# 1. Fondos WhiteSur y Mojave
WP_SRC="${HOME}/.macos-theme-setup/sources/WhiteSur-wallpapers"
if [[ -d "${WP_SRC}" ]]; then
    echo "Desinstalando fondos WhiteSur..."
    (
        cd "${WP_SRC}"
        [[ -f "./install-wallpapers.sh" ]] && bash ./install-wallpapers.sh -u >/dev/null 2>&1 || true
        [[ -f "./install-gnome-backgrounds.sh" ]] && sudo bash ./install-gnome-backgrounds.sh -u >/dev/null 2>&1 || true
    )
fi
sudo rm -rf /usr/share/dynamicwallpapers/mojave-solar /usr/share/dynamicwallpapers/mojave-timed \
            /usr/share/backgrounds/macOS/mojave /usr/share/backgrounds/macOS/mojave-timed.xml \
            /usr/share/gnome-background-properties/mojave.xml 2>/dev/null || true

# 2. Tema MacTahoe y Safari-Theme-for-Firefox
THEME_SRC="${HOME}/.macos-theme-setup/sources/MacTahoe-gtk-theme"
if [[ -d "${THEME_SRC}" ]]; then
    echo "Ejecutando desinstalación oficial de MacTahoe..."
    (
        cd "${THEME_SRC}"
        [[ -x "./install.sh" ]] && bash ./install.sh -r >/dev/null 2>&1 || true
        [[ -x "./tweaks.sh" ]] && {
            sudo bash ./tweaks.sh -g -r >/dev/null 2>&1 || true
            bash ./tweaks.sh -f -r >/dev/null 2>&1 || true
            bash ./tweaks.sh -F -r >/dev/null 2>&1 || true
        }
    )
fi
for pf_glob in     "${HOME}/.mozilla/firefox/"*.default*     "${HOME}/.var/app/org.mozilla.firefox/.mozilla/firefox/"*.default*     "${HOME}/snap/firefox/common/.mozilla/firefox/"*.default*; do
    [[ -d "${pf_glob}" ]] || continue
    rm -f "${pf_glob}/chrome/userChrome.css"
    rm -rf "${pf_glob}/chrome/lib"
    if [[ -f "${pf_glob}/user.js" ]]; then
        sed -i '/toolkit\.legacyUserProfileCustomizations\.stylesheets/d' "${pf_glob}/user.js"
    fi
done

# 3. Fuentes Apple y sonidos Big Sur
if [[ -d /usr/share/fonts/truetype/apple-fonts ]]; then
    echo "Eliminando fuentes Apple..."
    sudo rm -rf /usr/share/fonts/truetype/apple-fonts
    sudo fc-cache -f >/dev/null 2>&1 || true
fi
sudo rm -rf /usr/share/sounds/bigsur 2>/dev/null || true
rm -rf "${HOME}/.local/share/sounds/bigsur"

# 4. Plymouth
if [[ -d /usr/share/plymouth/themes/apple-mac-plymouth ]]; then
    echo "Restaurando Plymouth..."
    PLY_FILE="$(find /usr/share/plymouth/themes/apple-mac-plymouth -name "*.plymouth" | head -n 1 || true)"
    [[ -n "${PLY_FILE}" ]] && sudo update-alternatives --remove default.plymouth "${PLY_FILE}" >/dev/null 2>&1 || true
    sudo rm -rf /usr/share/plymouth/themes/apple-mac-plymouth
    sudo update-alternatives --auto default.plymouth >/dev/null 2>&1 || true
    command -v update-initramfs >/dev/null 2>&1 && sudo update-initramfs -u >/dev/null 2>&1 || true
fi

# 5. Servicios, autostart, binarios, symlinks y overrides .desktop
echo "Eliminando scripts, servicios y accesos directos..."
systemctl --user disable --now macos-day-night.timer fusuma.service >/dev/null 2>&1 || true
rm -f "${HOME}/.config/systemd/user/fusuma.service" \
      "${HOME}/.config/systemd/user/macos-day-night.service" \
      "${HOME}/.config/systemd/user/macos-day-night.timer" \
      "${HOME}/.local/bin/macos-day-night-gnome" \
      "${HOME}/.macos-theme-setup/.last_theme_mode"
systemctl --user daemon-reload >/dev/null 2>&1 || true

rm -f "${HOME}/.config/autostart/macos-startup-chime.desktop" \
      "${HOME}/.config/autostart/localsend.desktop" \
      "${HOME}/.config/autostart/fildem.desktop" \
      "${HOME}/.config/autostart/fusuma.desktop"

rm -f "${HOME}/.local/bin/about-this-mac" \
      "${HOME}/.local/bin/customize-mactahoe" \
      "${HOME}/.local/bin/macos-center-window" \
      "${HOME}/.local/bin/macos-quit-app" \
      "${HOME}/.local/bin/macos-spotlight"
if [[ -L "${HOME}/.local/bin/fd" ]]; then
    TARGET="$(readlink -f "${HOME}/.local/bin/fd" 2>/dev/null || true)"
    [[ "${TARGET}" == *fdfind ]] && rm -f "${HOME}/.local/bin/fd"
fi
sudo rm -f /usr/local/bin/about-this-mac /usr/local/bin/customize-mactahoe

for desk in localsend.desktop appletv.desktop applemusic.desktop office.desktop safari.desktop firefox.desktop firefox-esr.desktop firefox_firefox.desktop org.mozilla.firefox.desktop iptvnator.desktop org.gnome.Nautilus.desktop; do
    rm -f "${HOME}/.local/share/applications/${desk}"
done
update-desktop-database "${HOME}/.local/share/applications" >/dev/null 2>&1 || true

sudo rm -f /usr/share/pixmaps/apple-logo.svg /usr/share/pixmaps/launchpad-dark.svg
rm -rf "${HOME}/.local/share/rofi-spotlight"

# 6. Limpiar Kvantum, qt5ct/qt6ct y variables Qt de /etc/environment
rm -rf "${HOME}/.config/Kvantum/MacTahoe"* "${HOME}/.config/Kvantum/WhiteSur"*
sudo rm -rf /usr/share/Kvantum/MacTahoe* /usr/share/Kvantum/WhiteSur* 2>/dev/null || true
rm -f "${HOME}/.config/Kvantum/kvantum.kvconfig" "${HOME}/.config/qt5ct/qt5ct.conf" "${HOME}/.config/qt6ct/qt6ct.conf"
if grep -q "^QT_STYLE_OVERRIDE=kvantum$" /etc/environment 2>/dev/null; then
    sudo sed -i '/^QT_STYLE_OVERRIDE=kvantum$/d' /etc/environment
fi
if grep -q "^QT_QPA_PLATFORMTHEME=qt5ct$" /etc/environment 2>/dev/null; then
    sudo sed -i '/^QT_QPA_PLATFORMTHEME=qt5ct$/d' /etc/environment
fi

# 7. Restaurar configuración desde el respaldo más reciente
LATEST="$(ls -1d "${HOME}/.macos-theme-setup/backups/"* 2>/dev/null | sort | tail -n 1 || true)"
if [[ -n "${LATEST}" ]]; then
    if [[ -f "${LATEST}/hostname.bak" && -f "${LATEST}/hosts.bak" ]]; then
        OLD_HOST="$(tr -d ' \n\r' < "${LATEST}/hostname.bak")"
        CUR_HOST="$(hostname)"
        if [[ -n "${OLD_HOST}" && "${CUR_HOST}" == "MacBook-Pro" && "${OLD_HOST}" != "MacBook-Pro" ]]; then
            echo "Restaurando hostname a ${OLD_HOST}..."
            sudo hostnamectl set-hostname "${OLD_HOST}" >/dev/null 2>&1 || true
            sudo cp -f "${LATEST}/hostname.bak" /etc/hostname
            sudo cp -f "${LATEST}/hosts.bak" /etc/hosts
        fi
    fi

    if [[ -x "${LATEST}/restore.sh" ]]; then
        bash "${LATEST}/restore.sh"
    fi
else
    gsettings reset org.gnome.desktop.interface gtk-theme
    gsettings reset org.gnome.desktop.interface icon-theme
    gsettings reset org.gnome.desktop.interface cursor-theme
    gsettings reset org.gnome.desktop.wm.preferences button-layout
    gsettings reset org.gnome.desktop.sound theme-name
    echo "No se encontró respaldo previo; valores básicos restablecidos."
fi

echo
echo "Desinstalación completada."
echo "Nota: si deseas revertir las reglas de LocalSend en ufw, ejecuta:"
echo "  sudo ufw delete allow 53317/tcp && sudo ufw delete allow 53317/udp"
EOF
chmod +x "${WORKDIR}/uninstall.sh"

# Permisos acotados solo a las rutas gestionadas por este script
run_root chown -R "${REAL_USER}:${REAL_GID}" \
    "${WORKDIR}" \
    "${REAL_HOME}/.themes" \
    "${REAL_HOME}/.icons" \
    "${REAL_HOME}/.local/share/themes" \
    "${REAL_HOME}/.local/share/backgrounds" \
    "${REAL_HOME}/.local/share/applications" \
    "${REAL_HOME}/.local/share/gnome-shell/extensions" \
    "${REAL_HOME}/.local/share/rofi-spotlight" \
    "${REAL_HOME}/.local/share/sounds/bigsur" \
    "${REAL_HOME}/.local/bin" \
    "${REAL_HOME}/.config/rofi" \
    "${REAL_HOME}/.config/fusuma" \
    "${REAL_HOME}/.config/iptvnator" \
    "${REAL_HOME}/.config/gtk-3.0" \
    "${REAL_HOME}/.config/gtk-4.0" \
    "${REAL_HOME}/.config/autostart" \
    "${REAL_HOME}/.config/fontconfig" \
    "${REAL_HOME}/.gtkrc-2.0" 2>/dev/null || true

# Limpieza posterior de temas/iconos/punteros macOS o WhiteSur previos
# Solo se ejecuta si los nuevos temas instalados por este script están presentes
CLEANED_OLD_THEMES=0
NEW_GTK_OK=false
NEW_ICON_OK=false
NEW_CURSOR_OK=false
[[ -d "${REAL_HOME}/.themes/${GTK_THEME_DARK}" || -d "/usr/share/themes/${GTK_THEME_DARK}" ]] && NEW_GTK_OK=true
[[ -d "${REAL_HOME}/.icons/${ICON_THEME_NAME}" || -d "/usr/share/icons/${ICON_THEME_NAME}" ]] && NEW_ICON_OK=true
[[ -d "${REAL_HOME}/.icons/${CURSOR_THEME_NAME}" || -d "/usr/share/icons/${CURSOR_THEME_NAME}" ]] && NEW_CURSOR_OK=true

if [[ -s "${OLD_THEMES_MANIFEST:-}" && "${NEW_GTK_OK}" == "true" && "${NEW_ICON_OK}" == "true" && "${NEW_CURSOR_OK}" == "true" ]]; then
    log_info "Limpiando temas/iconos/punteros previos de macOS o WhiteSur (conservando solo los de este script)..."
    while IFS= read -r old_path; do
        [[ -z "${old_path}" || ( ! -e "${old_path}" && ! -L "${old_path}" ) ]] && continue
        base="$(basename "${old_path}")"
        # Conservar los temas activos seleccionados por este script
        if [[ "${base}" == "${GTK_THEME_DARK}" || "${base}" == "${GTK_THEME_LIGHT}" ||               "${base}" == "${ICON_THEME_NAME}" || "${base}" == "${CURSOR_THEME_NAME}" ||               "${base}" == "hicolor" ]]; then
            continue
        fi
        # Conservar cualquier variante instalada/actualizada por este script en esta ejecución
        if [[ -e "${SCAN_MARKER:-}" && "${old_path}" -nt "${SCAN_MARKER}" ]]; then
            continue
        fi
        if [[ "${old_path}" == /usr/share/* ]]; then
            run_root rm -rf "${old_path}" && CLEANED_OLD_THEMES=$((CLEANED_OLD_THEMES + 1)) || true
        else
            rm -rf "${old_path}" && CLEANED_OLD_THEMES=$((CLEANED_OLD_THEMES + 1)) || true
        fi
        log_info "  Eliminado: ${old_path}"
    done < "${OLD_THEMES_MANIFEST}"
    log_ok "Limpieza completada: ${CLEANED_OLD_THEMES} elemento(s) previo(s) eliminado(s)."
elif [[ -s "${OLD_THEMES_MANIFEST:-}" ]]; then
    log_warn "Se omitió la limpieza de temas previos porque falta alguno de los temas nuevos (${GTK_THEME_DARK} / ${ICON_THEME_NAME} / ${CURSOR_THEME_NAME})."
fi
rm -f "${SCAN_MARKER:-}" 2>/dev/null || true

run_root gtk-update-icon-cache -f "/usr/share/icons/${ICON_THEME_NAME}" 2>/dev/null || true
run_root gtk-update-icon-cache -f "${REAL_HOME}/.local/share/icons/hicolor" 2>/dev/null || true

run_as_user gsettings set org.gnome.shell.extensions.user-theme name 'Default' 2>/dev/null || true
sleep 0.4
run_as_user gsettings set org.gnome.shell.extensions.user-theme name "${GTK_THEME_DARK}" 2>/dev/null || true

# ==============================================================================
# FASE 15: REPORTE FINAL DE VERIFICACIÓN
# ==============================================================================
echo
log_info "=== [15/15] Reporte final de verificación ==="
check_item() {
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        log_ok "${label}"
    else
        log_warn "${label} (pendiente o no aplicado)"
    fi
}

check_ext_disabled() {
    local uuid="$1"
    if run_as_user gnome-extensions list --enabled 2>/dev/null | grep -Fxq "${uuid}"; then
        return 1
    fi
    return 0
}

check_fd() {
    command -v fd >/dev/null 2>&1 || test -x "${BIN_DIR}/fd"
}

check_item "MacTahoe GTK Theme"          test -d "${REAL_HOME}/.themes/${GTK_THEME_DARK}"
check_item "MacTahoe Icon Theme"         test -d "${REAL_HOME}/.icons/${ICON_THEME_NAME}"
check_item "Cursor (${CURSOR_THEME_NAME})" bash -c "test -d \"${REAL_HOME}/.icons/${CURSOR_THEME_NAME}\" || test -d \"/usr/share/icons/${CURSOR_THEME_NAME}\""
log_ok "Limpieza de temas/iconos/punteros macOS/WhiteSur previos (${CLEANED_OLD_THEMES:-0} eliminado(s))"
check_item "Fuentes Apple (SFWindows)"   test -d "/usr/share/fonts/truetype/apple-fonts"
check_item "Magic Lamp (hermes83)"       test -d "${EXT_DIR}/compiz-alike-magic-lamp-effect@hermes83.github.com"
if [[ "${INSTALL_LIQUID_GLASS}" == "true" ]]; then check_item "Liquid Glass (ryohsuke1231)" test -d "${EXT_DIR}/liquid-glass@thinkingcoding1231.gmail.com"; else check_item "Liquid Glass desactivado (estabilidad Wayland)" check_ext_disabled "liquid-glass@thinkingcoding1231.gmail.com"; fi
check_item "Fildem Global Menu"          test -d "${EXT_DIR}/${FILDEM_UUID}"
check_item "Just Perfection"             test -d "${EXT_DIR}/just-perfection-desktop@just-perfection"
check_item "Logo Menu (Manzana a la izq.)" test -d "${EXT_DIR}/logomenu@aryan_k"
check_item "Window Title Is Back"        test -d "${EXT_DIR}/window-title-is-back@fthx"
check_item "Spotlight (panel) desactivado (no bloquea Super)" check_ext_disabled "spotlight@nin"
check_item "Blur my Shell"               test -d "${EXT_DIR}/blur-my-shell@aunetx"
check_item "Rounded Window Corners desactivado (evita conflicto Blur)" check_ext_disabled "rounded-window-corners@fxgn"
check_item "Clipboard Indicator"         test -d "${EXT_DIR}/clipboard-indicator@tudmotu.com"
check_item "WhiteSur Wallpapers"         test -d "${BG_DIR}/WhiteSur"
check_item "Mojave Dynamic Wallpaper"    test -d "${BG_DIR}/Mojave-Dynamic"
check_item "Mojave registrado (mojave.xml)" test -f /usr/share/gnome-background-properties/mojave.xml
check_item "Enlace fd (rofi-spotlight)"  check_fd
check_item "Big Sur Sound Theme"         test -d "${SOUND_DEST}"
check_item "Rofi Spotlight"              test -x "${ROFI_SPOT_DIR}/rofi-spotlight.sh"
check_item "GNOME Sushi (Quick Look)"    command -v sushi
check_item "Soporte Qt6 (qt6ct)"             command -v qt6ct
check_item "Tema Kvantum (${KVANTUM_THEME_DARK:-no instalado})" test -f "${REAL_HOME}/.config/Kvantum/kvantum.kvconfig"
check_item "mpv (IPTVnator externo)"     command -v mpv
check_item "LocalSend autostart (--hidden)" test -f "${REAL_HOME}/.config/autostart/localsend.desktop"
check_item "Fusuma (Gestos trackpad)"    command -v fusuma
check_item "Servicio fusuma.service"     test -f "${REAL_HOME}/.config/systemd/user/fusuma.service"
check_item "Códecs Zuno (avdec_aac/h264)" bash -c "command -v gst-inspect-1.0 >/dev/null && gst-inspect-1.0 2>/dev/null | grep -q 'avdec_aac' && gst-inspect-1.0 2>/dev/null | grep -q 'avdec_h264'"
check_item "Acerca de este Mac"          test -x "${BIN_DIR}/about-this-mac"
check_item "CLI customize-mactahoe"      test -x "${BIN_DIR}/customize-mactahoe"
check_item "Script de desinstalación"    test -x "${WORKDIR}/uninstall.sh"

echo
log_ok "Instalación completada. Respaldo y reversión: ${BACKUP_DIR}/restore.sh"
log_info "Utilidad rápida: customize-mactahoe [dark | light | accent <color>]"
log_warn "Blur my Shell + Liquid Glass: se desactivó Popups en Blur my Shell. Si aún notas halo en menús, activa 'Rendering -> Compatibility -> Override Blur my Shell' en Liquid Glass."
log_warn "Magic Lamp: algunas apps como Steam no permiten clonar la ventana al minimizarse y pueden verse negras durante la animación."
log_info "Firefox (WhiteSur-firefox-theme, fallback Safari-Theme-for-Firefox): respaldo en ${BACKUP_DIR}/firefox-chrome; selecciona claro u oscuro y reinicia Firefox."
log_info "Cierra sesión y vuelve a entrar (o Alt+F2 -> r en X11) para activar todas las extensiones."
