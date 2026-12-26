&lt;div align=&quot;center&quot;&gt;

# 🍎 macOS Tahoe Installer for Linux

Transforma tu escritorio Linux en una experiencia macOS auténtica, elegante y funcional.

[License: MIT](https://www.google.com/search?q=LICENSE)
[GNOME](https://www.google.com/search?q=https%3A%2F%2Fwww.gnome.org%2F)
[Cinnamon](https://www.google.com/search?q=https%3A%2F%2Flinuxmint.com%2F)
[XFCE](https://www.google.com/search?q=https%3A%2F%2Fwww.xfce.org%2F)
[Bash](https://www.google.com/search?q=https%3A%2F%2Fwww.gnu.org%2Fsoftware%2Fbash%2F)

**Instalación automatizada · Detección de escritorio y sesión (X11/Wayland) · Personalización para GNOME, Cinnamon y XFCE**

[Instalación](#instalación) · [Opciones CLI](#opciones-de-línea-de-comandos) · [Compatibilidad](#compatibilidad) · [Características](#características) · [Actualización](#actualización) · [Desinstalación](#desinstalación)

&lt;/div&gt;

---

## 📸 Vista previa

&lt;div align=&quot;center&quot;&gt;

&lt;img src=&quot;assets/preview.png&quot; alt=&quot;Escritorio Linux con apariencia macOS Tahoe&quot; width=&quot;100%&quot;/&gt;

*Transformación visual inspirada en macOS Tahoe: temas GTK y Kvantum, iconos, fuentes, sonidos, fondos dinámicos, paneles y aplicaciones.*

&lt;/div&gt;

---

## ✨ Características

macOS Tahoe Installer for Linux automatiza la personalización del escritorio Linux mediante instaladores independientes para GNOME, Cinnamon y XFCE.

El instalador principal identifica la distribución, el usuario real y el entorno gráfico, valida la combinación detectada y ejecuta el script correspondiente reenviando las banderas CLI.

### Características principales

- 🛡️ **Gestión de errores y respaldos reversibles:** ejecución segura en Bash, detección de sesión X11/Wayland, copias de seguridad previas a los cambios y desinstalador local (`~/.macos-theme-setup/uninstall.sh`).
- 📦 **Dependencias y fuentes persistentes:** repositorios clonados en `sources/` para facilitar actualizaciones posteriores sin descargar todo de nuevo.
- 🔤 **Fuentes:** SF Pro, SF Compact, SF Mono y New York, junto con ajustes de renderizado `fontconfig`.
- 🧩 **Liquid Glass:** extensión de GNOME para efectos de transparencia y desenfoque.
- 🌅 **Fondos dinámicos:** fondos inspirados en Mojave y WhiteSur según el escritorio, con cambio automático día/noche.
- 🎨 **Tema GTK e iconos:** MacTahoe GTK y MacTahoe Icon Theme.
- 🎭 **Tema Qt real con Kvantum:** instala `MacTahoe-kde` (con respaldo a `WhiteSur-kde`), genera `kvantum.kvconfig`, `qt5ct.conf` y `qt6ct.conf`, y configura `QT_STYLE_OVERRIDE=kvantum` en `/etc/environment` para unificar aplicaciones Qt5/Qt6 (VLC, OBS, qBittorrent, etc.).
- 🔊 **Sonidos:** tema de sonidos inspirado en macOS Big Sur.
- 🔍 **Spotlight:** lanzador Rofi personalizado.
- 🚀 **Dock:** integración de Plank en X11 (omitido automáticamente en sesiones Wayland, con opción `--force-plank` en Cinnamon).
- 🖥️ **Plymouth:** pantalla de arranque personalizada (opcional con `--no-plymouth`).
- 🦊 **Firefox → Safari limpio:** reinstalación de Firefox nativo `.deb` oficial de Mozilla (con APT pinning) y aplicación de `Safari-Theme-for-Firefox` (`userChrome.css`, `lib/` y `user.js`). En Cinnamon y XFCE se ofrece `--keep-firefox` para conservar la instalación actual.
- 🎵 **Zuno:** cliente de YouTube Music personalizado como Apple Music.
- 📡 **LocalSend:** transferencia de archivos en red local (con inicio automático en bandeja).
- 📺 **IPTVnator:** reproductor multimedia personalizado como Apple TV (junto con `mpv` y códecs GStreamer en XFCE).
- 📝 **ONLYOFFICE:** integración visual de Desktop Editors con mensajes de progreso durante la descarga desde Flathub.
- 🔐 **GDM:** personalización de la pantalla de inicio de sesión en GNOME, cuando corresponda.
- 🕒 **Barra superior fija en GNOME:** fecha y hora ancladas al extremo derecho (`just-perfection` con `clock-menu-position-offset 20`, sin segundos) y números tabulares (`tabular-nums`) para evitar desplazamientos horizontales.
- 🪟 **Gestión de ventanas y atajos:** utilidades inspiradas en macOS; en XFCE, `<Super>q` usa la acción nativa `close_window_key` de `xfwm4`.
- 🔧 **Parches de estabilidad en XFCE:** conserva el parche anti-crash de `whiskermenu` (`xfce4-panel -r` → `true`) y la recarga/reparación del fondo negro en `xfdesktop`.
- 💻 **Terminal:** personalización de fuentes y colores.
- 🪔 **Magic Lamp:** efecto de minimización en GNOME y Cinnamon.
- 👁️ **Quick Look:** vista previa de archivos mediante herramientas compatibles con cada entorno.
- 📜 **Touchpad y Fusuma:** desplazamiento natural y gestos multitáctiles mediante gema `fusuma` y servicio `fusuma.service` (en X11).
- 🍏 **Acerca de este Mac:** ventana informativa (`about-this-mac`) con escapado seguro de texto Pango.
- 🌓 **CLI `customize-mactahoe`:** cambio rápido entre modo claro y oscuro (incluyendo colores de acento en GNOME).
- 🏷️ **Hostname opcional:** el cambio de nombre del equipo (`MacBook-Pro` en GNOME/Cinnamon, `MacBook-Neo` en XFCE) solo se aplica si se pasa `--set-hostname`.

> **Importante:** la disponibilidad de cada característica depende del escritorio, la versión del sistema, el tipo de sesión (X11/Wayland) y las capacidades del hardware.

---

## 🖥️ Compatibilidad

| Distribución | Escritorio contemplado | Estado |
|---|---|---|
| Ubuntu | GNOME | Compatible según el proyecto |
| Zorin OS | GNOME | Compatible según el proyecto |
| Fedora | GNOME | Compatibilidad declarada; requiere validación del instalador |
| Linux Mint | Cinnamon | Compatible según el proyecto |
| Linux Mint | XFCE | Compatible según el proyecto |
| Debian | GNOME, Cinnamon y XFCE | Compatible según el proyecto |
| Arch Linux | GNOME, Cinnamon y XFCE | Compatibilidad declarada; requiere validación |
| Manjaro | GNOME, Cinnamon y XFCE | Compatibilidad declarada; requiere validación |
| Pop!_OS | GNOME | Compatible según el proyecto |
| openSUSE | GNOME, Cinnamon y XFCE | Soporte experimental; puede requerir ajustes |

### Entornos no admitidos

- KDE Plasma.
- LXQt.
- Otros escritorios no contemplados en la lista de compatibilidad.

---

## 📊 Diferencias entre escritorios

| Característica | GNOME | Cinnamon | XFCE |
|---|---|---|---|
| Gestor de ventanas | Mutter | Muffin | xfwm4 |
| Detección Wayland | Sí | Sí (omite Plank y `fusuma.service`) | Sí (omite Plank y `fusuma.service`) |
| Magic Lamp | Sí | Sí | No |
| Liquid Glass | Sí | No | No |
| Panel / Dock | Dash to Dock | Panel nativo / Plank (X11) | Panel XFCE (`whiskermenu` parcheado) / Plank (X11) |
| Tema Qt (Kvantum) | Sí (`MacTahoe-kde` / `WhiteSur-kde`) | Sí (`MacTahoe-kde` / `WhiteSur-kde`) | Sí (`MacTahoe-kde` / `WhiteSur-kde`) |
| Firefox → Safari | Sí (reinstalación limpia `.deb`) | Sí (reinstalación limpia o `--keep-firefox`) | Sí (reinstalación limpia o `--keep-firefox`) |
| Explorador | Nautilus | Nemo | Thunar |
| Terminal | GNOME Terminal | Configuración GTK | XFCE Terminal |
| Pantalla de bloqueo | Nativa de GNOME | Nativa de Cinnamon | light-locker |
| Fondo dinámico | Mojave | Extensión Cinnamon / Mojave | Mojave (`xfdesktop` autoreparado) |
| Reloj / barra fija | Anclado a la derecha con `tabular-nums` | Nativo | Nativo |
| `customize-mactahoe` | `dark`, `light`, `accent <color>` | `dark`, `light` | `dark`, `light` |
| Hostname (`--set-hostname`) | `MacBook-Pro` | `MacBook-Pro` | `MacBook-Neo` |
| Portapapeles | Clipboard Indicator | Clipit | xfce4-clipman-plugin |
| Menú global opcional | Extensión / Shell | No aplica | `xfce4-appmenu-plugin` |

---

## 📋 Requisitos

- Una distribución Linux compatible.
- GNOME 46+, Cinnamon 5.4+ o XFCE 4.18+.
- Una sesión gráfica iniciada (no ejecutar desde una terminal root independiente).
- Conexión a internet y aproximadamente 4 GB de espacio disponible.
- Bash, `sudo` y Git.
- Una copia de seguridad de tus configuraciones personales.

### Recomendaciones importantes

1. Cierra las aplicaciones abiertas, especialmente **Firefox**, antes de iniciar la instalación.
2. Guarda tus documentos y trabajos abiertos.
3. Ejecuta el instalador desde tu sesión gráfica habitual.

---

## 🚀 Instalación

### Método recomendado: clonar el repositorio completo

`install.sh` necesita tener `gnome.sh`, `cinnamon.sh` y `xfce.sh` en el mismo directorio:

```bash
git clone https://github.com/AntonSiMal/Them-macOS-Tahoe-Installer-for-Linux.git
cd Them-macOS-Tahoe-Installer-for-Linux
chmod +x install.sh
sudo ./install.sh
```

También puedes pasar banderas directamente a `install.sh` (se reenvían al script del escritorio detectado):

```bash
sudo ./install.sh --no-plymouth --keep-firefox
```

### Instalación rápida mediante descarga

```bash
git clone https://github.com/AntonSiMal/Them-macOS-Tahoe-Installer-for-Linux.git /tmp/macOS-Tahoe-Installer
cd /tmp/macOS-Tahoe-Installer
chmod +x install.sh
sudo ./install.sh
```

### Instaladores individuales

| Archivo | Entorno |
|---|---|
| `gnome.sh` | GNOME |
| `cinnamon.sh` | Cinnamon |
| `xfce.sh` | XFCE |

No ejecutes los tres instaladores manualmente sobre el mismo escritorio.

---

## ⚙️ Opciones de línea de comandos

| Bandera | Disponible en | Descripción |
|---|---|---|
| `--no-plymouth` | GNOME, Cinnamon, XFCE | Omite la instalación del tema de arranque Plymouth. |
| `--no-apps` | GNOME, Cinnamon, XFCE | Omite LocalSend, Zuno (Apple Music), IPTVnator (Apple TV) y ONLYOFFICE. |
| `--set-hostname` | GNOME, Cinnamon, XFCE | Cambia el hostname del equipo (`MacBook-Pro` o `MacBook-Neo`). Es opt-in. |
| `--keep-firefox` | Cinnamon, XFCE | Conserva el Firefox actual (sin desinstalación previa) y solo aplica `Safari-Theme-for-Firefox`. |
| `--force-plank` | Cinnamon | Activa Plank incluso en sesión Wayland (no recomendado). |
| `-h`, `--help` | GNOME, Cinnamon, XFCE | Muestra la ayuda de uso del script. |

### Utilidad rápida `customize-mactahoe`

Una vez instalado, puedes cambiar la apariencia desde cualquier terminal:

```bash
# En GNOME, Cinnamon y XFCE
customize-mactahoe dark
customize-mactahoe light

# Solo en GNOME (colores de acento)
customize-mactahoe accent <blue|teal|green|yellow|orange|red|pink|purple|slate>
```

---

## 🔄 Actualización

El actualizador (`update.sh`) lee los repositorios persistentes en `sources/` y actualiza, entre otros, `MacTahoe-gtk-theme`, `MacTahoe-kde` (Kvantum), `Safari-Theme-for-Firefox` y `bigsur-sound`, preservando la configuración del reloj fijo en GNOME (`clock-menu-position-offset 20`), `about-this-mac` y el tamaño de cursor.

```bash
curl -fL https://raw.githubusercontent.com/AntonSiMal/Them-macOS-Tahoe-Installer-for-Linux/main/update.sh -o /tmp/mac-updater.sh
chmod +x /tmp/mac-updater.sh
sudo /tmp/mac-updater.sh
```

> **Importante:** el actualizador valida dependencias, distribución y escritorio antes de modificar archivos.

---

## ⌨️ Atajos de teclado

| Atajo | Acción |
|---|---|
| `Ctrl + Espacio` | Abrir Spotlight |
| `Super + I` | Acerca de este Mac |
| `Super + E` | Abrir el explorador de archivos |
| `Ctrl + Alt + T` | Abrir la terminal |
| `Super + Q` | Cerrar la aplicación activa (`close_window_key` nativo en XFCE) |
| `Super + M` | Minimizar la ventana |
| `Super + Flecha arriba` | Maximizar o restaurar |
| `Super + C` | Centrar la ventana |
| `Ctrl + Alt + Esc` | Herramienta de cierre forzoso, si está configurada |
| `Super + 1/2/3` | Cambiar de área de trabajo, si está configurado |
| `Ctrl + Alt + ←/→` | Cambiar de área de trabajo |
| `Super + D` | Mostrar u ocultar el escritorio |
| `Super + L` | Bloquear la pantalla |

---

## 🔁 Después de la instalación

| Entorno | Acción recomendada |
|---|---|
| GNOME con Wayland | Cerrar sesión y volver a entrar |
| GNOME con X11 | Seguir las indicaciones del instalador |
| Cinnamon | Seguir las indicaciones del instalador |
| XFCE | Cerrar sesión y volver a entrar si es necesario |
| Todos | Reiniciar el equipo si se modificaron grupos (`input`), `/etc/environment` (Kvantum) o Plymouth |

**Firefox (`Safari-Theme-for-Firefox`):** para completar la integración visual de las pestañas y barra de direcciones, instala opcionalmente desde Mozilla Add-ons:
- [Safari Adapt Light](https://addons.mozilla.org/en-US/firefox/addon/safari-adapt-light/)
- [Safari Adapt Dark](https://addons.mozilla.org/en-US/firefox/addon/safari-adapt-dark/)
- [Reload in Address Bar](https://addons.mozilla.org/en-US/firefox/addon/reload-in-address-bar/)

---

## 🗑️ Desinstalación

El script `uninstall.sh` ejecuta primero el desinstalador local (`~/.macos-theme-setup/uninstall.sh`) si existe, y luego limpia los temas GTK/iconos/Kvantum, `QT_STYLE_OVERRIDE=kvantum` en `/etc/environment`, `fusuma.service`, `about-this-mac`, `customize-mactahoe`, apps personalizadas, accesos directos y el hostname (si fue cambiado a `MacBook-Pro`).

```bash
curl -fL https://raw.githubusercontent.com/AntonSiMal/Them-macOS-Tahoe-Installer-for-Linux/main/uninstall.sh -o /tmp/mac-uninstaller.sh
chmod +x /tmp/mac-uninstaller.sh
sudo /tmp/mac-uninstaller.sh
```

- Haz una copia de seguridad de tus archivos personales antes de desinstalar.
- No elimines manualmente los directorios de respaldo hasta terminar el proceso.

---

## 🐛 Solución de problemas

### Las aplicaciones Qt (VLC, OBS, qBittorrent) no toman el tema
Cierra sesión y vuelve a entrar (o reinicia) para que se cargue `QT_STYLE_OVERRIDE=kvantum` desde `/etc/environment`. Comprueba que la variable esté activa:

```bash
echo "$QT_STYLE_OVERRIDE"
```

### El tema Safari no se aplica en Firefox
Verifica que el perfil activo tenga `toolkit.legacyUserProfileCustomizations.stylesheets` habilitado y los archivos `chrome/userChrome.css` y `chrome/lib/`. Reinicia Firefox después de instalar los complementos recomendados.

### Los gestos multitáctiles no funcionan
Fusuma requiere X11 y pertenencia al grupo `input`. Comprueba tus grupos:

```bash
groups "$USER"
```

Si fuiste agregado al grupo `input`, cierra sesión y vuelve a entrar o reinicia el equipo.

### El fondo dinámico no cambia
Comprueba la sincronización de hora del sistema:

```bash
timedatectl status
sudo timedatectl set-ntp true
```

### Liquid Glass o Magic Lamp no funcionan
Depende de la versión del escritorio, la extensión y el tipo de sesión. En GNOME Wayland, cierra sesión y vuelve a entrar después de instalar o actualizar extensiones.

### Las fuentes no se aplican
Actualiza la caché y comprueba las fuentes instaladas:

```bash
fc-cache -fv
fc-list | grep -i "SF Pro"
```

### LocalSend no encuentra otros dispositivos
Comprueba que ambos dispositivos estén en la misma red y que el firewall permita el puerto `53317` TCP/UDP.

### El instalador no detecta el escritorio
Revisa las variables de sesión desde una terminal dentro de tu sesión gráfica normal:

```bash
echo "$XDG_CURRENT_DESKTOP"
echo "$XDG_SESSION_DESKTOP"
echo "$DESKTOP_SESSION"
```

---

## 📁 Estructura del proyecto

```text
Them-macOS-Tahoe-Installer-for-Linux/
│
├── install.sh
├── gnome.sh
├── cinnamon.sh
├── xfce.sh
├── update.sh
├── uninstall.sh
│
├── assets/
│   └── preview.png
│
├── README.md
└── LICENSE
```

---

## 🙏 Créditos

| Proyecto | Autor o comunidad | Aporte |
|---|---|---|
| [MacTahoe GTK Theme](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fvinceliuice%2FMacTahoe-gtk-theme) | vinceliuice | Tema GTK |
| [MacTahoe Icon Theme](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fvinceliuice%2FMacTahoe-icon-theme) | vinceliuice | Iconos |
| [MacTahoe KDE (Kvantum)](https://github.com/vinceliuice/MacTahoe-kde) | vinceliuice | Tema Kvantum para apps Qt5/Qt6 |
| [WhiteSur KDE (Kvantum)](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fvinceliuice%2FWhiteSur-kde) | vinceliuice | Tema Kvantum de respaldo |
| [Safari Theme for Firefox](https://github.com/diedummydie/Safari-Theme-for-Firefox) | diedummydie | Tema Safari para Firefox |
| [SFWindows](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fbradleyhodges%2FSFWindows) | bradleyhodges | Fuentes |
| [Liquid Glass](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fryohsuke1231%2Fliquid-glass) | ryohsuke1231 | Efectos para GNOME |
| [Compiz Alike Magic Lamp](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fhermes83%2Fcompiz-alike-magic-lamp-effect) | hermes83 | Efecto Magic Lamp para GNOME |
| [Cinnamon Magic Lamp](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fklangman%2FCinnamonMagicLamp) | klangman | Efecto Magic Lamp para Cinnamon |
| [WhiteSur Wallpapers](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fvinceliuice%2FWhiteSur-wallpapers) | vinceliuice | Fondos de pantalla |
| [Mojave Dynamic Wallpaper](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fjapamax%2Fgnome-kde-dynamic-wallpaper-mojave) | japamax | Fondos dinámicos |
| [macOS Big Sur Sound Theme](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fgxanshu%2Fmacos-bigsur-sound-theme-linux) | gxanshu | Sonidos |
| [Rofi Spotlight](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Feromatiya%2Frofi-spotlight) | eromatiya | Lanzador |
| [Plank Themes](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FMacintosh98%2FMacOS-Mojave-Plank-themes) | Macintosh98 | Temas para Plank |
| [Apple Mac Plymouth](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fnavisjayaseelan%2Fapple-mac-plymouth) | navisjayaseelan | Tema Plymouth |
| [Cinnamon Dynamic Wallpaper](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FTobiZog%2Fcinnamon-dynamic-wallpaper) | TobiZog | Fondos dinámicos para Cinnamon |
| [Fusuma](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Fiberianpig%2Ffusuma) | iberianpig | Gestos multitáctiles |
| [GNOME Sushi](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FGNOME%2Fsushi) | GNOME Project | Vista previa de archivos |
| [Zuno](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FnoFAYZ%2Fzuno) | noFAYZ | Cliente de YouTube Music |
| [LocalSend](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2Flocalsend%2Flocalsend) | LocalSend | Transferencia de archivos |
| [IPTVnator](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2F4gray%2Fiptvnator) | 4gray | Reproductor IPTV |
| [ONLYOFFICE](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FONLYOFFICE%2FDesktopEditors) | ONLYOFFICE | Suite ofimática |

---

## ⚖️ Licencia y aviso legal

Este proyecto está distribuido bajo la **Licencia MIT**. Consulta el archivo [LICENSE](https://www.google.com/search?q=LICENSE) para conocer sus términos.

macOS, Apple, Safari, Apple Music, Apple TV, Finder, SF Pro, SF Compact, SF Mono y New York son marcas o denominaciones asociadas a Apple Inc. Este proyecto es independiente y no está afiliado, patrocinado ni respaldado por Apple Inc.

Zuno, IPTVnator, LocalSend y ONLYOFFICE son proyectos independientes. El usuario es responsable del contenido, licencias y servicios que utilice mediante estas aplicaciones y recursos de terceros.

---

## 🤝 Contribuir

Las contribuciones son bienvenidas.

1. Realiza un fork del repositorio.
2. Crea una rama para tu cambio: `git checkout -b feature/mi-funcionalidad`
3. Guarda los cambios: `git commit -m "Añade nueva funcionalidad"`
4. Envía la rama: `git push origin feature/mi-funcionalidad`
5. Abre un Pull Request.

Si encuentras un error, abre un [Issue](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FAntonSiMal%2FThem-macOS-Tahoe-Installer-for-Linux%2Fissues) indicando distribución, versión, entorno de escritorio, tipo de sesión (Wayland o X11) y mensaje de error completo.

---

&lt;div align=&quot;center&quot;&gt;

**Hecho con ❤️ por [AntonSiMal](https://www.google.com/search?q=https%3A%2F%2Fgithub.com%2FAntonSiMal) para la comunidad Linux.**

[⬆️ Volver arriba](#macos-tahoe-installer-for-linux)

&lt;/div&gt;
