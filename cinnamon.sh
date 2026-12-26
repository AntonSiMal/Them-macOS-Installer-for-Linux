#!/usr/bin/env bash
# ==============================================================================
# cinnamon.sh — Instalador Definitivo macOS Tahoe para Cinnamon (X11 y Wayland)
# Integra todas las mejoras de gnome.sh: auditoría estricta, respaldos
# reversibles, repos persistentes en ~/.macos-theme-setup/sources/,
# MacTahoe GTK/Iconos/Cursores, iconos reales validados,
# apps dinámicas (GitHub API + jq + Flathub), Firefox limpio + Safari-Theme,
# detección real de Wayland (omite Plank/restart D-Bus en Wayland), hostname
# opt-in, about-this-mac seguro (GLib.markup_escape_text), customize-mactahoe
# y desinstalador propio.
# Compatible con: Linux Mint >= 21, Ubuntu/Pop!_OS >= 22.04, Debian >= 12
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

# Captura real de D-Bus / DISPLAY / Wayland desde la sesión Cinnamon (soporta sudo)
CINN_PID=""
for proc in cinnamon cinnamon-session nemo csd-xsettings; do
    CINN_PID="$(pgrep -u "${REAL_USER}" -x "${proc}" 2>/dev/null | head -n 1 || true)"
    [[ -n "${CINN_PID}" ]] && break
done
if [[ -n "${CINN_PID}" && -r "/proc/${CINN_PID}/environ" ]]; then
    REAL_DBUS="$(tr '\0' '\n' < "/proc/${CINN_PID}/environ" | grep '^DBUS_SESSION_BUS_ADDRESS=' | cut -d= -f2- || true)"
    REAL_DISPLAY="$(tr '\0' '\n' < "/proc/${CINN_PID}/environ" | grep '^DISPLAY=' | cut -d= -f2- || true)"
    REAL_WAYLAND="$(tr '\0' '\n' < "/proc/${CINN_PID}/environ" | grep '^WAYLAND_DISPLAY=' | cut -d= -f2- || true)"
fi
REAL_DBUS="${REAL_DBUS:-unix:path=/run/user/${REAL_UID}/bus}"
REAL_DISPLAY="${REAL_DISPLAY:-${DISPLAY:-:0}}"
REAL_WAYLAND="${REAL_WAYLAND:-${WAYLAND_DISPLAY:-}}"
export XDG_RUNTIME_DIR="/run/user/${REAL_UID}"
export DBUS_SESSION_BUS_ADDRESS="${REAL_DBUS}"
export DISPLAY="${REAL_DISPLAY}"
export WAYLAND_DISPLAY="${REAL_WAYLAND}"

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
            XDG_CURRENT_DESKTOP="X-Cinnamon" \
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
    local name
    name="$(basename "${dest}")"
    if [[ -d "${dest}/.git" ]]; then
        log_info "Actualizando ${name}..."
        if ! run_as_user git -C "${dest}" pull --ff-only >/dev/null 2>&1; then
            log_warn "No se pudo actualizar ${name}; usando copia local."
        fi
    else
        log_info "Clonando ${name}..."
        if ! run_as_user git clone --depth=1 "${repo_url}" "${dest}" >/dev/null 2>&1; then
            log_warn "Fallo al clonar ${repo_url}"
            return 1
        fi
    fi
    return 0
}

fetch_latest_github_asset() {
    local repo="$1"
    local pattern="$2"
    local out_file="$3"
    local api_url="https://api.github.com/repos/${repo}/releases/latest"
    local json download_url

    json="$(curl -fsSL -H "User-Agent: MacCinnamon-Installer/1.0" "${api_url}" || true)"
    if [[ -z "${json}" ]]; then
        log_warn "No se pudo consultar la API de GitHub para ${repo}."
        return 1
    fi

    if command -v jq >/dev/null 2>&1; then
        download_url="$(printf '%s' "${json}" | jq -r --arg pat "${pattern}" '
            (.assets // [])[]?.browser_download_url | select(test($pat))
        ' 2>/dev/null | head -n 1 || true)"
    else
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
    curl -fsSL -L -A "MacCinnamon-Installer/1.0" "${download_url}" -o "${out_file}"
}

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

# --------------------------- Opciones CLI -------------------------------------
INSTALL_PLYMOUTH=true
INSTALL_APPS=true
ENABLE_DYNAMIC_HD=false
SET_HOSTNAME=false
FORCE_PLANK=false
KEEP_FIREFOX=false

for arg in "$@"; do
    case "${arg}" in
        --no-plymouth)  INSTALL_PLYMOUTH=false ;;
        --no-apps)      INSTALL_APPS=false ;;
        --dynamic-hd)   ENABLE_DYNAMIC_HD=true ;;
        --set-hostname) SET_HOSTNAME=true ;;
        --force-plank)  FORCE_PLANK=true ;;
        --keep-firefox) KEEP_FIREFOX=true ;;
        -h|--help)
            cat <<EOF
Uso: ./cinnamon.sh [opciones]
  --no-plymouth   Omite la instalación del tema de arranque Plymouth
  --no-apps       Omite LocalSend, Zuno (Apple Music), IPTVnator (Apple TV) y ONLYOFFICE
  --dynamic-hd    Clona saint-13/Linux_Dynamic_Wallpapers adicional
  --set-hostname  Cambia el hostname del equipo a MacBook-Pro (opt-in)
  --force-plank   Activa Plank incluso en sesión Wayland (no recomendado)
  --keep-firefox  Conserva el Firefox actual (sin desinstalación previa) y solo aplica el tema Safari
EOF
            exit 0
            ;;
    esac
done

exec > >(tee -a "${LOG_FILE}") 2>&1

printf "${CYAN}╔══════════════════════════════════════════════════════════════════╗${NC}\n"
printf "${CYAN}║    🍏 MacCinnamon Unificado — macOS Tahoe Edition (X11/Wayland)  ║${NC}\n"
printf "${CYAN}╚══════════════════════════════════════════════════════════════════╝${NC}\n"
log_info "Usuario: ${REAL_USER} (UID: ${REAL_UID}) | DISPLAY: ${REAL_DISPLAY}"

# ==============================================================================
# FASE 1: AUDITORÍA DE COMPATIBILIDAD Y DETECCIÓN X11 / WAYLAND
# ==============================================================================
log_info "=== [1/13] Auditoría de compatibilidad ==="

ARCH="$(uname -m)"
if [[ "${ARCH}" != "x86_64" ]]; then
    log_err "Arquitectura no soportada: ${ARCH} (se requiere x86_64)."
    exit 1
fi

if ! command -v apt >/dev/null 2>&1 || ! command -v dpkg >/dev/null 2>&1; then
    log_err "Se requiere un sistema basado en Debian/Ubuntu/Linux Mint con apt y dpkg."
    exit 1
fi

if ! command -v cinnamon >/dev/null 2>&1; then
    log_err "Cinnamon no detectado."
    exit 1
fi

CINN_VER_RAW="$(cinnamon --version 2>/dev/null | grep -Eo '[0-9]+(\.[0-9]+)*' | head -n 1 || echo "0")"
if [[ ! -r /etc/os-release ]]; then
    log_err "No se encontró /etc/os-release."
    exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
DISTRO_ID="${ID:-unknown}"
DISTRO_VER="${VERSION_ID:-0}"

if ! curl -s --head --max-time 8 https://github.com >/dev/null 2>&1; then
    log_err "Sin conexión a internet (no se pudo contactar a GitHub)."
    exit 1
fi

AVAIL_MB="$(df -Pm "${REAL_HOME}" 2>/dev/null | awk 'NR==2 {print $4}')"
if [[ -n "${AVAIL_MB}" && "${AVAIL_MB}" -lt 2048 ]]; then
    log_warn "Espacio libre bajo (${AVAIL_MB} MB). Se recomiendan al menos 2048 MB."
fi

SESSION_TYPE="${XDG_SESSION_TYPE:-unknown}"
if [[ "${SESSION_TYPE}" == "unknown" || -z "${SESSION_TYPE}" ]]; then
    if [[ -n "${REAL_WAYLAND}" ]]; then
        SESSION_TYPE="wayland"
    else
        SESSION_TYPE="$(loginctl show-session "$(loginctl | awk -v u="${REAL_USER}" '$3==u{print $1; exit}')" -p Type --value 2>/dev/null || echo "x11")"
    fi
fi
log_ok "${DISTRO_ID} ${DISTRO_VER} | ${ARCH} | Cinnamon ${CINN_VER_RAW} | Sesión: ${SESSION_TYPE} | Libre: ${AVAIL_MB:-OK} MB"

if [[ "${SESSION_TYPE}" == "wayland" ]]; then
    log_warn "Sesión Wayland detectada en Cinnamon:"
    log_warn "  • Plank NO es compatible nativamente con Wayland (se omitirá salvo --force-plank)."
    log_warn "  • Herramientas X11 (xdotool, wmctrl, xkill, fusuma) tienen soporte limitado en ventanas Wayland nativas."
    log_warn "  • Al finalizar deberás cerrar sesión y volver a entrar (no se usa Main.restartCinnamon por D-Bus)."
fi

# ==============================================================================
# FASE 2: RESPALDO COMPLETO Y DIRECTORIOS
# ==============================================================================
log_info "=== [2/13] Creando respaldo completo en ${BACKUP_DIR} ==="

run_as_user dconf dump / > "${BACKUP_DIR}/dconf-full.ini" 2>/dev/null || true
for d in gtk-2.0 gtk-3.0 gtk-4.0 rofi fusuma fontconfig cinnamon/spices Kvantum qt5ct qt6ct; do
    if [[ -d "${REAL_HOME}/.config/${d}" ]]; then
        mkdir -p "${BACKUP_DIR}/config-$(dirname "${d}")"
        cp -a "${REAL_HOME}/.config/${d}" "${BACKUP_DIR}/config-${d}" 2>/dev/null || true
    fi
done
[[ -f "${REAL_HOME}/.gtkrc-2.0" ]] && cp -a "${REAL_HOME}/.gtkrc-2.0" "${BACKUP_DIR}/gtkrc-2.0" 2>/dev/null || true
for sysf in /etc/hostname /etc/hosts /etc/environment; do
    [[ -f "${sysf}" ]] && cp -a "${sysf}" "${BACKUP_DIR}/$(basename "${sysf}").bak" 2>/dev/null || true
done

cat > "${BACKUP_DIR}/restore.sh" <<'EOF'
#!/usr/bin/env bash
set -e
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "Restaurando configuración Cinnamon desde ${DIR}..."
[[ -f "${DIR}/dconf-full.ini" ]] && dconf load / < "${DIR}/dconf-full.ini"
for d in gtk-2.0 gtk-3.0 gtk-4.0 rofi fusuma fontconfig cinnamon/spices Kvantum qt5ct qt6ct; do
    if [[ -d "${DIR}/config-${d}" ]]; then
        rm -rf "${HOME}/.config/${d}"
        mkdir -p "$(dirname "${HOME}/.config/${d}")"
        cp -a "${DIR}/config-${d}" "${HOME}/.config/${d}"
    fi
done
[[ -f "${DIR}/gtkrc-2.0" ]] && cp -a "${DIR}/gtkrc-2.0" "${HOME}/.gtkrc-2.0"
echo "Restauración completada. Cierra y vuelve a iniciar sesión para aplicar todos los cambios."
EOF
chmod +x "${BACKUP_DIR}/restore.sh"

mkdir -p "${REAL_HOME}/.local/share/applications" \
         "${REAL_HOME}/.local/share/icons/hicolor/256x256/apps" \
         "${REAL_HOME}/.local/share/icons/hicolor/scalable/apps" \
         "${REAL_HOME}/.local/share/fonts" \
         "${REAL_HOME}/.local/share/sounds" \
         "${REAL_HOME}/.local/share/themes" \
         "${REAL_HOME}/.local/share/backgrounds/WhiteSur" \
         "${REAL_HOME}/.local/share/backgrounds/Mojave-Dynamic" \
         "${REAL_HOME}/.local/bin" \
         "${REAL_HOME}/.themes" "${REAL_HOME}/.icons" \
         "${REAL_HOME}/.config/rofi" "${REAL_HOME}/.config/autostart" \
         "${REAL_HOME}/.config/systemd/user" \
         "${REAL_HOME}/.config/gtk-3.0" "${REAL_HOME}/.config/gtk-4.0" \
         "${REAL_HOME}/.config/fusuma" "${REAL_HOME}/.config/iptvnator" \
         "${REAL_HOME}/.config/fontconfig" \
run_root mkdir -p /usr/share/themes /usr/share/icons /usr/share/sounds \
                  /usr/share/backgrounds/Dynamic_Wallpapers \
                  /usr/share/cinnamon-background-properties \
                  /usr/share/gnome-background-properties \
                  /usr/share/pixmaps /usr/share/Kvantum
log_ok "Respaldo listo (reversión: ${BACKUP_DIR}/restore.sh)"

# ==============================================================================
# FASE 3: DEPENDENCIAS DEL SISTEMA
# ==============================================================================
log_info "=== [3/13] Instalando dependencias del sistema ==="
wait_for_apt
run_root apt-get update -qq 2>/dev/null || true

PKGS=(
    wget curl git unzip jq sassc libglib2.0-dev-bin libxml2-utils
    gtk2-engines-murrine gtk2-engines-pixbuf libgdk-pixbuf2.0-dev imagemagick optipng
    wmctrl xdotool x11-utils xinput libinput-tools ruby ruby-dev
    rofi fd-find gnome-sushi dconf-cli plymouth plymouth-themes ufw flatpak
    qt5ct qt6ct qt5-style-kvantum qt6-style-kvantum qt5-style-plugins
    python3 python3-gi python3-dbus gir1.2-gtk-3.0 libnotify-bin
    alsa-utils pulseaudio-utils sox ffmpeg libcanberra-gtk-module libcanberra-gtk3-module
    mpv gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-libav
)
if [[ "${SESSION_TYPE}" != "wayland" || "${FORCE_PLANK}" == "true" ]]; then
    PKGS+=(plank)
fi

wait_for_apt
DEBIAN_FRONTEND=noninteractive run_root apt-get install -y -qq "${PKGS[@]}" >/dev/null 2>&1 || \
    log_warn "Algunos paquetes opcionales no se instalaron en bloque; continuando."
wait_for_apt
DEBIAN_FRONTEND=noninteractive run_root apt-get install -y -qq libfuse2 >/dev/null 2>&1 || \
DEBIAN_FRONTEND=noninteractive run_root apt-get install -y -qq libfuse2t64 >/dev/null 2>&1 || true

run_root flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
log_ok "Dependencias instaladas."

# ==============================================================================
# FASE 4: FUENTES APPLE (SFWindows) Y FONTCONFIG
# ==============================================================================
log_info "=== [4/13] Instalando fuentes San Francisco y New York ==="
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
        run_root curl -fsSL -L -A "MacCinnamon-Installer/1.0" "${furl}" -o "${FONT_DIR}/${fname}" || SF_OK=false
    fi
done
if [[ "${SF_OK}" != "true" ]]; then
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

run_root fc-cache -f >/dev/null 2>&1 || true
run_as_user gsettings set org.cinnamon.desktop.interface font-name 'SF Pro Text 10' 2>/dev/null || true
run_as_user gsettings set org.nemo.desktop font 'SF Pro Text 10' 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.wm.preferences titlebar-font 'SF Pro Text Bold 10' 2>/dev/null || true
log_ok "Fuentes Apple activadas."

# ==============================================================================
# FASE 5: TEMA MACTAHOE GTK/CINNAMON, ICONOS, CURSORES Y DOCK
# ==============================================================================
log_info "=== [5/13] Instalando MacTahoe GTK, Iconos y Cursores ==="

SCREEN_WIDTH="1920"
if [[ "${SESSION_TYPE}" != "wayland" ]] && command -v xrandr >/dev/null 2>&1; then
    SCREEN_WIDTH="$(xrandr --current 2>/dev/null | grep '*' | head -1 | awk '{print $1}' | cut -d'x' -f1 || echo "1920")"
fi
ICON_BOLD_FLAG=""
[[ "${SCREEN_WIDTH:-1920}" -ge 3840 ]] && ICON_BOLD_FLAG="-b"

if clone_or_update "https://github.com/vinceliuice/MacTahoe-gtk-theme.git" "${SRC_DIR}/MacTahoe-gtk-theme" || \
   clone_or_update "https://github.com/vinceliuice/WhiteSur-gtk-theme.git" "${SRC_DIR}/MacTahoe-gtk-theme"; then
    (
        cd "${SRC_DIR}/MacTahoe-gtk-theme"
        run_as_user bash ./install.sh -d "${REAL_HOME}/.themes" -c dark -c light -t default -a alt --round -i apple -h smaller -sf -ns >/dev/null 2>&1 || \
            run_as_user bash ./install.sh -d "${REAL_HOME}/.themes" -c dark -c light -t default --round >/dev/null 2>&1 || true
        cp -ru "${REAL_HOME}/.themes"/* "${REAL_HOME}/.local/share/themes/" 2>/dev/null || true
        run_root cp -ru "${REAL_HOME}/.themes"/* /usr/share/themes/ 2>/dev/null || true
        if [[ -f "./tweaks.sh" ]] && command -v flatpak >/dev/null 2>&1; then
            run_as_user bash ./tweaks.sh -F >/dev/null 2>&1 || true
            run_root flatpak override --filesystem=xdg-config/gtk-3.0 2>/dev/null || true
            run_root flatpak override --filesystem=xdg-config/gtk-4.0 2>/dev/null || true
        fi
    )
fi

GTK_THEME_DARK="MacTahoe-Dark"
GTK_THEME_LIGHT="MacTahoe-Light"
for t in "MacTahoe-Dark" "MacTahoe-dark" "WhiteSur-Dark" "WhiteSur-dark"; do
    [[ -d "${REAL_HOME}/.themes/${t}" || -d "/usr/share/themes/${t}" ]] && { GTK_THEME_DARK="${t}"; break; }
done
for t in "MacTahoe-Light" "MacTahoe-light" "WhiteSur-Light" "WhiteSur-light"; do
    [[ -d "${REAL_HOME}/.themes/${t}" || -d "/usr/share/themes/${t}" ]] && { GTK_THEME_LIGHT="${t}"; break; }
done

if clone_or_update "https://github.com/vinceliuice/MacTahoe-icon-theme.git" "${SRC_DIR}/MacTahoe-icon-theme" || \
   clone_or_update "https://github.com/vinceliuice/WhiteSur-icon-theme.git" "${SRC_DIR}/MacTahoe-icon-theme"; then
    (
        cd "${SRC_DIR}/MacTahoe-icon-theme"
        run_as_user bash ./install.sh -d "${REAL_HOME}/.icons" -t blue ${ICON_BOLD_FLAG} >/dev/null 2>&1 || \
            run_as_user bash ./install.sh -d "${REAL_HOME}/.icons" ${ICON_BOLD_FLAG} >/dev/null 2>&1 || true
        run_root cp -ru "${REAL_HOME}/.icons"/* /usr/share/icons/ 2>/dev/null || true
    )
fi

ICON_THEME_NAME="MacTahoe-dark"
for i in "MacTahoe-blue-dark" "MacTahoe-dark" "MacTahoe" "WhiteSur-dark" "WhiteSur"; do
    [[ -d "${REAL_HOME}/.icons/${i}" || -d "/usr/share/icons/${i}" ]] && { ICON_THEME_NAME="${i}"; break; }
done

CURSOR_THEME_NAME="WhiteSur-cursors"
if clone_or_update "https://github.com/vinceliuice/WhiteSur-cursors.git" "${SRC_DIR}/WhiteSur-cursors"; then
    if [[ -d "${SRC_DIR}/WhiteSur-cursors/dist" ]]; then
        cp -ru "${SRC_DIR}/WhiteSur-cursors/dist" "${REAL_HOME}/.icons/WhiteSur-cursors" 2>/dev/null || true
        run_root cp -ru "${SRC_DIR}/WhiteSur-cursors/dist" /usr/share/icons/WhiteSur-cursors 2>/dev/null || true
    fi
fi

run_as_user gsettings set org.cinnamon.desktop.interface gtk-theme "${GTK_THEME_DARK}" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.theme name "${GTK_THEME_DARK}" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.wm.preferences theme "${GTK_THEME_DARK}" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.interface icon-theme "${ICON_THEME_NAME}" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.interface cursor-theme "${CURSOR_THEME_NAME}" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.interface cursor-size 24 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.wm.preferences button-layout 'close,minimize,maximize:' 2>/dev/null || true

# Tema Kvantum real para apps Qt5/Qt6 (VLC, OBS, qBittorrent, etc.)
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
for kt in "MacTahoeDark" "MacTahoe-Dark" "MacTahoe" "WhiteSurDark" "WhiteSur-dark" "WhiteSur"; do
    [[ -d "${KVANTUM_DIR}/${kt}" || -d "/usr/share/Kvantum/${kt}" ]] && { KVANTUM_THEME_DARK="${kt}"; break; }
done
for kt in "MacTahoeLight" "MacTahoe-Light" "MacTahoe" "WhiteSurLight" "WhiteSur"; do
    [[ -d "${KVANTUM_DIR}/${kt}" || -d "/usr/share/Kvantum/${kt}" ]] && { KVANTUM_THEME_LIGHT="${kt}"; break; }
done
if [[ -n "${KVANTUM_THEME_DARK}" ]]; then
    write_managed_file "${KVANTUM_DIR}/kvantum.kvconfig" "[General]
theme=${KVANTUM_THEME_DARK}"
    write_managed_file "${REAL_HOME}/.config/qt5ct/qt5ct.conf" "[Appearance]
icon_theme=${ICON_THEME_NAME}
style=kvantum

[Fonts]
fixed=\"SF Mono,11,-1,5,50,0,0,0,0,0\"
general=\"SF Pro Text,10,-1,5,50,0,0,0,0,0\""
    write_managed_file "${REAL_HOME}/.config/qt6ct/qt6ct.conf" "[Appearance]
icon_theme=${ICON_THEME_NAME}
style=kvantum

[Fonts]
fixed=\"SF Mono,11,-1,5,50,0,0,0,0,0\"
general=\"SF Pro Text,10,-1,5,50,0,0,0,0,0\""
    log_ok "Kvantum configurado con tema ${KVANTUM_THEME_DARK} (Qt5/Qt6)."
fi
if ! grep -q "^QT_STYLE_OVERRIDE=kvantum$" /etc/environment 2>/dev/null; then
    echo "QT_STYLE_OVERRIDE=kvantum" | run_root tee -a /etc/environment >/dev/null 2>&1 || true
fi
if ! grep -q "^QT_QPA_PLATFORMTHEME=qt5ct$" /etc/environment 2>/dev/null; then
    echo "QT_QPA_PLATFORMTHEME=qt5ct" | run_root tee -a /etc/environment >/dev/null 2>&1 || true
fi

# Dock: Plank solo en X11 (o --force-plank); en Wayland evitar problemas de posicionamiento
if [[ "${SESSION_TYPE}" != "wayland" || "${FORCE_PLANK}" == "true" ]]; then
    write_managed_file "${REAL_HOME}/.config/autostart/plank.desktop" '[Desktop Entry]
Type=Application
Name=Plank Dock
Exec=plank
X-GNOME-Autostart-enabled=true
NoDisplay=false'
    log_ok "Plank Dock habilitado (sesión ${SESSION_TYPE})."
else
    rm -f "${REAL_HOME}/.config/autostart/plank.desktop" 2>/dev/null || true
    log_warn "Plank omitido en Wayland (no es nativo). Usa el panel inferior de Cinnamon centrado o ejecuta con --force-plank si deseas probarlo."
fi

# ==============================================================================
# FASE 6: ICONO APPLE EN EL MENÚ DE CINNAMON (SPICES)
# ==============================================================================
log_info "=== [6/13] Configurando logo Apple en el menú de Cinnamon ==="

ICON_DIR="${REAL_HOME}/.local/share/icons/apple-menu"
mkdir -p "${ICON_DIR}/scalable/apps"
if ! download_valid_icon "/tmp/apple-logo" "https://cdn.simpleicons.org/apple/FFFFFF" >/dev/null; then
    cat > /tmp/apple-logo.svg << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="100%" height="100%" fill="#FFFFFF">
  <path d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"/>
</svg>
EOF
fi
cp -f /tmp/apple-logo.svg "${ICON_DIR}/scalable/apps/apple-logo.svg"
cp -f /tmp/apple-logo.svg "${REAL_HOME}/.local/share/icons/hicolor/scalable/apps/apple-logo.svg"
run_root mv -f /tmp/apple-logo.svg /usr/share/pixmaps/apple-logo.svg
run_root chmod 644 /usr/share/pixmaps/apple-logo.svg

APPLE_ICON_FILE="/usr/share/pixmaps/apple-logo.svg"
python3 - "${REAL_HOME}" "${APPLE_ICON_FILE}" << 'PYEOF'
import sys, os, glob, json
home, icon_path = sys.argv[1], sys.argv[2]
for d in [os.path.join(home, ".config/cinnamon/spices/menu@cinnamon.org"), os.path.join(home, ".cinnamon/configs/menu@cinnamon.org")]:
    if not os.path.isdir(d):
        continue
    for f in glob.glob(os.path.join(d, "*.json")):
        try:
            with open(f, "r", encoding="utf-8") as fp:
                data = json.load(fp)
            if "menu-icon-custom" in data: data["menu-icon-custom"]["value"] = True
            if "menu-icon" in data: data["menu-icon"]["value"] = icon_path
            if "menu-label" in data: data["menu-label"]["value"] = ""
            if "menu-icon-size" in data: data["menu-icon-size"]["value"] = 20
            with open(f, "w", encoding="utf-8") as fp:
                json.dump(data, fp, indent=4)
        except Exception:
            pass
PYEOF
log_ok "Logo Apple aplicado en el menú de Cinnamon."

# ==============================================================================
# FASE 7: SONIDOS macOS BIG SUR Y STARTUP CHIME
# ==============================================================================
log_info "=== [7/13] Instalando sonidos macOS Big Sur ==="
SOUND_DEST="${REAL_HOME}/.local/share/sounds/bigsur"
if clone_or_update "https://github.com/gxanshu/macos-bigsur-sound-theme-linux.git" "${SRC_DIR}/bigsur-sound"; then
    FOUND_SOUND="$(find "${SRC_DIR}/bigsur-sound" -type d -name "bigsur" | head -n 1 || true)"
    if [[ -n "${FOUND_SOUND}" ]]; then
        run_root cp -ru "${FOUND_SOUND}" /usr/share/sounds/ 2>/dev/null || true
        rm -rf "${SOUND_DEST}" && cp -a "${FOUND_SOUND}" "${SOUND_DEST}"
    fi
fi
run_as_user gsettings set org.cinnamon.desktop.sound theme-name 'bigsur' 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.sound event-sounds true 2>/dev/null || true
write_managed_file "${REAL_HOME}/.config/autostart/macos-startup-chime.desktop" '[Desktop Entry]
Type=Application
Name=macOS Startup Chime
Exec=sh -c "paplay /usr/share/sounds/bigsur/stereo/desktop-login.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/service-login.oga 2>/dev/null || true"
X-GNOME-Autostart-enabled=true'

# ==============================================================================
# FASE 8: PLYMOUTH (PANTALLA DE ARRANQUE APPLE)
# ==============================================================================
if [[ "${INSTALL_PLYMOUTH}" == "true" ]]; then
    log_info "=== [8/13] Instalando tema Apple Mac Plymouth ==="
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
    log_info "=== [8/13] Plymouth omitido (--no-plymouth) ==="
fi

# ==============================================================================
# FASE 9: APPS (LOCALSEND, APPLE TV, APPLE MUSIC, OFFICE, FIREFOX->SAFARI)
# ==============================================================================
APP_DIR="${REAL_HOME}/.local/share/applications"
APP_ICON_DIR="${REAL_HOME}/.local/share/icons/hicolor/256x256/apps"
SCALABLE_APP_DIR="${REAL_HOME}/.local/share/icons/hicolor/scalable/apps"
BIN_DIR="${REAL_HOME}/.local/bin"
IPTV_CFG_DIR="${REAL_HOME}/.config/iptvnator"

# Iconos reales con fallback SVG embebido
ICON_APPLEMUSIC="$(download_valid_icon "${APP_ICON_DIR}/applemusic" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/apple-music.svg" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/apple-music.png" || true)"
if [[ -z "${ICON_APPLEMUSIC}" ]]; then
    cat > "${APP_ICON_DIR}/applemusic.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="am" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#FF5E7E"/><stop offset="100%" stop-color="#FF2D55"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#am)"/><path fill="#FFF" d="M368 122c0-10.5-9.2-18.3-19.6-16.3l-152 29c-8.3 1.6-14.4 8.9-14.4 17.4v185.3c-10.2-6.8-23.3-10.4-37.3-9.1-27.1 2.5-48.7 23.6-50.5 50.1-2.1 31.2 22.8 56.6 53.8 56.6 29.8 0 54-23.7 54-53.5V212l134-25.6v118c-10.2-6.8-23.3-10.4-37.3-9.1-27.1 2.5-48.7 23.6-50.5 50.1-2.1 31.2 22.8 56.6 53.8 56.6 29.8 0 54-23.7 54-53.5V122z"/></svg>
EOF
    ICON_APPLEMUSIC="${APP_ICON_DIR}/applemusic.svg"
fi

ICON_APPLETV="$(download_valid_icon "${APP_ICON_DIR}/appletv" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/apple-tv-plus.svg" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/apple-tv-plus.png" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/apple-tv.svg" || true)"
if [[ -z "${ICON_APPLETV}" ]]; then
    cat > "${APP_ICON_DIR}/appletv.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="atv" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#2C2C2E"/><stop offset="100%" stop-color="#000000"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#atv)"/><path fill="#FFF" d="M168.5 190c-12 21-29 20-29 20s-2-15 9-29c10-13 26-14 26-14s3 11-6 23zm-6.5 29c14 0 20 9 30 9s18-9 31-9c12 0 25 7 32 18-28 16-23 53 5 64-7 17-16 33-28 45-11 11-18 11-28 4-11-6-21-6-32 0-10 6-18 6-28-4-16-16-29-46-29-73 0-32 21-54 47-54zm95-14h28v26h23v21h-23v55c0 11 5 16 15 16 4 0 8-1 8-1v21s-6 2-15 2c-22 0-36-12-36-35v-58h-16v-21h16v-26zm62 26h29l23 82h1l23-82h28l-37 110h-30l-37-110z"/></svg>
EOF
    ICON_APPLETV="${APP_ICON_DIR}/appletv.svg"
fi

ICON_OFFICE="$(download_valid_icon "${APP_ICON_DIR}/office" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/microsoft-office.svg" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/onlyoffice.svg" || true)"
if [[ -z "${ICON_OFFICE}" ]]; then
    cat > "${APP_ICON_DIR}/office.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="off" x1="0%" y1="0%" x2="100%" y2="100%"><stop offset="0%" stop-color="#FF6A00"/><stop offset="100%" stop-color="#D83B01"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#off)"/><path fill="#FFF" d="M148 156l142-48 82 26v244l-82 24-142-50 142 18V168l-92 22v138l-50 28V156z"/></svg>
EOF
    ICON_OFFICE="${APP_ICON_DIR}/office.svg"
fi

ICON_SAFARI="$(download_valid_icon "${APP_ICON_DIR}/safari" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/safari.svg" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/safari.png" || true)"
if [[ -z "${ICON_SAFARI}" ]]; then
    cat > "${APP_ICON_DIR}/safari.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="saf" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#1E90FF"/><stop offset="100%" stop-color="#0066CC"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="#FFF"/><circle cx="256" cy="256" r="210" fill="url(#saf)"/><polygon points="256,256 365,147 285,285" fill="#FF3B30"/><polygon points="256,256 147,365 227,227" fill="#FFF"/></svg>
EOF
    ICON_SAFARI="${APP_ICON_DIR}/safari.svg"
fi

ICON_LOCALSEND="$(download_valid_icon "${APP_ICON_DIR}/localsend" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/localsend.svg" "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/localsend.png" || true)"
if [[ -z "${ICON_LOCALSEND}" ]]; then
    cat > "${APP_ICON_DIR}/localsend.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><rect width="512" height="512" rx="115" fill="#008080"/><circle cx="256" cy="256" r="150" fill="none" stroke="#FFF" stroke-width="28"/><circle cx="256" cy="256" r="85" fill="none" stroke="#FFF" stroke-width="28"/><circle cx="256" cy="256" r="32" fill="#FFF"/></svg>
EOF
    ICON_LOCALSEND="${APP_ICON_DIR}/localsend.svg"
fi
cp -f "${APP_ICON_DIR}"/*.svg "${SCALABLE_APP_DIR}/" 2>/dev/null || true

if [[ "${INSTALL_APPS}" == "true" ]]; then
    log_info "=== [9/13] Instalando LocalSend, Apple TV, Apple Music, ONLYOFFICE y Safari ==="

    # LocalSend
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
        [[ ! -s "${BIN_DIR}/localsend" ]] && {
            fetch_latest_github_asset "localsend/localsend" "linux-x86[-_]64\.AppImage$" "${BIN_DIR}/localsend" || \
                curl -fsSL -L "https://github.com/localsend/localsend/releases/download/v1.15.4/LocalSend-1.15.4-linux-x86_64.AppImage" -o "${BIN_DIR}/localsend" || true
            chmod +x "${BIN_DIR}/localsend" 2>/dev/null || true
        }
        LOCALSEND_CMD="${BIN_DIR}/localsend --no-sandbox"
    fi
    if command -v ufw >/dev/null 2>&1; then
        run_root ufw allow 53317/tcp >/dev/null 2>&1 || true
        run_root ufw allow 53317/udp >/dev/null 2>&1 || true
    fi

    # IPTVnator (Apple TV)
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
        fetch_latest_github_asset "4gray/iptvnator" "(x86_64|amd64).*\.AppImage$" "${BIN_DIR}/iptvnator" || \
            curl -fsSL -L "https://github.com/4gray/iptvnator/releases/download/v0.16.0/iptvnator-0.16.0-linux-x86_64.AppImage" -o "${BIN_DIR}/iptvnator" || true
        chmod +x "${BIN_DIR}/iptvnator" 2>/dev/null || true
        IPTV_BIN="${BIN_DIR}/iptvnator"
        IPTV_SANDBOX_FLAG="--no-sandbox "
    fi
    preserve_or_write "${IPTV_CFG_DIR}/store.json" '{"playlists": [{"id": "spa", "name": "📺 Canales en Español", "url": "https://iptv-org.github.io/iptv/languages/spa.m3u", "autoRefresh": true}], "settings": {"player": "html5", "theme": "dark"}}'

    # Zuno (Apple Music)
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
        fetch_latest_github_asset "noFAYZ/zuno" "(amd64|x86_64).*\.AppImage$" "${BIN_DIR}/zuno" || \
            curl -fsSL -L "https://github.com/noFAYZ/zuno/releases/download/v1.4.0/Zuno_1.4.0_amd64.AppImage" -o "${BIN_DIR}/zuno" || true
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
Exec=${IPTV_BIN} ${IPTV_SANDBOX_FLAG}--ozone-platform=x11 %U
Icon=${ICON_APPLETV}
StartupWMClass=iptvnator
Terminal=false
Type=Application
Categories=AudioVideo;Video;Player;
MimeType=video/*;
StartupNotify=true"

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
else
    log_info "=== [9/13] Apps omitidas (--no-apps) ==="
fi

# Firefox -> Safari con Safari-Theme-for-Firefox
if [[ "${KEEP_FIREFOX}" != "true" ]]; then
    log_warn "Eliminando Firefox previo (.deb, Snap, Flatpak, AppImage y perfiles) para instalación limpia..."
    pkill -x firefox 2>/dev/null || true
    pkill -x firefox-bin 2>/dev/null || true
    pkill -x firefox-esr 2>/dev/null || true
    sleep 1
    pkill -9 -x firefox 2>/dev/null || true
    if command -v snap >/dev/null 2>&1 && snap list firefox >/dev/null 2>&1; then
        run_root snap remove --purge firefox >/dev/null 2>&1 || true
    fi
    if command -v flatpak >/dev/null 2>&1; then
        run_root flatpak uninstall -y --delete-data org.mozilla.firefox >/dev/null 2>&1 || true
        run_as_user flatpak uninstall -y --delete-data org.mozilla.firefox >/dev/null 2>&1 || true
    fi
    wait_for_apt
    DEBIAN_FRONTEND=noninteractive run_root apt-get purge -y firefox firefox-esr 'firefox-l10n-*' 'firefox-locale-*' >/dev/null 2>&1 || true
    run_root rm -rf "${REAL_HOME}/.mozilla/firefox" "${REAL_HOME}/.cache/mozilla/firefox" \
        "${REAL_HOME}/.var/app/org.mozilla.firefox" "${REAL_HOME}/snap/firefox" \
        /etc/firefox /etc/firefox-esr /usr/lib/firefox /usr/lib/firefox-esr /opt/firefox 2>/dev/null || true

    log_info "Instalando Firefox nativo (.deb oficial de Mozilla)..."
    run_root install -d -m 0755 /etc/apt/keyrings
    if run_root wget -q https://packages.mozilla.org/apt/repo-signing-key.gpg -O /etc/apt/keyrings/packages.mozilla.org.asc 2>/dev/null && \
       [[ -s /etc/apt/keyrings/packages.mozilla.org.asc ]]; then
        echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" | \
            run_root tee /etc/apt/sources.list.d/mozilla.list >/dev/null
        printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' | \
            run_root tee /etc/apt/preferences.d/mozilla >/dev/null
        wait_for_apt
        run_root apt-get update -qq 2>/dev/null || true
        DEBIAN_FRONTEND=noninteractive run_root apt-get install -y firefox >/dev/null 2>&1 || true
    fi
    command -v firefox >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive run_root apt-get install -y firefox-esr >/dev/null 2>&1 || true
fi

FF_BIN_CMD=""
command -v firefox >/dev/null 2>&1 && FF_BIN_CMD="firefox"
[[ -z "${FF_BIN_CMD}" ]] && command -v firefox-esr >/dev/null 2>&1 && FF_BIN_CMD="firefox-esr"

if [[ -n "${FF_BIN_CMD}" ]]; then
    if [[ -z "$(ls -d "${REAL_HOME}/.mozilla/firefox/"*.default* 2>/dev/null || true)" ]]; then
        run_as_user "${FF_BIN_CMD}" --headless -CreateProfile "default-release" >/dev/null 2>&1 || \
            timeout 8 run_as_user "${FF_BIN_CMD}" --headless >/dev/null 2>&1 || true
        sleep 1
    fi
    SAFARI_FF_SRC="${SRC_DIR}/Safari-Theme-for-Firefox"
    clone_or_update "https://github.com/diedummydie/Safari-Theme-for-Firefox.git" "${SAFARI_FF_SRC}" || true
    if [[ -f "${SAFARI_FF_SRC}/userChrome.css" && -d "${SAFARI_FF_SRC}/lib" ]]; then
        for pf in "${REAL_HOME}/.mozilla/firefox/"*.default*; do
            [[ -d "${pf}" ]] || continue
            mkdir -p "${pf}/chrome"
            cp -f "${SAFARI_FF_SRC}/userChrome.css" "${pf}/chrome/userChrome.css"
            rm -rf "${pf}/chrome/lib"
            cp -a "${SAFARI_FF_SRC}/lib" "${pf}/chrome/lib"
            append_line_if_missing "${pf}/user.js" "toolkit.legacyUserProfileCustomizations.stylesheets" 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'
            chown -R "${REAL_USER}:${REAL_GID}" "${pf}/chrome" "${pf}/user.js" 2>/dev/null || true
        done
        log_ok "Safari-Theme-for-Firefox aplicado."
    fi
    # Sobrescribir .desktop real de Firefox para que aparezca como Safari
    SAFARI_OVERRIDDEN=false
    for sys_ff in /usr/share/applications/firefox.desktop /usr/share/applications/firefox-esr.desktop; do
        if [[ -f "${sys_ff}" ]]; then
            dest_ff="${APP_DIR}/$(basename "${sys_ff}")"
            cp -f "${sys_ff}" "${dest_ff}"
            sed -i '/^Name\[/d; /^GenericName\[/d; /^Comment\[/d' "${dest_ff}"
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
Exec=${FF_BIN_CMD} %u
Icon=${ICON_SAFARI}
Terminal=false
Type=Application
Categories=Network;WebBrowser;
StartupWMClass=${FF_BIN_CMD}
StartupNotify=true
NoDisplay=${SAFARI_NODISPLAY}"
fi

chmod +x "${APP_DIR}/"*.desktop 2>/dev/null || true
run_as_user update-desktop-database "${APP_DIR}" 2>/dev/null || true
run_as_user gtk-update-icon-cache -f "${REAL_HOME}/.local/share/icons/hicolor" 2>/dev/null || true

# ==============================================================================
# FASE 10: WALLPAPERS DINÁMICOS Y SINCRONIZACIÓN DÍA/NOCHE
# ==============================================================================
log_info "=== [10/13] Instalando wallpapers dinámicos y modo oscuro automático ==="
BG_DIR="${REAL_HOME}/.local/share/backgrounds"

if clone_or_update "https://github.com/vinceliuice/WhiteSur-wallpapers.git" "${SRC_DIR}/WhiteSur-wallpapers"; then
    WS_SCREEN="1080p"
    [[ "${SCREEN_WIDTH:-1920}" -ge 2560 ]] && WS_SCREEN="2k"
    [[ "${SCREEN_WIDTH:-1920}" -ge 3840 ]] && WS_SCREEN="4k"
    (
        cd "${SRC_DIR}/WhiteSur-wallpapers"
        [[ -f "./install-wallpapers.sh" ]] && run_as_user bash ./install-wallpapers.sh -s "${WS_SCREEN}" >/dev/null 2>&1 || true
        cp -ru "./4k/"* "${BG_DIR}/WhiteSur/" 2>/dev/null || \
            find . -maxdepth 2 \( -iname "*.jpg" -o -iname "*.png" \) -exec cp -u {} "${BG_DIR}/WhiteSur/" \; 2>/dev/null || true
    )
fi

if clone_or_update "https://github.com/japamax/gnome-kde-dynamic-wallpaper-mojave.git" "${SRC_DIR}/mojave-dynamic"; then
    cp -ru "${SRC_DIR}/mojave-dynamic/"* "${BG_DIR}/Mojave-Dynamic/" 2>/dev/null || true
fi

if [[ "${ENABLE_DYNAMIC_HD}" == "true" ]]; then
    if clone_or_update "https://github.com/saint-13/Linux_Dynamic_Wallpapers.git" "${SRC_DIR}/Linux_Dynamic_Wallpapers"; then
        [[ -d "${SRC_DIR}/Linux_Dynamic_Wallpapers/Dynamic_Wallpapers" ]] && \
            run_root cp -ru "${SRC_DIR}/Linux_Dynamic_Wallpapers/Dynamic_Wallpapers/"* /usr/share/backgrounds/Dynamic_Wallpapers/ 2>/dev/null || true
    fi
fi

WP_DAY="$(find "${BG_DIR}/WhiteSur" -iname "*day*" -o -iname "*light*" | sort | head -n 1 || true)"
WP_NIGHT="$(find "${BG_DIR}/WhiteSur" -iname "*night*" -o -iname "*dark*" | sort | head -n 1 || true)"
[[ -z "${WP_DAY}" ]] && WP_DAY="$(find "${BG_DIR}/WhiteSur" \( -iname "*.jpg" -o -iname "*.png" \) | sort | head -n 1 || true)"
[[ -z "${WP_NIGHT}" ]] && WP_NIGHT="${WP_DAY}"

cat > "${BIN_DIR}/macos-day-night-sync" << EOF
#!/usr/bin/env bash
HOUR=\$(date +%-H)
if [ "\$HOUR" -ge 6 ] && [ "\$HOUR" -lt 18 ]; then
    WP="${WP_DAY}"
    THEME="${GTK_THEME_LIGHT}"
else
    WP="${WP_NIGHT}"
    THEME="${GTK_THEME_DARK}"
fi
if [ -n "\$WP" ] && [ -f "\$WP" ]; then
    gsettings set org.cinnamon.desktop.background.slideshow slideshow-enabled false 2>/dev/null || true
    gsettings set org.cinnamon.desktop.background picture-uri "file://\$WP" 2>/dev/null || true
    gsettings set org.cinnamon.desktop.background picture-options 'zoom' 2>/dev/null || true
fi
if [ -d "\$HOME/.themes/\$THEME" ] || [ -d "/usr/share/themes/\$THEME" ]; then
    gsettings set org.cinnamon.desktop.interface gtk-theme "\$THEME" 2>/dev/null || true
    gsettings set org.cinnamon.theme name "\$THEME" 2>/dev/null || true
    gsettings set org.cinnamon.desktop.wm.preferences theme "\$THEME" 2>/dev/null || true
fi
EOF
chmod +x "${BIN_DIR}/macos-day-night-sync"

write_managed_file "${REAL_HOME}/.config/systemd/user/macos-day-night.service" "[Unit]
Description=Sincronizar Wallpaper y Modo Claro/Oscuro macOS (Cinnamon)

[Service]
Type=oneshot
ExecStart=${BIN_DIR}/macos-day-night-sync"

write_managed_file "${REAL_HOME}/.config/systemd/user/macos-day-night.timer" '[Unit]
Description=Timer para Wallpaper y Modo Claro/Oscuro macOS

[Timer]
OnBootSec=1min
OnUnitActiveSec=15min
Persistent=true

[Install]
WantedBy=timers.target'

run_as_user systemctl --user daemon-reload 2>/dev/null || true
run_as_user systemctl --user enable --now macos-day-night.timer 2>/dev/null || true
run_as_user "${BIN_DIR}/macos-day-night-sync" 2>/dev/null || true

# ==============================================================================
# FASE 11: ROFI SPOTLIGHT, ACERCA DE ESTE MAC, CUSTOMIZE-MACTAHOE Y HOSTNAME
# ==============================================================================
log_info "=== [11/13] Configurando Rofi Spotlight, Acerca de este Mac y CLI ==="
ROFI_SPOT_DIR="${REAL_HOME}/.local/share/rofi-spotlight"
if clone_or_update "https://github.com/eromatiya/rofi-spotlight.git" "${SRC_DIR}/rofi-spotlight"; then
    rm -rf "${ROFI_SPOT_DIR}"
    cp -a "${SRC_DIR}/rofi-spotlight" "${ROFI_SPOT_DIR}"
    rm -rf "${ROFI_SPOT_DIR}/.git"
    chmod +x "${ROFI_SPOT_DIR}/rofi-spotlight.sh" 2>/dev/null || true
fi
if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
    ln -sf "$(command -v fdfind)" "${BIN_DIR}/fd"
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
        vbox.pack_start(Gtk.Label(label="Versión 26.0 (Cinnamon Edition)"), False, False, 6)
        cpu = subprocess.getoutput("grep -m1 'model name' /proc/cpuinfo | cut -d: -f2-").strip() or platform.processor()
        ram = subprocess.getoutput("free -h | awk '/^Mem:/ {print $2}'").strip()
        gpu = subprocess.getoutput("lspci | grep -i 'vga\\|3d' | head -n1 | cut -d: -f3-").strip()
        esc = GLib.markup_escape_text
        specs = Gtk.Label()
        specs.set_justify(Gtk.Justification.CENTER)
        specs.set_markup(
            f"<b>Equipo:</b> {esc(platform.node())}\n"
            f"<b>Procesador:</b> {esc(cpu[:34])}\n"
            f"<b>Memoria:</b> {esc(ram)}\n"
            f"<b>Gráficos:</b> {esc(gpu[:34])}\n"
            f"<b>Kernel:</b> {esc(platform.release())}"
        )
        vbox.pack_start(specs, True, True, 8)
        btn = Gtk.Button(label="Actualización de software...")
        btn.connect("clicked", self.on_update)
        vbox.pack_start(btn, False, False, 4)
    def on_update(self, _w):
        for cmd in ["mintupdate", "update-manager", "gnome-software"]:
            if subprocess.call(["which", cmd], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) == 0:
                subprocess.Popen([cmd]); return
        subprocess.Popen(["x-terminal-emulator", "-e", "bash -c 'sudo apt update && sudo apt upgrade; read -p \"Enter...\"'"])

win = AboutThisMac()
win.connect("destroy", Gtk.main_quit)
win.show_all()
Gtk.main()
EOF
chmod +x "${BIN_DIR}/about-this-mac"
run_root ln -sf "${BIN_DIR}/about-this-mac" /usr/local/bin/about-this-mac 2>/dev/null || true

cat > "${BIN_DIR}/customize-mactahoe" << EOF
#!/usr/bin/env bash
case "\${1:-}" in
    dark)
        gsettings set org.cinnamon.desktop.interface gtk-theme "${GTK_THEME_DARK}"
        gsettings set org.cinnamon.theme name "${GTK_THEME_DARK}"
        gsettings set org.cinnamon.desktop.wm.preferences theme "${GTK_THEME_DARK}"
        if [[ -n "${KVANTUM_THEME_DARK}" && -d "\${HOME}/.config/Kvantum" ]]; then
            printf '[General]\ntheme=${KVANTUM_THEME_DARK}\n' > "\${HOME}/.config/Kvantum/kvantum.kvconfig"
        fi
        echo "✓ Modo oscuro (${GTK_THEME_DARK}) y Kvantum aplicados."
        ;;
    light)
        gsettings set org.cinnamon.desktop.interface gtk-theme "${GTK_THEME_LIGHT}"
        gsettings set org.cinnamon.theme name "${GTK_THEME_LIGHT}"
        gsettings set org.cinnamon.desktop.wm.preferences theme "${GTK_THEME_LIGHT}"
        if [[ -n "${KVANTUM_THEME_LIGHT}" && -d "\${HOME}/.config/Kvantum" ]]; then
            printf '[General]\ntheme=${KVANTUM_THEME_LIGHT}\n' > "\${HOME}/.config/Kvantum/kvantum.kvconfig"
        fi
        echo "✓ Modo claro (${GTK_THEME_LIGHT}) y Kvantum aplicados."
        ;;
    *)
        echo "Uso: customize-mactahoe [dark | light]"
        ;;
esac
EOF
chmod +x "${BIN_DIR}/customize-mactahoe"
run_root ln -sf "${BIN_DIR}/customize-mactahoe" /usr/local/bin/customize-mactahoe 2>/dev/null || true

if [[ "${SET_HOSTNAME}" == "true" ]]; then
    CURRENT_HOST="$(hostname)"
    case "${CURRENT_HOST}" in
        *mint*|*ubuntu*|*debian*|*zorin*)
            run_root hostnamectl set-hostname "MacBook-Pro" 2>/dev/null || true
            echo "MacBook-Pro" | run_root tee /etc/hostname >/dev/null 2>&1 || true
            run_root sed -i "s/^127\.0\.1\.1.*/127.0.1.1\tMacBook-Pro/" /etc/hosts 2>/dev/null || true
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
# FASE 12: TERMINAL, FUSUMA, ATAJOS macOS Y UNINSTALL.SH PROPIO
# ==============================================================================
log_info "=== [12/13] Configurando efectos, Terminal, Fusuma, atajos y desinstalador ==="

run_as_user gsettings set org.cinnamon.desktop.interface enable-animations true 2>/dev/null || true
run_as_user gsettings set org.cinnamon desktop-effects true 2>/dev/null || true
run_as_user gsettings set org.cinnamon desktop-effects-minimize-effect 'traditional' 2>/dev/null || true
run_as_user gsettings set org.cinnamon desktop-effects-minimize-time 250 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.peripherals.touchpad natural-scroll true 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.peripherals.touchpad tap-to-click true 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.peripherals.mouse natural-scroll true 2>/dev/null || true

TERM_PROFILE="$(run_as_user gsettings get org.gnome.Terminal.ProfilesList default 2>/dev/null | tr -d "'" || true)"
if [[ -n "${TERM_PROFILE}" ]]; then
    TPATH="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:${TERM_PROFILE}/"
    run_as_user gsettings set "${TPATH}" visible-name 'macOS Tahoe' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" use-theme-colors false 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" background-color '#1E1E1E' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" foreground-color '#E6E6E6' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" use-transparent-background true 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" background-transparency-percent 12 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" use-system-font false 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" font 'SF Mono Regular 11' 2>/dev/null || true
    run_as_user gsettings set "${TPATH}" cursor-shape 'ibeam' 2>/dev/null || true
fi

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
      command: "xdotool key Super_L+d"
  4:
    left:
      command: "xdotool key ctrl+alt+Right"
    right:
      command: "xdotool key ctrl+alt+Left"'
FUSUMA_BIN="$(command -v fusuma 2>/dev/null || true)"
if [[ -n "${FUSUMA_BIN}" && "${SESSION_TYPE}" != "wayland" ]]; then
    FUSUMA_REAL="$(readlink -f "${FUSUMA_BIN}" 2>/dev/null || echo "${FUSUMA_BIN}")"
    write_managed_file "${REAL_HOME}/.config/systemd/user/fusuma.service" "[Unit]
Description=Fusuma (multitouch gesture recognizer)
PartOf=graphical-session.target
After=graphical-session.target

[Service]
Type=simple
ExecStart=${FUSUMA_REAL}
Restart=on-failure
RestartSec=3

[Install]
WantedBy=graphical-session.target"
    run_as_user systemctl --user daemon-reload 2>/dev/null || true
    run_as_user systemctl --user enable --now fusuma.service 2>/dev/null || true
fi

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
fi
EOF
chmod +x "${BIN_DIR}/macos-"*

run_as_user gsettings set org.cinnamon.desktop.keybindings.media-keys terminal "['<Primary><Alt>t']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.media-keys home "['<Super>e']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.media-keys screensaver "['<Super>l', '<Primary><Alt>l']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.media-keys area-screenshot "['<Super><Shift>4']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.media-keys screenshot "['<Super><Shift>3']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm close "['<Super>q', '<Alt>F4']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm minimize "['<Super>m']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm toggle-maximized "['<Super>Up']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm unmaximize "['<Super>Down']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm show-desktop "['<Super>d']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-windows "['<Alt>Tab', '<Super>Tab']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm push-tile-left "['<Super>Left']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm push-tile-right "['<Super>Right']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-to-workspace-1 "['<Super>1']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-to-workspace-2 "['<Super>2']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-to-workspace-3 "['<Super>3']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-to-workspace-4 "['<Super>4']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-to-workspace-left "['<Primary><Alt>Left']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm switch-to-workspace-right "['<Primary><Alt>Right']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm move-to-workspace-1 "['<Super><Shift>1']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm move-to-workspace-2 "['<Super><Shift>2']" 2>/dev/null || true
run_as_user gsettings set org.cinnamon.desktop.keybindings.wm move-to-workspace-3 "['<Super><Shift>3']" 2>/dev/null || true

for f in "${REAL_HOME}/.config/cinnamon/spices/grouped-window-list@cinnamon.org/"*.json; do
    [[ -f "${f}" ]] || continue
    python3 - "${f}" << 'PYEOF'
import sys, json
try:
    with open(sys.argv[1], "r", encoding="utf-8") as fp:
        data = json.load(fp)
    if "Super-num-hotkeys" in data:
        data["Super-num-hotkeys"]["value"] = False
    with open(sys.argv[1], "w", encoding="utf-8") as fp:
        json.dump(data, fp, indent=4)
except Exception:
    pass
PYEOF
done

add_custom_shortcut() {
    local id="$1" name="$2" cmd="$3" keys="$4"
    local path="/org/cinnamon/desktop/keybindings/custom-keybindings/${id}/"
    run_as_user dconf write "${path}name" "'${name}'" 2>/dev/null || true
    run_as_user dconf write "${path}command" "'${cmd}'" 2>/dev/null || true
    run_as_user dconf write "${path}binding" "['${keys}']" 2>/dev/null || true
}
add_custom_shortcut "macos_spotlight" "Abrir Spotlight (macOS)" "${BIN_DIR}/macos-spotlight" "<Primary>space"
add_custom_shortcut "macos_about" "Acerca de este Mac" "${BIN_DIR}/about-this-mac" "<Super>i"
add_custom_shortcut "macos_center" "Centrar ventana en pantalla" "${BIN_DIR}/macos-center-window" "<Super>c"
add_custom_shortcut "macos_xkill" "Forzar cierre de app congelada (xkill)" "xkill" "<Primary><Alt>Escape"

CURRENT_CUSTOM="$(run_as_user gsettings get org.cinnamon.desktop.keybindings custom-list 2>/dev/null || echo "[]")"
UPDATED_CUSTOM="$(python3 - "${CURRENT_CUSTOM}" << 'PYEOF'
import sys, ast
raw = sys.argv[1].replace("@as ", "").strip()
try:
    lst = ast.literal_eval(raw) if raw else []
except Exception:
    lst = []
for item in ["macos_spotlight", "macos_about", "macos_center", "macos_xkill"]:
    if item not in lst:
        lst.append(item)
print(str(lst))
PYEOF
)"
run_as_user gsettings set org.cinnamon.desktop.keybindings custom-list "${UPDATED_CUSTOM}" 2>/dev/null || true

# Desinstalador propio (compatible con uninstall.sh raíz)
cat > "${WORKDIR}/uninstall.sh" << 'EOF'
#!/usr/bin/env bash
set -u
echo "=== Desinstalando MacCinnamon Unificado ==="
systemctl --user disable --now macos-day-night.timer fusuma.service >/dev/null 2>&1 || true
rm -f "${HOME}/.config/systemd/user/macos-day-night.service" \
      "${HOME}/.config/systemd/user/macos-day-night.timer" \
      "${HOME}/.config/systemd/user/fusuma.service"
systemctl --user daemon-reload >/dev/null 2>&1 || true

rm -f "${HOME}/.config/autostart/macos-startup-chime.desktop" \
      "${HOME}/.config/autostart/localsend.desktop" \
      "${HOME}/.config/autostart/plank.desktop"
rm -f "${HOME}/.local/bin/about-this-mac" \
      "${HOME}/.local/bin/customize-mactahoe" \
      "${HOME}/.local/bin/macos-day-night-sync" \
      "${HOME}/.local/bin/macos-center-window" \
      "${HOME}/.local/bin/macos-spotlight"
sudo rm -f /usr/local/bin/about-this-mac /usr/local/bin/customize-mactahoe 2>/dev/null || true
rm -rf "${HOME}/.config/Kvantum/MacTahoe"* "${HOME}/.config/Kvantum/WhiteSur"*
sudo rm -rf/MacTahoe*/WhiteSur* 2>/dev/null || true
rm -f "${HOME}/.config/Kvantum/kvantum.kvconfig" "${HOME}/.config/qt5ct/qt5ct.conf" "${HOME}/.config/qt6ct/qt6ct.conf"
sudo sed -i '/^QT_STYLE_OVERRIDE=kvantum$/d' /etc/environment 2>/dev/null || true
sudo sed -i '/^QT_QPA_PLATFORMTHEME=qt5ct$/d' /etc/environment 2>/dev/null || true

LATEST="$(ls -1d "${HOME}/.macos-theme-setup/backups/"* 2>/dev/null | sort | tail -n 1 || true)"
if [[ -n "${LATEST}" && -x "${LATEST}/restore.sh" ]]; then
    bash "${LATEST}/restore.sh"
fi
echo "Desinstalación interna de Cinnamon completada."
EOF
chmod +x "${WORKDIR}/uninstall.sh"

# Permisos acotados a las rutas gestionadas por este script
run_root chown -R "${REAL_USER}:${REAL_GID}" \
    "${WORKDIR}" "${REAL_HOME}/.themes" "${REAL_HOME}/.icons" \
    "${REAL_HOME}/.local/share/themes" "${REAL_HOME}/.local/share/backgrounds" \
    "${REAL_HOME}/.local/share/applications" "${REAL_HOME}/.local/share/rofi-spotlight" \
    "${REAL_HOME}/.local/share/sounds/bigsur" "${REAL_HOME}/.local/bin" \
    "${REAL_HOME}/.config/rofi" "${REAL_HOME}/.config/fusuma" \
    "${REAL_HOME}/.config/iptvnator" "${REAL_HOME}/.config/autostart" \
    "${REAL_HOME}/.config/fontconfig" "${REAL_HOME}/.config/Kvantum" \
    "${REAL_HOME}/.config/qt5ct" "${REAL_HOME}/.config/qt6ct" 2>/dev/null || true

date "+%Y-%m-%d" > "${WORKDIR}/.installed_version"
chown "${REAL_USER}:${REAL_GID}" "${WORKDIR}/.installed_version" 2>/dev/null || true

# ==============================================================================
# FASE 13: RECARGA INTELIGENTE (X11 vs WAYLAND)
# ==============================================================================
log_info "=== [13/13] Finalizando y aplicando cambios ==="
if [[ "${SESSION_TYPE}" != "wayland" ]]; then
    run_as_user dbus-send --session --dest=org.Cinnamon --type=method_call /org/Cinnamon org.Cinnamon.Eval string:'Main.restartCinnamon(true);' >/dev/null 2>&1 || true
    log_ok "Cinnamon recargado en vivo (X11)."
else
    log_warn "Sesión Wayland: cierra sesión y vuelve a entrar para aplicar todos los cambios."
fi

echo
log_ok "Instalación completada. Respaldo y reversión: ${BACKUP_DIR}/restore.sh"
log_info "Utilidad rápida: customize-mactahoe [dark | light]"
log_info "Firefox (Safari-Theme-for-Firefox): instala Adaptive Light/Dark desde addons.mozilla.org y reinicia Firefox."
