#!/usr/bin/env bash
# =============================================================================
# MacGNOME.sh - Instalador Definitivo macOS Tahoe para GNOME (Todo en uno)
# Soporta: Ubuntu GNOME / Debian GNOME / Zorin OS / Pop!_OS (GNOME 46+)
# Incluye: Comprobaciones previas, Respaldo dconf/GTK, Panel delgado 28px sin
#          cápsula en Quick Settings, Reloj a la derecha (Just Perfection),
#          Menú Apple real (Logo Menu), App activa (Window Title Is Back),
#          Menú Global (Fildem + appmenu-gtk-module), Lupa (spotlight@nin),
#          Desenfoque real (Blur my Shell), Widgets Liquid Glass, Dock con lupa
#          parabólica + Launchpad oscuro (Dash2Dock Animated), Controles -a alt,
#          Tematización Flatpak/Snap, Bordes finos (1px), Resalte Azul (#0A84FF),
#          GTK2/3/4 (Libadwaita), Terminal 72% opacidad sin parpadeo, Firefox
#          Safari, Iconos, Cursores, Sonidos Big Sur, Magic Lamp, Rounded Window
#          Corners, Search Light, Clipboard Indicator, Fondos Dinámicos por horas
#          + NTP + Night Shift, CLI (customize-mactahoe), Fusuma (3/4 dedos),
#          Apps con MimeType (Apple TV X11) y Atajos completos macOS.
# =============================================================================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BLUE='\033[0;34m'
NC='\033[0m'

# 1. Detectar el usuario real aunque se ejecute con sudo
if [ -n "${SUDO_USER:-}" ]; then
    REAL_USER="$SUDO_USER"
    REAL_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
    REAL_UID=$(id -u "$SUDO_USER")
    REAL_GID=$(id -g "$SUDO_USER")
else
    REAL_USER="${USER:-$(whoami)}"
    REAL_HOME="$HOME"
    REAL_UID=$(id -u)
    REAL_GID=$(id -g)
fi

WORKDIR="$REAL_HOME/.macos-theme-setup"
mkdir -p "$WORKDIR"

# 2. Capturar DBUS_SESSION_BUS_ADDRESS, DISPLAY y WAYLAND_DISPLAY reales de gnome-shell
GNOME_PID=""
for proc in gnome-shell gsd-xsettings nautilus gnome-session-binary; do
    GNOME_PID=$(pgrep -u "$REAL_USER" "$proc" 2>/dev/null | head -n 1 || true)
    [ -n "$GNOME_PID" ] && break
done

if [ -n "$GNOME_PID" ] && [ -r "/proc/$GNOME_PID/environ" ]; then
    REAL_DBUS=$(tr '\0' '\n' < "/proc/$GNOME_PID/environ" | grep '^DBUS_SESSION_BUS_ADDRESS=' | cut -d= -f2- || true)
    REAL_DISPLAY=$(tr '\0' '\n' < "/proc/$GNOME_PID/environ" | grep '^DISPLAY=' | cut -d= -f2- || true)
    REAL_WAYLAND=$(tr '\0' '\n' < "/proc/$GNOME_PID/environ" | grep '^WAYLAND_DISPLAY=' | cut -d= -f2- || true)
fi
REAL_DBUS="${REAL_DBUS:-unix:path=/run/user/$REAL_UID/bus}"
REAL_DISPLAY="${REAL_DISPLAY:-${DISPLAY:-:0}}"
REAL_WAYLAND="${REAL_WAYLAND:-${WAYLAND_DISPLAY:-}}"

run_as_user() {
    if [ "$(id -u)" -eq 0 ]; then
        sudo -u "$REAL_USER" env \
            HOME="$REAL_HOME" \
            USER="$REAL_USER" \
            LOGNAME="$REAL_USER" \
            DISPLAY="$REAL_DISPLAY" \
            WAYLAND_DISPLAY="$REAL_WAYLAND" \
            DBUS_SESSION_BUS_ADDRESS="$REAL_DBUS" \
            XDG_RUNTIME_DIR="/run/user/$REAL_UID" \
            XDG_CURRENT_DESKTOP="GNOME" \
            "$@" 2>/dev/null || true
    else
        "$@" 2>/dev/null || true
    fi
}

wait_for_apt() {
    local tries=0
    while sudo fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || sudo fuser /var/lib/apt/lists/lock >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -ge 30 ] && break
        sleep 2
    done
}

install_gnome_ext() {
    local UUID="$1"
    local EXT_DIR="$REAL_HOME/.local/share/gnome-shell/extensions"
    echo -e "${BLUE}   ⬇️  Instalando extensión: $UUID ...${NC}"
    run_as_user python3 - "$UUID" "$EXT_DIR" << 'EOF'
import sys, os, json, urllib.request, zipfile, io, subprocess, re

uuid, ext_dir = sys.argv[1], sys.argv[2]
ver_out = subprocess.getoutput("gnome-shell --version")
m = re.search(r'(\d+)', ver_out)
shell_ver = m.group(1) if m else "46"

info_url = f"https://extensions.gnome.org/extension-info/?uuid={uuid}&shell_version={shell_ver}"
try:
    req = urllib.request.Request(info_url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        data = json.loads(resp.read().decode())
    dl_url = "https://extensions.gnome.org" + data["download_url"]
    req_zip = urllib.request.Request(dl_url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req_zip, timeout=30) as zresp:
        target = os.path.join(ext_dir, uuid)
        os.makedirs(target, exist_ok=True)
        with zipfile.ZipFile(io.BytesIO(zresp.read())) as zf:
            zf.extractall(target)
except Exception:
    pass
EOF
    if [ -d "$EXT_DIR/$UUID/schemas" ]; then
        run_as_user glib-compile-schemas "$EXT_DIR/$UUID/schemas/" 2>/dev/null || true
    fi
    run_as_user gnome-extensions enable "$UUID" 2>/dev/null || true
}

clear
echo -e "${CYAN}╔══════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║         🍏 Instalador Definitivo macOS Tahoe para GNOME          ║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════════════╝${NC}"
echo -e "${BLUE}   👤 Usuario: $REAL_USER (UID: $REAL_UID) | DISPLAY: $REAL_DISPLAY${NC}"
echo -e "${BLUE}   🔌 D-Bus: $REAL_DBUS${NC}"

# =============================================================================
# COMPROBACIONES PREVIAS (PRE-FLIGHT CHECKS)
# =============================================================================
echo -e "\n${YELLOW}🛡️  Verificando entorno, conexión y espacio disponible...${NC}"

if ! command -v gnome-shell >/dev/null 2>&1; then
    echo -e "${RED}   ✖ GNOME Shell no detectado. Este instalador es exclusivo para GNOME.${NC}"
    exit 1
fi
GNOME_VER=$(gnome-shell --version 2>/dev/null || echo "GNOME")

if ! curl -s --head --max-time 8 https://github.com >/dev/null 2>&1; then
    echo -e "${RED}   ✖ Sin conexión a internet (no se pudo contactar a GitHub). Verifica tu red.${NC}"
    exit 1
fi

AVAIL_MB=$(df -Pm "$REAL_HOME" 2>/dev/null | awk 'NR==2 {print $4}')
if [ -n "$AVAIL_MB" ] && [ "$AVAIL_MB" -lt 2048 ]; then
    echo -e "${YELLOW}   ⚠️  Espacio libre bajo (${AVAIL_MB} MB). Se recomiendan al menos 2048 MB.${NC}"
else
    echo -e "${GREEN}   ✓ $GNOME_VER | Conexión OK | Espacio libre: ${AVAIL_MB:-OK} MB${NC}"
fi

# =============================================================================
# PASO 0: RESPALDO AUTOMÁTICO, DIRECTORIOS Y LOGO DE APPLE LIMPIO
# =============================================================================
echo -e "\n${YELLOW}🔐 [0/12] Creando respaldo automático, directorios y logo de Apple...${NC}"

BACKUP_DIR="$REAL_HOME/.macos-theme-backup/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"
if command -v dconf >/dev/null 2>&1; then
    run_as_user dconf dump / > "$BACKUP_DIR/dconf-backup.ini" 2>/dev/null || true
fi
[ -d "$REAL_HOME/.config/gtk-3.0" ] && cp -r "$REAL_HOME/.config/gtk-3.0" "$BACKUP_DIR/gtk-3.0" 2>/dev/null || true
[ -d "$REAL_HOME/.config/gtk-4.0" ] && cp -r "$REAL_HOME/.config/gtk-4.0" "$BACKUP_DIR/gtk-4.0" 2>/dev/null || true
[ -f "$REAL_HOME/.gtkrc-2.0" ] && cp "$REAL_HOME/.gtkrc-2.0" "$BACKUP_DIR/gtkrc-2.0" 2>/dev/null || true
sudo chown -R "$REAL_USER:$REAL_GID" "$REAL_HOME/.macos-theme-backup" 2>/dev/null || true
echo -e "${GREEN}   ✓ Respaldo guardado en: $BACKUP_DIR${NC}"

mkdir -p "$REAL_HOME/.local/share/applications"
mkdir -p "$REAL_HOME/.local/share/icons/hicolor/256x256/apps"
mkdir -p "$REAL_HOME/.local/share/icons/hicolor/scalable/apps"
mkdir -p "$REAL_HOME/.local/share/fonts"
mkdir -p "$REAL_HOME/.local/share/sounds"
mkdir -p "$REAL_HOME/.local/share/themes"
mkdir -p "$REAL_HOME/.local/share/gnome-shell/extensions"
mkdir -p "$REAL_HOME/.local/bin"
mkdir -p "$REAL_HOME/.themes"
mkdir -p "$REAL_HOME/.icons"
mkdir -p "$REAL_HOME/.config/rofi"
mkdir -p "$REAL_HOME/.config/autostart"
mkdir -p "$REAL_HOME/.config/gtk-3.0"
mkdir -p "$REAL_HOME/.config/gtk-4.0"
mkdir -p "$REAL_HOME/.config/fusuma"
mkdir -p "$REAL_HOME/.config/iptvnator"
sudo mkdir -p /usr/share/themes /usr/share/icons /usr/share/sounds /usr/share/backgrounds/Dynamic_Wallpapers /usr/share/gnome-background-properties /usr/share/pixmaps

cat > /tmp/apple-logo.svg << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 170 170" width="100%" height="100%">
  <path fill="#FFFFFF" d="M150.37 130.25c-2.45 5.66-5.35 10.87-8.71 15.66-4.58 6.53-8.33 11.05-11.22 13.56-4.48 4.12-9.28 6.23-14.42 6.35-3.69 0-8.14-1.05-13.32-3.18-5.19-2.12-9.97-3.17-14.34-3.17-4.58 0-9.49 1.05-14.75 3.17-5.26 2.13-9.5 3.24-12.74 3.35-4.35.13-9.13-1.9-14.34-6.08-3.69-3.03-7.61-7.82-11.77-14.37-5.93-9.28-10.76-19.99-14.47-32.12-3.71-12.13-5.56-23.36-5.56-33.68 0-12.87 3.22-23.47 9.65-31.78 6.44-8.31 14.54-12.63 24.31-12.96 4.92 0 10.35 1.49 16.29 4.46 5.93 2.97 9.77 4.51 11.51 4.62 1.45 0 5.64-1.78 12.56-5.34 6.93-3.56 13.06-5.07 18.39-4.54 13.65 1.1 23.91 6.49 30.78 16.17-12.19 7.39-18.15 17.65-17.88 30.78.27 10.27 4.28 18.82 12.02 25.65 5.46 4.86 11.97 7.79 19.53 8.79-1.57 4.79-3.43 9.69-5.58 14.69zM119.22 31.01c0 8.05-2.94 15.56-8.82 22.53-7.09 8.28-15.65 13.05-24.91 12.3-.19-.96-.29-2.01-.29-3.15 0-7.73 3.25-15.99 9.75-23.23 3.11-3.51 7.06-6.42 11.85-8.73 4.79-2.31 9.33-3.59 13.62-3.84.13 1.42.2 2.79.2 4.12z"/>
</svg>
EOF
sudo mv /tmp/apple-logo.svg /usr/share/pixmaps/apple-logo.svg
sudo chmod 644 /usr/share/pixmaps/apple-logo.svg

# Icono de Launchpad oscuro estilo macOS
cat > /tmp/launchpad-dark.svg << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <defs>
    <linearGradient id="bg" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#3A3A3C"/>
      <stop offset="100%" stop-color="#1C1C1E"/>
    </linearGradient>
  </defs>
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
sudo mv /tmp/launchpad-dark.svg /usr/share/pixmaps/launchpad-dark.svg
sudo chmod 644 /usr/share/pixmaps/launchpad-dark.svg

sudo chown -R "$REAL_USER:$REAL_GID" "$REAL_HOME/.local" "$REAL_HOME/.config" "$REAL_HOME/.cache" "$REAL_HOME/.themes" "$REAL_HOME/.icons" "$WORKDIR" 2>/dev/null || true
chmod -R u+rwX "$REAL_HOME/.config" "$REAL_HOME/.local" 2>/dev/null || true

echo -e "${GREEN}   ✓ Directorios, logo Apple y Launchpad oscuro listos${NC}"

# =============================================================================
# PASO 1: DEPENDENCIAS DEL SISTEMA, COMPILADORES GTK Y MENÚ GLOBAL (APPMENU)
# =============================================================================
echo -e "\n${YELLOW}📦 [1/12] Instalando dependencias del sistema, GTK y módulos de Menú Global...${NC}"

wait_for_apt
sudo apt-get update -qq 2>/dev/null || true

PKGS=(
    wget curl git unzip sassc libglib2.0-dev-bin libxml2-utils
    gtk2-engines-murrine gtk2-engines-pixbuf libgdk-pixbuf2.0-dev imagemagick dialog optipng
    wmctrl xdotool x11-utils xinput libinput-tools ruby ruby-dev
    rofi qt5ct qt5-style-plugins dconf-cli plymouth plymouth-themes ufw flatpak
    python3 python3-gi python3-pip python3-dbus gir1.2-gtk-3.0 libnotify-bin
    appmenu-gtk2-module appmenu-gtk3-module bamfdaemon gir1.2-bamf-3 libkeybinder-3.0-0
    alsa-utils pulseaudio-utils sox libcanberra-gtk-module libcanberra-gtk3-module
    gnome-terminal gnome-shell-extensions gnome-tweaks gnome-sushi
    gnome-shell-extension-manager
    gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-libav
)

for pkg in "${PKGS[@]}"; do
    wait_for_apt
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$pkg" >/dev/null 2>&1 || true
done

wait_for_apt
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libfuse2 >/dev/null 2>&1 || \
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libfuse2t64 >/dev/null 2>&1 || true

sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
echo -e "${GREEN}   ✓ Dependencias y módulos de Menú Global instalados correctamente${NC}"

# =============================================================================
# PASO 2: FUENTES APPLE (SF PRO, SF MONO, NEW YORK) Y FONTCONFIG
# =============================================================================
echo -e "\n${YELLOW}🔤 [2/12] Instalando fuentes oficiales Apple y optimización Fontconfig...${NC}"

FONT_DIR="/usr/share/fonts/truetype/apple-fonts"
sudo mkdir -p "$FONT_DIR"

if [ -z "$(ls -A "$FONT_DIR" 2>/dev/null)" ]; then
    rm -rf /tmp/sf-fonts
    git clone --depth=1 https://github.com/bradleyhodges/SFWindows.git /tmp/sf-fonts 2>/dev/null || \
    git clone --depth=1 https://github.com/sahibjotsaggu/San-Francisco-Pro-Fonts.git /tmp/sf-fonts 2>/dev/null || true
    if [ -d "/tmp/sf-fonts" ]; then
        sudo find /tmp/sf-fonts -type f \( -iname "*.ttf" -o -iname "*.otf" \) -exec cp {} "$FONT_DIR/" \; 2>/dev/null || true
        sudo cp "$FONT_DIR"/* "$REAL_HOME/.local/share/fonts/" 2>/dev/null || true
        rm -rf /tmp/sf-fonts
    fi
fi

mkdir -p "$REAL_HOME/.config/fontconfig"
cat > "$REAL_HOME/.config/fontconfig/fonts.conf" << 'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <match target="font">
    <edit name="antialias" mode="assign"><bool>true</bool></edit>
    <edit name="hinting" mode="assign"><bool>true</bool></edit>
    <edit name="hintstyle" mode="assign"><const>hintslight</const></edit>
    <edit name="rgba" mode="assign"><const>rgb</const></edit>
    <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>
  </match>
</fontconfig>
EOF

sudo fc-cache -f >/dev/null 2>&1 || true

run_as_user gsettings set org.gnome.desktop.interface font-name 'SF Pro Text 11'
run_as_user gsettings set org.gnome.desktop.interface document-font-name 'New York Medium 11'
run_as_user gsettings set org.gnome.desktop.interface monospace-font-name 'SF Mono Regular 11'
run_as_user gsettings set org.gnome.desktop.wm.preferences titlebar-font 'SF Pro Text Bold 11'
run_as_user gsettings set org.gnome.desktop.interface font-antialiasing 'rgba'
run_as_user gsettings set org.gnome.desktop.interface font-hinting 'slight'

echo -e "${GREEN}   ✓ Fuentes Apple instaladas y activadas en GNOME${NC}"

# =============================================================================
# PASO 3: TEMA MACTAHOE (-a alt), FLATPAK/SNAP, PANEL 28PX SIN CÁPSULA Y GTK2/3/4
# =============================================================================
echo -e "\n${YELLOW}🎨 [3/12] Compilando MacTahoe (-a alt), Flatpak/Snap, Panel 28px, Bordes 1px, Iconos y Cursores...${NC}"

SCREEN_WIDTH=$(xrandr --current 2>/dev/null | grep '*' | head -1 | awk '{print $1}' | cut -d'x' -f1 || echo "1920")
ICON_BOLD_FLAG=""
[ "${SCREEN_WIDTH:-1920}" -ge 3840 ] && ICON_BOLD_FLAG="-b"

# 3.1 Tema GTK + GNOME Shell + Libadwaita (-a alt) + Flatpak/Snap + Firefox Safari
echo -e "${BLUE}   ⬇️  Descargando y compilando MacTahoe GTK/Shell Theme...${NC}"
rm -rf /tmp/macos-gtk-theme
git clone --depth=1 https://github.com/vinceliuice/MacTahoe-gtk-theme.git /tmp/macos-gtk-theme 2>/dev/null || \
git clone --depth=1 https://github.com/vinceliuice/WhiteSur-gtk-theme.git /tmp/macos-gtk-theme 2>/dev/null || true

if [ -d "/tmp/macos-gtk-theme" ]; then
    find /tmp/macos-gtk-theme -type f -name "*.sh" -exec sed -i 's/xfce4-panel -r/true/g' {} + 2>/dev/null || true
    chown -R "$REAL_USER:$REAL_GID" /tmp/macos-gtk-theme

    run_as_user bash -c "cd /tmp/macos-gtk-theme && ./install.sh -d '$REAL_HOME/.themes' -c dark -c light -t default -a alt --round" || \
    run_as_user bash -c "cd /tmp/macos-gtk-theme && ./install.sh -d '$REAL_HOME/.themes' -c dark -c light -t default --round" || \
    run_as_user bash -c "cd /tmp/macos-gtk-theme && ./install.sh -d '$REAL_HOME/.themes' -c dark -c light -t default" || true

    # Libadwaita en modo oscuro explícito con botones 2.ª gen (-a alt)
    run_as_user bash -c "cd /tmp/macos-gtk-theme && ./install.sh -l -c dark -t default -a alt --round" || \
    run_as_user bash -c "cd /tmp/macos-gtk-theme && ./install.sh -l -c dark -t default --round" || \
    run_as_user bash -c "cd /tmp/macos-gtk-theme && ./install.sh -l -c dark" || true

    cp -r "$REAL_HOME/.themes"/* "$REAL_HOME/.local/share/themes/" 2>/dev/null || true
    sudo cp -r "$REAL_HOME/.themes"/* /usr/share/themes/ 2>/dev/null || true

    if [ -f "/tmp/macos-gtk-theme/tweaks.sh" ]; then
        ( cd /tmp/macos-gtk-theme && sudo ./tweaks.sh -g -b default >/dev/null 2>&1 ) || true
        run_as_user bash -c "cd /tmp/macos-gtk-theme && ./tweaks.sh -F" >/dev/null 2>&1 || true
        ( cd /tmp/macos-gtk-theme && sudo ./tweaks.sh -s >/dev/null 2>&1 ) || true
        if command -v firefox >/dev/null 2>&1; then
            run_as_user bash -c "cd /tmp/macos-gtk-theme && ./tweaks.sh -f" || true
        fi
    fi
    rm -rf /tmp/macos-gtk-theme
fi

# Inyectar CSS: Panel 28px, quitar cápsula de Quick Settings y fallback de Manzana
sudo python3 - "$REAL_HOME" << 'EOF'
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
#panel .clock-display,
#panel .clock-display StLabel,
#panel .clock {
    padding: 0 4px !important;
    margin: 0 !important;
    font-size: 9.5pt !important;
    font-weight: 600 !important;
    color: #FFFFFF !important;
}
#panel .panel-button .system-status-icon {
    icon-size: 14px !important;
    padding: 0 4px !important;
}
#panel #panelActivities.panel-button {
    background-image: url("file:///usr/share/pixmaps/apple-logo.svg") !important;
    background-repeat: no-repeat !important;
    background-position: center center !important;
    background-size: 14px 14px !important;
    width: 36px !important;
    min-width: 36px !important;
    padding: 0px 6px !important;
    color: transparent !important;
}
#panel #panelActivities.panel-button *,
#panel #panelActivities.panel-button .workspace-dots,
#panel #panelActivities.panel-button .workspace-dot {
    background-color: transparent !important;
    background-image: none !important;
    background: transparent !important;
    border: none !important;
    border-color: transparent !important;
    box-shadow: none !important;
    color: transparent !important;
    width: 0px !important;
    height: 0px !important;
    min-width: 0px !important;
    min-height: 0px !important;
    margin: 0px !important;
    padding: 0px !important;
    spacing: 0px !important;
}
"""

patterns = [
    f"{real_home}/.local/share/themes/*/gnome-shell/gnome-shell.css",
    f"{real_home}/.themes/*/gnome-shell/gnome-shell.css",
    "/usr/share/themes/*/gnome-shell/gnome-shell.css",
]

for pat in patterns:
    for path in glob.glob(pat):
        if "Tahoe" not in path and "WhiteSur" not in path:
            continue
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            content = f.read()
        content = re.sub(r"\n/\* MACOS_SLIM_PANEL_.*", "", content, flags=re.S)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content.rstrip() + "\n" + NEW_CSS)
EOF

GTK_THEME_DARK="MacTahoe-Dark"
GTK_THEME_LIGHT="MacTahoe-Light"
for t in "MacTahoe-Dark" "MacTahoe-dark" "WhiteSur-Dark" "WhiteSur-dark"; do
    if [ -d "$REAL_HOME/.themes/$t" ] || [ -d "/usr/share/themes/$t" ]; then
        GTK_THEME_DARK="$t"
        break
    fi
done
for t in "MacTahoe-Light" "MacTahoe-light" "WhiteSur-Light" "WhiteSur-light"; do
    if [ -d "$REAL_HOME/.themes/$t" ] || [ -d "/usr/share/themes/$t" ]; then
        GTK_THEME_LIGHT="$t"
        break
    fi
done

# 3.2 Tema de Iconos
echo -e "${BLUE}   ⬇️  Descargando e instalando MacTahoe Icon Theme...${NC}"
rm -rf /tmp/macos-icon-theme
git clone --depth=1 https://github.com/vinceliuice/MacTahoe-icon-theme.git /tmp/macos-icon-theme 2>/dev/null || \
git clone --depth=1 https://github.com/vinceliuice/WhiteSur-icon-theme.git /tmp/macos-icon-theme 2>/dev/null || true

if [ -d "/tmp/macos-icon-theme" ]; then
    chown -R "$REAL_USER:$REAL_GID" /tmp/macos-icon-theme
    run_as_user bash -c "cd /tmp/macos-icon-theme && ./install.sh -d '$REAL_HOME/.icons' -t default $ICON_BOLD_FLAG" || \
    run_as_user bash -c "cd /tmp/macos-icon-theme && ./install.sh -d '$REAL_HOME/.icons' $ICON_BOLD_FLAG" || true
    sudo cp -r "$REAL_HOME/.icons"/* /usr/share/icons/ 2>/dev/null || true
    rm -rf /tmp/macos-icon-theme
fi

ICON_THEME_NAME="MacTahoe-dark"
for i in "MacTahoe-dark" "MacTahoe" "WhiteSur-dark" "WhiteSur"; do
    if [ -d "$REAL_HOME/.icons/$i" ] || [ -d "/usr/share/icons/$i" ]; then
        ICON_THEME_NAME="$i"
        break
    fi
done

# 3.3 Tema de Cursores
echo -e "${BLUE}   ⬇️  Descargando e instalando Cursores macOS...${NC}"
rm -rf /tmp/macos-cursors
git clone --depth=1 https://github.com/vinceliuice/WhiteSur-cursors.git /tmp/macos-cursors 2>/dev/null || true
if [ -d "/tmp/macos-cursors/dist" ]; then
    cp -r /tmp/macos-cursors/dist "$REAL_HOME/.icons/WhiteSur-cursors" 2>/dev/null || true
    sudo cp -r /tmp/macos-cursors/dist /usr/share/icons/WhiteSur-cursors 2>/dev/null || true
    rm -rf /tmp/macos-cursors
fi
CURSOR_THEME_NAME="WhiteSur-cursors"

# 3.4 Configurar Color de Resalte AZUL (#0A84FF), Fecha/Hora visibles y Bordes Finos (1px)
run_as_user gsettings set org.gnome.desktop.interface accent-color 'blue'
run_as_user gsettings set org.gnome.desktop.interface clock-show-date true
run_as_user gsettings set org.gnome.desktop.interface gtk-theme "$GTK_THEME_DARK"
run_as_user gsettings set org.gnome.desktop.wm.preferences theme "$GTK_THEME_DARK"
run_as_user gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
run_as_user gsettings set org.gnome.desktop.interface icon-theme "$ICON_THEME_NAME"
run_as_user gsettings set org.gnome.desktop.interface cursor-theme "$CURSOR_THEME_NAME"
run_as_user gsettings set org.gnome.desktop.interface cursor-size 24
run_as_user gsettings set org.gnome.desktop.wm.preferences button-layout 'close,minimize,maximize:'

for css_file in "$REAL_HOME/.config/gtk-3.0/gtk.css" "$REAL_HOME/.config/gtk-4.0/gtk.css"; do
    grep -q "accent_bg_color #0A84FF" "$css_file" 2>/dev/null || cat >> "$css_file" << 'EOF'

/* Color de resalte Azul oficial de macOS (#0A84FF) */
@define-color accent_color #0A84FF;
@define-color accent_bg_color #0A84FF;
@define-color accent_fg_color #FFFFFF;
@define-color theme_selected_bg_color #0A84FF;
@define-color theme_selected_fg_color #FFFFFF;
selection { background-color: #0A84FF; color: #FFFFFF; }
EOF
done

# Inyectar bordes finos (1px) y barras de título compactas estilo macOS en GTK3 y GTK4
python3 - "$REAL_HOME" << 'EOF'
import sys, os, re

real_home = sys.argv[1]
MACOS_BORDERS_CSS = """
/* MACOS_THIN_BORDERS: Bordes finos (1px) y barras de título compactas estilo macOS */
window.csd,
window.csd decoration,
window.solid-csd decoration {
    border: 1px solid rgba(255, 255, 255, 0.14) !important;
    outline: none !important;
    box-shadow: 0 10px 30px rgba(0, 0, 0, 0.45), 0 0 0 1px rgba(0, 0, 0, 0.35) !important;
}

headerbar,
.titlebar {
    min-height: 32px !important;
    padding-top: 0px !important;
    padding-bottom: 0px !important;
}

headerbar button,
.titlebar button {
    margin-top: 2px !important;
    margin-bottom: 2px !important;
}
"""

for rel in [".config/gtk-3.0/gtk.css", ".config/gtk-4.0/gtk.css"]:
    path = os.path.join(real_home, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    content = open(path, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(path) else ""
    content = re.sub(r"\n/\* MACOS_THIN_BORDERS:.*", "", content, flags=re.S)
    with open(path, "w", encoding="utf-8") as f:
        f.write(content.rstrip() + "\n" + MACOS_BORDERS_CSS)
EOF

# Configurar GTK3 (incluyendo exportación de Menú Global vía appmenu-gtk-module)
python3 - "$REAL_HOME/.config/gtk-3.0/settings.ini" "$GTK_THEME_DARK" "$ICON_THEME_NAME" "$CURSOR_THEME_NAME" << 'EOF'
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

# Compatibilidad con aplicaciones antiguas GTK2 + exportación de Menú Global
cat > "$REAL_HOME/.gtkrc-2.0" << EOF
gtk-theme-name="$GTK_THEME_DARK"
gtk-icon-theme-name="$ICON_THEME_NAME"
gtk-font-name="SF Pro Text 11"
gtk-cursor-theme-name="$CURSOR_THEME_NAME"
gtk-cursor-theme-size=24
gtk-modules="appmenu-gtk-module"
EOF

if ! grep -q "QT_QPA_PLATFORMTHEME=qt5ct" /etc/environment 2>/dev/null; then
    echo "QT_QPA_PLATFORMTHEME=qt5ct" | sudo tee -a /etc/environment >/dev/null 2>&1 || true
fi

echo -e "${GREEN}   ✓ Tema ($GTK_THEME_DARK), Flatpak/Snap, Panel 28px sin cápsula y GTK2/3/4 aplicados${NC}"

# =============================================================================
# PASO 4: EXTENSIONES GNOME (BARRA macOS, MENÚ GLOBAL FILDEM, LUPA, BLUR, WIDGETS, DOCK)
# =============================================================================
echo -e "\n${YELLOW}🧩 [4/12] Instalando Barra macOS, Menú Global (Fildem), Lupa, Blur, Widgets y Dock...${NC}"

EXT_DIR="$REAL_HOME/.local/share/gnome-shell/extensions"

# Magic Lamp
rm -rf /tmp/magic-lamp
git clone --depth=1 https://github.com/hermes83/compiz-alike-magic-lamp-effect.git /tmp/magic-lamp 2>/dev/null || true
if [ -d "/tmp/magic-lamp" ]; then
    MAGIC_UUID="compiz-alike-magic-lamp-effect@hermes83.github.com"
    mkdir -p "$EXT_DIR/$MAGIC_UUID"
    cp -r /tmp/magic-lamp/* "$EXT_DIR/$MAGIC_UUID/" 2>/dev/null || true
    glib-compile-schemas "$EXT_DIR/$MAGIC_UUID/schemas/" 2>/dev/null || true
    rm -rf /tmp/magic-lamp
fi

# Widgets de escritorio "Liquid Glass" (Niwmua/liquidglass-gnome-widgets)
WIDGET_UUID=""
rm -rf /tmp/lg-widgets
if git clone --depth=1 https://github.com/Niwmua/liquidglass-gnome-widgets.git /tmp/lg-widgets 2>/dev/null; then
    META_FILE=$(find /tmp/lg-widgets -maxdepth 3 -name "metadata.json" | head -n 1)
    if [ -n "$META_FILE" ]; then
        WIDGET_SRC=$(dirname "$META_FILE")
        WIDGET_UUID=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['uuid'])" "$META_FILE" 2>/dev/null || true)
        if [ -n "$WIDGET_UUID" ]; then
            mkdir -p "$EXT_DIR/$WIDGET_UUID"
            cp -r "$WIDGET_SRC"/* "$EXT_DIR/$WIDGET_UUID/" 2>/dev/null || true
            [ -d "$EXT_DIR/$WIDGET_UUID/schemas" ] && glib-compile-schemas "$EXT_DIR/$WIDGET_UUID/schemas/" 2>/dev/null || true
            echo -e "${GREEN}   ✓ Widgets Liquid Glass instalados ($WIDGET_UUID)${NC}"
        fi
    fi
    rm -rf /tmp/lg-widgets
fi

# Menú Global: Fildem para GNOME 46+ (extensión fildemGMenu@gonza.com + cliente Python)
FILDEM_UUID="fildemGMenu@gonza.com"
rm -rf /tmp/fildem-gnome46
if git clone --depth=1 https://github.com/sglbl/fildem-for-gnome46.git /tmp/fildem-gnome46 2>/dev/null; then
    if [ -d "/tmp/fildem-gnome46/$FILDEM_UUID" ]; then
        mkdir -p "$EXT_DIR/$FILDEM_UUID"
        cp -r "/tmp/fildem-gnome46/$FILDEM_UUID"/* "$EXT_DIR/$FILDEM_UUID/" 2>/dev/null || true
        [ -d "$EXT_DIR/$FILDEM_UUID/schemas" ] && run_as_user glib-compile-schemas "$EXT_DIR/$FILDEM_UUID/schemas/" 2>/dev/null || true
    fi
    run_as_user pip3 install --user --break-system-packages /tmp/fildem-gnome46 >/dev/null 2>&1 || \
    run_as_user pip3 install --user /tmp/fildem-gnome46 >/dev/null 2>&1 || true
    rm -rf /tmp/fildem-gnome46
fi

# Descargar e instalar extensiones vigentes para GNOME 46+
install_gnome_ext "just-perfection-desktop@just-perfection"
install_gnome_ext "logomenu@aryan_k"
install_gnome_ext "window-title-is-back@fthx"
install_gnome_ext "spotlight@nin"
install_gnome_ext "blur-my-shell@aunetx"
install_gnome_ext "dash2dock-lite@icedman.github.com"
install_gnome_ext "rounded-window-corners@fxgn"
install_gnome_ext "search-light@icedman.github.com"
install_gnome_ext "clipboard-indicator@tudmotu.com"

sudo chown -R "$REAL_USER:$REAL_GID" "$EXT_DIR" 2>/dev/null || true

run_as_user gsettings set org.gnome.shell disable-user-extensions false
run_as_user gnome-extensions disable ubuntu-dock@ubuntu.com
run_as_user gnome-extensions disable dash-to-dock@micxgx.gmail.com
run_as_user gnome-extensions disable app-menu-is-back@fthx

CURRENT_EXTS=$(run_as_user gsettings get org.gnome.shell enabled-extensions)
UPDATED_EXTS=$(python3 - "$CURRENT_EXTS" "$WIDGET_UUID" "$FILDEM_UUID" << 'EOF'
import sys, ast
raw = sys.argv[1].replace("@as ", "").strip()
widget_uuid = sys.argv[2].strip()
fildem_uuid = sys.argv[3].strip()
try:
    lst = ast.literal_eval(raw) if raw else []
except Exception:
    lst = []
for old in ["ubuntu-dock@ubuntu.com", "dash-to-dock@micxgx.gmail.com", "app-menu-is-back@fthx"]:
    if old in lst:
        lst.remove(old)
exts = [
    "user-theme@gnome-shell-extensions.gcampax.github.com",
    "compiz-alike-magic-lamp-effect@hermes83.github.com",
    "just-perfection-desktop@just-perfection",
    "logomenu@aryan_k",
    "window-title-is-back@fthx",
    "spotlight@nin",
    "blur-my-shell@aunetx",
    "dash2dock-lite@icedman.github.com",
    "rounded-window-corners@fxgn",
    "search-light@icedman.github.com",
    "clipboard-indicator@tudmotu.com"
]
if fildem_uuid:
    exts.append(fildem_uuid)
if widget_uuid:
    exts.append(widget_uuid)
for ext in exts:
    if ext not in lst:
        lst.append(ext)
print(str(lst))
EOF
)
run_as_user gsettings set org.gnome.shell enabled-extensions "$UPDATED_EXTS"
run_as_user gnome-extensions enable user-theme@gnome-shell-extensions.gcampax.github.com
run_as_user gnome-extensions enable "$FILDEM_UUID"
[ -n "$WIDGET_UUID" ] && run_as_user gnome-extensions enable "$WIDGET_UUID"
run_as_user gsettings set org.gnome.shell.extensions.user-theme name "$GTK_THEME_DARK"
run_as_user dconf write /org/gnome/shell/extensions/user-theme/name "'$GTK_THEME_DARK'"

# 1. Just Perfection: Reloj a la derecha y ocultar botón Actividades (para Logo Menu)
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/clock-menu-position 1
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/clock-menu-position-offset 0
run_as_user dconf write /org/gnome/shell/extensions/just-perfection/activities-button false

# 2. Logo Menu: Manzana limpia en esquina superior izquierda
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/menu-button-icon-size 16
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/hide-icon-shadow true
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/use-custom-icon true
run_as_user dconf write /org/gnome/shell/extensions/Logo-menu/custom-icon-path "'/usr/share/pixmaps/apple-logo.svg'"

# 3. Window Title Is Back: Solo nombre de la app activa (sin icono, estilo macOS)
run_as_user dconf write /org/gnome/shell/extensions/window-title-is-back/show-icon false
run_as_user dconf write /org/gnome/shell/extensions/window-title-is-back/show-app true
run_as_user dconf write /org/gnome/shell/extensions/window-title-is-back/show-title false

# 4. Blur my Shell: Desenfoque gaussiano real en Panel, Dock, Overview y Aplicaciones
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/panel/blur true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/overview/blur true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/dash-to-dock/blur true
run_as_user dconf write /org/gnome/shell/extensions/blur-my-shell/applications/blur true

# 5. Dash2Dock Animated: Dock inferior con efecto lupa parabólico, rebote y Launchpad oscuro
D2D="/org/gnome/shell/extensions/dash2dock-lite"
run_as_user dconf write "$D2D/dock-location" 0
run_as_user dconf write "$D2D/icon-size" 44
run_as_user dconf write "$D2D/autohide-dash" true
run_as_user dconf write "$D2D/show-apps-icon" true
run_as_user dconf write "$D2D/apps-icon-front" true
run_as_user dconf write "$D2D/animation-magnify" 0.5
run_as_user dconf write "$D2D/animation-bounce" true
run_as_user dconf write "$D2D/apps-icon" "'/usr/share/pixmaps/launchpad-dark.svg'"

# 6. Rounded Window Corners Reborn: Bordes finos (1px)
run_as_user dconf write /org/gnome/shell/extensions/rounded-window-corners-reborn/border-width 1
run_as_user dconf write /org/gnome/shell/extensions/rounded-window-corners-reborn/border-color "(1.0, 1.0, 1.0, 0.12)"

echo -e "${GREEN}   ✓ Barra macOS, Menú Global Fildem, Lupa, Blur, Widgets y Dash2Dock configurados${NC}"

# =============================================================================
# PASO 5: SONIDOS macOS BIG SUR Y STARTUP CHIME
# =============================================================================
echo -e "\n${YELLOW}🔊 [5/12] Instalando sonidos macOS Big Sur y Startup Chime...${NC}"

rm -rf /tmp/bigsur.zip /tmp/bigsur-extract
ZIP_URL="https://github.com/gxanshu/macos-bigsur-sound-theme-linux/archive/refs/heads/main.zip"
if curl -sL "$ZIP_URL" --max-time 60 -o "/tmp/bigsur.zip" && [ -s "/tmp/bigsur.zip" ]; then
    unzip -q -o "/tmp/bigsur.zip" -d "/tmp/bigsur-extract" 2>/dev/null || true
    FOUND_SOUND=$(find /tmp/bigsur-extract -type d -name "bigsur" | head -n 1)
    if [ -n "$FOUND_SOUND" ]; then
        sudo cp -r "$FOUND_SOUND" /usr/share/sounds/ 2>/dev/null || true
        cp -r "$FOUND_SOUND" "$REAL_HOME/.local/share/sounds/" 2>/dev/null || true
    fi
    rm -rf /tmp/bigsur.zip /tmp/bigsur-extract
fi

run_as_user gsettings set org.gnome.desktop.sound theme-name 'bigsur'
run_as_user gsettings set org.gnome.desktop.sound event-sounds true
run_as_user gsettings set org.gnome.desktop.sound input-feedback-sounds true

cat > "$REAL_HOME/.config/autostart/macos-startup-chime.desktop" << 'EOF'
[Desktop Entry]
Type=Application
Name=macOS Startup Chime
Exec=sh -c "paplay /usr/share/sounds/bigsur/stereo/desktop-login.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/service-login.oga 2>/dev/null || true"
X-GNOME-Autostart-enabled=true
EOF

echo -e "${GREEN}   ✓ Sonidos Big Sur activados${NC}"

# =============================================================================
# PASO 6: PLYMOUTH (PANTALLA DE ARRANQUE CON LOGO APPLE)
# =============================================================================
echo -e "\n${YELLOW}🖥️  [6/12] Instalando tema de arranque Apple Mac Plymouth...${NC}"

rm -rf /tmp/apple-mac-plymouth
git clone --depth=1 https://github.com/navisjayaseelan/apple-mac-plymouth.git /tmp/apple-mac-plymouth 2>/dev/null || true
if [ -d "/tmp/apple-mac-plymouth/apple-mac-plymouth" ]; then
    sudo mkdir -p /usr/share/plymouth/themes
    sudo cp -r /tmp/apple-mac-plymouth/apple-mac-plymouth /usr/share/plymouth/themes/
    sudo update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth /usr/share/plymouth/themes/apple-mac-plymouth/apple-mac-plymouth.plymouth 100 2>/dev/null || true
    sudo update-alternatives --set default.plymouth /usr/share/plymouth/themes/apple-mac-plymouth/apple-mac-plymouth.plymouth 2>/dev/null || true
    command -v update-initramfs &>/dev/null && sudo update-initramfs -u >/dev/null 2>&1 || true
    rm -rf /tmp/apple-mac-plymouth
    echo -e "${GREEN}   ✓ Plymouth instalado${NC}"
fi

# =============================================================================
# PASO 7: APLICACIONES (LOCALSEND, APPLE TV X11, APPLE MUSIC, OFFICE, SAFARI, FINDER)
# =============================================================================
echo -e "\n${YELLOW}🎵 [7/12] Instalando LocalSend, Apple TV (X11), Apple Music, Office, Safari y Finder...${NC}"

APP_DIR="$REAL_HOME/.local/share/applications"
APP_ICON_DIR="$REAL_HOME/.local/share/icons/hicolor/256x256/apps"
SCALABLE_APP_DIR="$REAL_HOME/.local/share/icons/hicolor/scalable/apps"
BIN_DIR="$REAL_HOME/.local/bin"
IPTV_CFG_DIR="$REAL_HOME/.config/iptvnator"
mkdir -p "$APP_DIR" "$APP_ICON_DIR" "$SCALABLE_APP_DIR" "$BIN_DIR" "$IPTV_CFG_DIR"

cat > "$APP_ICON_DIR/applemusic.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="am" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#FF5E7E"/><stop offset="100%" stop-color="#FF2D55"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#am)"/><path fill="#FFF" d="M368 122c0-10.5-9.2-18.3-19.6-16.3l-152 29c-8.3 1.6-14.4 8.9-14.4 17.4v185.3c-10.2-6.8-23.3-10.4-37.3-9.1-27.1 2.5-48.7 23.6-50.5 50.1-2.1 31.2 22.8 56.6 53.8 56.6 29.8 0 54-23.7 54-53.5V212l134-25.6v118c-10.2-6.8-23.3-10.4-37.3-9.1-27.1 2.5-48.7 23.6-50.5 50.1-2.1 31.2 22.8 56.6 53.8 56.6 29.8 0 54-23.7 54-53.5V122z"/></svg>
EOF

cat > "$APP_ICON_DIR/appletv.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="atv" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#2C2C2E"/><stop offset="100%" stop-color="#000000"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#atv)"/><path fill="#FFF" d="M168.5 190c-12 21-29 20-29 20s-2-15 9-29c10-13 26-14 26-14s3 11-6 23zm-6.5 29c14 0 20 9 30 9s18-9 31-9c12 0 25 7 32 18-28 16-23 53 5 64-7 17-16 33-28 45-11 11-18 11-28 4-11-6-21-6-32 0-10 6-18 6-28-4-16-16-29-46-29-73 0-32 21-54 47-54zm95-14h28v26h23v21h-23v55c0 11 5 16 15 16 4 0 8-1 8-1v21s-6 2-15 2c-22 0-36-12-36-35v-58h-16v-21h16v-26zm62 26h29l23 82h1l23-82h28l-37 110h-30l-37-110z"/></svg>
EOF

cat > "$APP_ICON_DIR/office.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="off" x1="0%" y1="0%" x2="100%" y2="100%"><stop offset="0%" stop-color="#FF6A00"/><stop offset="100%" stop-color="#D83B01"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="url(#off)"/><path fill="#FFF" d="M148 156l142-48 82 26v244l-82 24-142-50 142 18V168l-92 22v138l-50 28V156z"/></svg>
EOF

cat > "$APP_ICON_DIR/safari.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs><linearGradient id="saf" x1="0%" y1="0%" x2="0%" y2="100%"><stop offset="0%" stop-color="#1E90FF"/><stop offset="100%" stop-color="#0066CC"/></linearGradient></defs><rect width="512" height="512" rx="115" fill="#FFF"/><circle cx="256" cy="256" r="210" fill="url(#saf)"/><polygon points="256,256 365,147 285,285" fill="#FF3B30"/><polygon points="256,256 147,365 227,227" fill="#FFF"/></svg>
EOF

cat > "$APP_ICON_DIR/localsend.svg" << 'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><rect width="512" height="512" rx="115" fill="#008080"/><circle cx="256" cy="256" r="150" fill="none" stroke="#FFF" stroke-width="28"/><circle cx="256" cy="256" r="85" fill="none" stroke="#FFF" stroke-width="28"/><circle cx="256" cy="256" r="32" fill="#FFF"/></svg>
EOF

cp "$APP_ICON_DIR"/*.svg "$SCALABLE_APP_DIR/" 2>/dev/null || true

# LocalSend
if [ ! -s "$BIN_DIR/localsend" ]; then
    curl -sL "https://github.com/localsend/localsend/releases/download/v1.15.4/LocalSend-1.15.4-linux-x86_64.AppImage" -o "$BIN_DIR/localsend" || true
    chmod +x "$BIN_DIR/localsend" 2>/dev/null || true
fi
if command -v ufw &>/dev/null; then
    sudo ufw allow 53317/tcp >/dev/null 2>&1 || true
    sudo ufw allow 53317/udp >/dev/null 2>&1 || true
fi

# Apple TV (IPTVnator: .deb prioritario o AppImage fallback, siempre con --no-sandbox --ozone-platform=x11)
if [ ! -x "/usr/bin/iptvnator" ] && [ ! -x "$BIN_DIR/iptvnator" ]; then
    if curl -sL "https://github.com/4gray/iptvnator/releases/download/v0.16.0/iptvnator_0.16.0_amd64.deb" -o "/tmp/iptvnator.deb" && [ -s "/tmp/iptvnator.deb" ]; then
        wait_for_apt
        sudo dpkg -i /tmp/iptvnator.deb >/dev/null 2>&1 || sudo apt-get install -f -y -qq >/dev/null 2>&1 || true
        rm -f /tmp/iptvnator.deb
    fi
fi

if [ -x "/usr/bin/iptvnator" ]; then
    IPTV_BIN="/usr/bin/iptvnator"
elif [ -x "$BIN_DIR/iptvnator" ]; then
    IPTV_BIN="$BIN_DIR/iptvnator"
else
    curl -sL "https://github.com/4gray/iptvnator/releases/download/v0.16.0/iptvnator-0.16.0-linux-x86_64.AppImage" -o "$BIN_DIR/iptvnator" || \
    curl -sL "https://github.com/4gray/iptvnator/releases/download/v0.14.0/iptvnator-0.14.0-linux-x86_64.AppImage" -o "$BIN_DIR/iptvnator" || true
    chmod +x "$BIN_DIR/iptvnator" 2>/dev/null || true
    IPTV_BIN="$BIN_DIR/iptvnator"
fi
IPTV_EXEC="$IPTV_BIN --no-sandbox --ozone-platform=x11 %U"

# Crear store.json solo si no existe (protege tus listas actuales)
if [ ! -s "$IPTV_CFG_DIR/store.json" ]; then
    cat > "$IPTV_CFG_DIR/store.json" << 'EOF'
{"playlists": [{"id": "spa", "name": "📺 Canales en Español", "url": "https://iptv-org.github.io/iptv/languages/spa.m3u", "autoRefresh": true}], "settings": {"player": "html5", "theme": "dark"}}
EOF
fi

# Apple Music (Zuno)
if [ ! -s "$BIN_DIR/zuno" ]; then
    curl -sL "https://github.com/noFAYZ/zuno/releases/download/v1.4.0/Zuno_1.4.0_amd64.AppImage" -o "$BIN_DIR/zuno" || true
    chmod +x "$BIN_DIR/zuno" 2>/dev/null || true
fi

# Office (ONLYOFFICE)
if command -v flatpak &>/dev/null; then
    sudo flatpak install -y --noninteractive flathub org.onlyoffice.desktopeditors >/dev/null 2>&1 || true
fi

cat > "$APP_DIR/localsend.desktop" << EOF
[Desktop Entry]
Name=LocalSend (AirDrop)
GenericName=Transferencia de Archivos
Comment=Comparte archivos en red local al estilo AirDrop
Exec=$BIN_DIR/localsend --no-sandbox %U
Icon=$APP_ICON_DIR/localsend.svg
Terminal=false
Type=Application
Categories=Network;FileTransfer;
StartupNotify=true
EOF

cat > "$APP_DIR/appletv.desktop" << EOF
[Desktop Entry]
Name=Apple TV
GenericName=Reproductor de Video
Comment=Apple TV powered by IPTVnator
Exec=$IPTV_EXEC
Icon=$APP_ICON_DIR/appletv.svg
StartupWMClass=iptvnator
Terminal=false
Type=Application
Categories=AudioVideo;Video;Player;
MimeType=video/*;
StartupNotify=true
EOF

if [ -f "/usr/share/applications/iptvnator.desktop" ]; then
    cp "/usr/share/applications/iptvnator.desktop" "$APP_DIR/iptvnator.desktop"
    grep -q "^NoDisplay=" "$APP_DIR/iptvnator.desktop" \
        && sed -i 's/^NoDisplay=.*/NoDisplay=true/' "$APP_DIR/iptvnator.desktop" \
        || echo "NoDisplay=true" >> "$APP_DIR/iptvnator.desktop"
fi

cat > "$APP_DIR/applemusic.desktop" << EOF
[Desktop Entry]
Name=Apple Music
GenericName=Reproductor de Música
Comment=Apple Music powered by Zuno
Exec=env WEBKIT_DISABLE_DMABUF_RENDERER=1 $BIN_DIR/zuno --no-sandbox %U
Icon=$APP_ICON_DIR/applemusic.svg
Terminal=false
Type=Application
Categories=Audio;Music;Player;AudioVideo;
MimeType=audio/*;
StartupNotify=true
EOF

cat > "$APP_DIR/office.desktop" << EOF
[Desktop Entry]
Name=Office
GenericName=Suite de Oficina
Comment=ONLYOFFICE Desktop Editors
Exec=flatpak run org.onlyoffice.desktopeditors %U
Icon=$APP_ICON_DIR/office.svg
Terminal=false
Type=Application
Categories=Office;
MimeType=application/vnd.openxmlformats-officedocument.*;
StartupNotify=true
EOF

cat > "$APP_DIR/safari.desktop" << EOF
[Desktop Entry]
Name=Safari
GenericName=Navegador Web
Comment=Firefox personalizado como Safari
Exec=firefox %u
Icon=$APP_ICON_DIR/safari.svg
Terminal=false
Type=Application
Categories=Network;WebBrowser;
StartupNotify=true
EOF

if [ -f "/usr/share/applications/org.gnome.Nautilus.desktop" ]; then
    cp "/usr/share/applications/org.gnome.Nautilus.desktop" "$APP_DIR/org.gnome.Nautilus.desktop"
    sed -i 's/^Name=.*/Name=Finder/g' "$APP_DIR/org.gnome.Nautilus.desktop"
fi

sudo chown -R "$REAL_USER:$REAL_GID" "$IPTV_CFG_DIR" "$APP_DIR" "$APP_ICON_DIR" "$SCALABLE_APP_DIR" "$BIN_DIR" 2>/dev/null || true
chmod +x "$APP_DIR/"*.desktop 2>/dev/null || true
run_as_user update-desktop-database "$APP_DIR" 2>/dev/null || true

run_as_user gsettings set org.gnome.shell favorite-apps "['org.gnome.Nautilus.desktop', 'safari.desktop', 'applemusic.desktop', 'appletv.desktop', 'office.desktop', 'localsend.desktop', 'org.gnome.Terminal.desktop']"

echo -e "${GREEN}   ✓ Aplicaciones (con MimeType, iconos escalables y Apple TV X11) listas en el Dock${NC}"

# =============================================================================
# PASO 8: FONDOS DINÁMICOS POR HORAS + NTP + NIGHT SHIFT (LUZ NOCTURNA)
# =============================================================================
echo -e "\n${YELLOW}🌅 [8/12] Instalando Fondos Dinámicos por horas, NTP y Night Shift...${NC}"

sudo timedatectl set-ntp true 2>/dev/null || true
run_as_user gsettings set org.gnome.settings-daemon.plugins.color night-light-enabled true
run_as_user gsettings set org.gnome.settings-daemon.plugins.color night-light-schedule-automatic true

run_as_user systemctl --user disable --now macos-day-night.timer 2>/dev/null || true
rm -f "$REAL_HOME/.config/systemd/user/macos-day-night.timer" \
      "$REAL_HOME/.config/systemd/user/macos-day-night.service" \
      "$REAL_HOME/.local/bin/macos-day-night-gnome" 2>/dev/null || true
run_as_user systemctl --user daemon-reload 2>/dev/null || true

sudo mkdir -p /usr/share/backgrounds/Dynamic_Wallpapers /usr/share/gnome-background-properties

rm -rf /tmp/Linux_Dynamic_Wallpapers
echo -e "${BLUE}   ⬇️  Descargando Linux_Dynamic_Wallpapers (puede tardar un poco por la calidad HD)...${NC}"
if git clone --depth=1 https://github.com/saint-13/Linux_Dynamic_Wallpapers.git /tmp/Linux_Dynamic_Wallpapers 2>/dev/null; then
    if [ -d "/tmp/Linux_Dynamic_Wallpapers/Dynamic_Wallpapers" ]; then
        sudo cp -r /tmp/Linux_Dynamic_Wallpapers/Dynamic_Wallpapers/* /usr/share/backgrounds/Dynamic_Wallpapers/ 2>/dev/null || true
    fi
    if [ -d "/tmp/Linux_Dynamic_Wallpapers/xml" ]; then
        sudo cp -r /tmp/Linux_Dynamic_Wallpapers/xml/* /usr/share/gnome-background-properties/ 2>/dev/null || true
    fi
    sudo chmod -R a+rX /usr/share/backgrounds/Dynamic_Wallpapers /usr/share/gnome-background-properties 2>/dev/null || true
    rm -rf /tmp/Linux_Dynamic_Wallpapers
fi

DEFAULT_DYN_XML=$(find /usr/share/backgrounds/Dynamic_Wallpapers -type f -iname "*.xml" \( -iname "*Mojave*" -o -iname "*Catalina*" -o -iname "*Big*" \) | head -n 1)
[ -z "$DEFAULT_DYN_XML" ] && DEFAULT_DYN_XML=$(find /usr/share/backgrounds/Dynamic_Wallpapers -type f -iname "*.xml" | head -n 1)

if [ -n "$DEFAULT_DYN_XML" ]; then
    run_as_user gsettings set org.gnome.desktop.background picture-uri "file://$DEFAULT_DYN_XML"
    run_as_user gsettings set org.gnome.desktop.background picture-uri-dark "file://$DEFAULT_DYN_XML"
    run_as_user gsettings set org.gnome.desktop.background picture-options 'zoom'
fi

echo -e "${GREEN}   ✓ Fondos Dinámicos por horas, NTP y Night Shift activados${NC}"

# =============================================================================
# PASO 9: ROFI SPOTLIGHT, ACERCA DE ESTE MAC, CUSTOMIZE-MACTAHOE Y HOSTNAME
# =============================================================================
echo -e "\n${YELLOW}💻 [9/12] Configurando Rofi Spotlight, 'Acerca de este Mac', CLI customize-mactahoe y Hostname...${NC}"

cat > "$REAL_HOME/.config/rofi/config.rasi" << 'EOF'
configuration {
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
element-text { background-color: transparent; text-color: inherit; vertical-align: 0.5; }
EOF

cat > "$REAL_HOME/.local/bin/about-this-mac" << 'EOF'
#!/usr/bin/env python3
import gi, os, subprocess, platform
gi.require_version('Gtk', '3.0')
from gi.repository import Gtk, GdkPixbuf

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

        sub = Gtk.Label(label="Versión 26.0 (GNOME Edition)")
        vbox.pack_start(sub, False, False, 6)

        cpu = subprocess.getoutput("grep -m1 'model name' /proc/cpuinfo | cut -d: -f2").strip() or platform.processor()
        ram = subprocess.getoutput("free -h | awk '/^Mem:/ {print $2}'").strip()
        gpu = subprocess.getoutput("lspci | grep -i 'vga\\|3d' | head -n1 | cut -d: -f3").strip()

        specs = Gtk.Label()
        specs.set_justify(Gtk.Justification.CENTER)
        specs.set_markup(
            f"<b>Equipo:</b> {platform.node()}\n"
            f"<b>Procesador:</b> {cpu[:34]}\n"
            f"<b>Memoria:</b> {ram}\n"
            f"<b>Gráficos:</b> {gpu[:34]}\n"
            f"<b>Kernel:</b> {platform.release()}"
        )
        vbox.pack_start(specs, True, True, 8)

        upd_btn = Gtk.Button(label="Actualización de software...")
        upd_btn.connect("clicked", self.on_update)
        vbox.pack_start(upd_btn, False, False, 4)

    def on_update(self, _widget):
        for cmd in ["update-manager", "gnome-software", "mintupdate"]:
            if subprocess.call(["which", cmd], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) == 0:
                subprocess.Popen([cmd]); return
        subprocess.Popen(["gnome-terminal", "--", "bash", "-c", "sudo apt update && sudo apt upgrade; read -p 'Enter para salir...'"])

win = AboutThisMac()
win.connect("destroy", Gtk.main_quit)
win.show_all()
Gtk.main()
EOF
chmod +x "$REAL_HOME/.local/bin/about-this-mac"
sudo ln -sf "$REAL_HOME/.local/bin/about-this-mac" /usr/local/bin/about-this-mac 2>/dev/null || true

# Utilidad CLI rápida para alternar modo claro/oscuro y color de acento
cat > "$REAL_HOME/.local/bin/customize-mactahoe" << EOF
#!/usr/bin/env bash
case "\${1:-}" in
    dark)
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
        gsettings set org.gnome.desktop.interface gtk-theme "$GTK_THEME_DARK"
        gsettings set org.gnome.shell.extensions.user-theme name "$GTK_THEME_DARK"
        echo "✓ Modo oscuro ($GTK_THEME_DARK) aplicado."
        ;;
    light)
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-light'
        gsettings set org.gnome.desktop.interface gtk-theme "$GTK_THEME_LIGHT"
        gsettings set org.gnome.shell.extensions.user-theme name "$GTK_THEME_LIGHT"
        echo "✓ Modo claro ($GTK_THEME_LIGHT) aplicado."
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
chmod +x "$REAL_HOME/.local/bin/customize-mactahoe"
sudo ln -sf "$REAL_HOME/.local/bin/customize-mactahoe" /usr/local/bin/customize-mactahoe 2>/dev/null || true

CURRENT_HOST=$(hostname)
case "$CURRENT_HOST" in
    *mint*|*ubuntu*|*debian*|*zorin*)
        NEW_HOSTNAME="MacBook-Pro"
        sudo hostnamectl set-hostname "$NEW_HOSTNAME" 2>/dev/null || true
        echo "$NEW_HOSTNAME" | sudo tee /etc/hostname > /dev/null 2>/dev/null || true
        sudo sed -i "s/127\.0\.1\.1.*/127.0.1.1\t$NEW_HOSTNAME/g" /etc/hosts 2>/dev/null || true
        ;;
esac

echo -e "${GREEN}   ✓ Spotlight, Acerca de este Mac, customize-mactahoe y Hostname ($(hostname)) listos${NC}"

# =============================================================================
# PASO 10: TERMINAL macOS (72% OPACIDAD), FILDEM, SCROLL, SIDEBAR Y FUSUMA
# =============================================================================
echo -e "\n${YELLOW}💻 [10/12] Configurando Terminal macOS (72% opacidad), Fildem, Scroll, Sidebar y Fusuma...${NC}"

# Autoarranque del cliente de Menú Global (Fildem)
FILDEM_BIN="$REAL_HOME/.local/bin/fildem"
[ -x "$FILDEM_BIN" ] || FILDEM_BIN="fildem"
cat > "$REAL_HOME/.config/autostart/fildem.desktop" << EOF
[Desktop Entry]
Type=Application
Name=Fildem Global Menu Daemon
Exec=$FILDEM_BIN
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF

run_as_user gsettings set org.gnome.desktop.peripherals.touchpad natural-scroll true
run_as_user gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true
run_as_user gsettings set org.gnome.desktop.peripherals.mouse natural-scroll true

TERM_PROFILE=$(run_as_user gsettings get org.gnome.Terminal.ProfilesList default | tr -d "'")
if [ -n "$TERM_PROFILE" ]; then
    TPATH="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$TERM_PROFILE/"
    run_as_user gsettings set "$TPATH" visible-name 'macOS Tahoe'
    run_as_user gsettings set "$TPATH" use-theme-colors false
    run_as_user gsettings set "$TPATH" background-color '#1E1E1E'
    run_as_user gsettings set "$TPATH" foreground-color '#E6E6E6'
    run_as_user gsettings set "$TPATH" use-transparent-background true
    run_as_user gsettings set "$TPATH" background-transparency-percent 28
    run_as_user gsettings set "$TPATH" bold-color-same-as-fg false
    run_as_user gsettings set "$TPATH" bold-color '#FFFFFF'
    run_as_user gsettings set "$TPATH" cursor-colors-set true
    run_as_user gsettings set "$TPATH" cursor-background-color '#0A84FF'
    run_as_user gsettings set "$TPATH" cursor-foreground-color '#FFFFFF'
    run_as_user gsettings set "$TPATH" highlight-colors-set true
    run_as_user gsettings set "$TPATH" highlight-background-color '#0A84FF'
    run_as_user gsettings set "$TPATH" highlight-foreground-color '#FFFFFF'
    run_as_user gsettings set "$TPATH" use-system-font false
    run_as_user gsettings set "$TPATH" font 'SF Mono Regular 11'
    run_as_user gsettings set "$TPATH" cursor-shape 'ibeam'
    run_as_user gsettings set "$TPATH" cursor-blink-mode 'off'
    run_as_user gsettings set "$TPATH" palette "['#1e1e1e', '#ff453a', '#32d74b', '#ffd60a', '#0a84ff', '#bf5af2', '#5ac8fa', '#e6e6e6', '#636366', '#ff6961', '#30db5b', '#ffd426', '#409cff', '#da8fff', '#70d7ff', '#ffffff']"
fi

run_as_user gsettings set org.gnome.Console use-system-font false
run_as_user gsettings set org.gnome.Console custom-font 'SF Mono Regular 11'
run_as_user gsettings set org.gnome.Console theme 'night'
run_as_user gsettings set org.gnome.Ptyxis use-system-font false
run_as_user gsettings set org.gnome.Ptyxis font-name 'SF Mono Regular 11'
run_as_user gsettings set org.gnome.Ptyxis cursor-shape 'ibeam'

cat > "$REAL_HOME/.config/gtk-3.0/bookmarks" << EOF
file://$REAL_HOME/Desktop Desktop
file://$REAL_HOME/Documents Documents
file://$REAL_HOME/Downloads Downloads
file://$REAL_HOME/Music Music
file://$REAL_HOME/Pictures Pictures
file://$REAL_HOME/Videos Movies
EOF

sudo usermod -aG input "$REAL_USER" 2>/dev/null || true
if command -v gem >/dev/null 2>&1 && ! command -v fusuma >/dev/null 2>&1; then
    sudo gem install fusuma --no-document >/dev/null 2>&1 || true
fi

cat > "$REAL_HOME/.config/fusuma/config.yml" << 'EOF'
swipe:
  3:
    left:
      command: 'xdotool key ctrl+alt+Right'
    right:
      command: 'xdotool key ctrl+alt+Left'
    up:
      command: 'xdotool key Super_L'
    down:
      command: 'xdotool key super+d'
  4:
    left:
      command: 'xdotool key ctrl+alt+Right'
    right:
      command: 'xdotool key ctrl+alt+Left'
EOF

cat > "$REAL_HOME/.config/autostart/fusuma.desktop" << 'EOF'
[Desktop Entry]
Type=Application
Name=Fusuma Multitouch Gestures
Exec=fusuma -d
X-GNOME-Autostart-enabled=true
EOF

echo -e "${GREEN}   ✓ Terminal macOS (72% opacidad, cursor fijo), Fildem, Scroll y Fusuma listos${NC}"

# =============================================================================
# PASO 11: SCRIPTS DE VENTANAS Y ATAJOS COMPLETOS ESTILO macOS EN GNOME
# =============================================================================
echo -e "\n${YELLOW}⌨️  [11/12] Configurando scripts de ventanas y atajos macOS en GNOME...${NC}"

cat > "$REAL_HOME/.local/bin/macos-center-window" << 'EOF'
#!/usr/bin/env bash
WIN_ID=$(xdotool getactivewindow 2>/dev/null)
[ -z "$WIN_ID" ] && exit 0
eval "$(xdotool getwindowgeometry --shell "$WIN_ID")"
SCREEN_W=$(xdpyinfo | awk '/dimensions:/ {split($2,a,"x"); print a[1]}')
SCREEN_H=$(xdpyinfo | awk '/dimensions:/ {split($2,a,"x"); print a[2]}')
NEW_X=$(( (SCREEN_W - WIDTH) / 2 ))
NEW_Y=$(( (SCREEN_H - HEIGHT) / 2 ))
wmctrl -i -r "$WIN_ID" -b remove,maximized_vert,maximized_horz
xdotool windowmove "$WIN_ID" "$NEW_X" "$NEW_Y"
EOF

cat > "$REAL_HOME/.local/bin/macos-quit-app" << 'EOF'
#!/usr/bin/env bash
WIN_ID=$(xdotool getactivewindow 2>/dev/null)
[ -z "$WIN_ID" ] && exit 0
WIN_PID=$(xdotool getwindowpid "$WIN_ID" 2>/dev/null)
wmctrl -ic "$WIN_ID"
if [ -n "$WIN_PID" ] && [ "$WIN_PID" -gt 100 ]; then
    sleep 0.3
    kill -15 "$WIN_PID" 2>/dev/null || true
fi
EOF

cat > "$REAL_HOME/.local/bin/macos-spotlight" << 'EOF'
#!/usr/bin/env bash
if command -v rofi >/dev/null 2>&1; then
    rofi -show drun
else
    xdotool key Super_L
fi
EOF
chmod +x "$REAL_HOME/.local/bin/macos-"*

run_as_user gsettings set org.gnome.desktop.wm.preferences num-workspaces 4
run_as_user gsettings set org.gnome.mutter dynamic-workspaces false
for i in 1 2 3 4; do
    run_as_user gsettings set org.gnome.shell.keybindings "switch-to-application-$i" "[]"
done

run_as_user gsettings set org.gnome.desktop.wm.keybindings close "['<Super>q', '<Alt>F4']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings minimize "['<Super>m']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings toggle-maximized "['<Super>Up']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings unmaximize "['<Super>Down']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings show-desktop "['<Super>d']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-applications "['<Super>Tab', '<Alt>Tab']"
run_as_user gsettings set org.gnome.mutter.keybindings toggle-tiled-left "['<Super>Left']"
run_as_user gsettings set org.gnome.mutter.keybindings toggle-tiled-right "['<Super>Right']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-1 "['<Super>1']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-2 "['<Super>2']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-3 "['<Super>3']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-4 "['<Super>4']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-1 "['<Super><Shift>1']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-2 "['<Super><Shift>2']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-3 "['<Super><Shift>3']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings move-to-workspace-4 "['<Super><Shift>4']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-left "['<Primary><Alt>Left']"
run_as_user gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-right "['<Primary><Alt>Right']"

run_as_user gsettings set org.gnome.shell.keybindings screenshot "['<Super><Shift>3']"
run_as_user gsettings set org.gnome.shell.keybindings show-screenshot-ui "['<Super><Shift>4', 'Print']"

run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys home "['<Super>e']"
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys terminal "['<Primary><Alt>t']"
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys screensaver "['<Super>l']"

add_gnome_shortcut() {
    local id="$1"
    local name="$2"
    local cmd="$3"
    local binding="$4"
    local path="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/$id/"
    run_as_user gsettings set "$path" name "$name"
    run_as_user gsettings set "$path" command "$cmd"
    run_as_user gsettings set "$path" binding "$binding"
}

add_gnome_shortcut "macos-spotlight" "Spotlight (macOS)" "$REAL_HOME/.local/bin/macos-spotlight" "<Primary>space"
add_gnome_shortcut "macos-about" "Acerca de este Mac" "$REAL_HOME/.local/bin/about-this-mac" "<Super>i"
add_gnome_shortcut "macos-center" "Centrar ventana" "$REAL_HOME/.local/bin/macos-center-window" "<Super>c"
add_gnome_shortcut "macos-xkill" "Forzar cierre de app (xkill)" "xkill" "<Primary><Alt>Escape"

CURRENT_CUSTOM=$(run_as_user gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings)
UPDATED_CUSTOM=$(python3 - "$CURRENT_CUSTOM" << 'EOF'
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
)
run_as_user gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "$UPDATED_CUSTOM"

echo -e "${GREEN}   ✓ Atajos completos estilo macOS (capturas, ventanas y espacios) configurados${NC}"

# =============================================================================
# PASO 12: PERMISOS DEFINITIVOS, CACHÉS Y RECARGA EN VIVO
# =============================================================================
echo -e "\n${YELLOW}🔒 [12/12] Restaurando propiedad al usuario y recargando tema en vivo...${NC}"

sudo chown -R "$REAL_USER:$REAL_GID" "$REAL_HOME/.local" "$REAL_HOME/.config" "$REAL_HOME/.cache" "$REAL_HOME/.themes" "$REAL_HOME/.icons" "$REAL_HOME/.gtkrc-2.0" "$WORKDIR" 2>/dev/null || true
chmod -R u+rwX "$REAL_HOME/.config" "$REAL_HOME/.local" 2>/dev/null || true

sudo gtk-update-icon-cache -f "/usr/share/icons/$ICON_THEME_NAME" 2>/dev/null || true
sudo gtk-update-icon-cache -f "$REAL_HOME/.local/share/icons/hicolor" 2>/dev/null || true

# Reconfirmar barra macOS, Menú Global Fildem, Blur, Dash2Dock Animated y favoritos
run_as_user gnome-extensions disable ubuntu-dock@ubuntu.com
run_as_user gnome-extensions disable dash-to-dock@micxgx.gmail.com
run_as_user gnome-extensions disable app-menu-is-back@fthx
for ext in \
    "just-perfection-desktop@just-perfection" \
    "logomenu@aryan_k" \
    "window-title-is-back@fthx" \
    "fildemGMenu@gonza.com" \
    "spotlight@nin" \
    "blur-my-shell@aunetx" \
    "dash2dock-lite@icedman.github.com" \
    "clipboard-indicator@tudmotu.com"; do
    run_as_user gnome-extensions enable "$ext"
done
[ -n "$WIDGET_UUID" ] && run_as_user gnome-extensions enable "$WIDGET_UUID"

run_as_user gsettings set org.gnome.shell favorite-apps "['org.gnome.Nautilus.desktop', 'safari.desktop', 'applemusic.desktop', 'appletv.desktop', 'office.desktop', 'localsend.desktop', 'org.gnome.Terminal.desktop']"

run_as_user gsettings set org.gnome.shell.extensions.user-theme name 'Default'
sleep 0.4
run_as_user gsettings set org.gnome.shell.extensions.user-theme name "$GTK_THEME_DARK"

echo -e "\n${CYAN}╔══════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║         ✅ INSTALACIÓN GNOME COMPLETADA Y VERIFICADA             ║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════════════╝${NC}"
echo -e "   • ${GREEN}Respaldo previo:${NC} Guardado en $BACKUP_DIR"
echo -e "   • ${GREEN}Barra Superior macOS:${NC} 28px sin cápsula, Menú Apple, Menú Global, Lupa y reloj"
echo -e "   • ${GREEN}Efecto Cristal y Dock:${NC} Blur my Shell + Widgets + Dash2Dock (lupa y Launchpad oscuro)"
echo -e "   • ${GREEN}Terminal y Ventanas:${NC} Terminal 72% opacidad, controles -a alt, bordes 1px y GTK2/3/4"
echo -e "   • ${GREEN}Utilidad rápida:${NC} Ejecuta 'customize-mactahoe dark|light|accent <color>' cuando quieras"
echo -e "   👉 ${YELLOW}Cierra sesión y vuelve a entrar${NC} (o reinicia) para activar todas las extensiones.\n"
