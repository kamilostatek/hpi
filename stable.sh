#!/bin/bash
# HaierPi 1.4.5 Stable - aktualizator na bazie alpha13.sh
set -euo pipefail
SERVICE="haier"
BASE_DIR="/opt/haier"
CONFIG="/opt/config.ini"
PACKAGE="1.4.5_stable.tar.gz"
SHA="86f7a0ecf24d54876e278037e85ac8c06933a7595ac551105cd0b21e3be116dd"
TMP="$(mktemp -d)"
ITEMS=(static templates main.py HPi)
SOURCE_PYHAIER="env/lib/python3.9/site-packages/PyHaier"
BACKUP=""
CHANGING=0
finish() {
    local rc=$?
    trap - EXIT
    if (( rc != 0 && CHANGING )); then
        echo "Błąd aktualizacji. Przywracam poprzednią wersję..." >&2
        systemctl stop "$SERVICE" || true
        local item
        for item in "${ITEMS[@]}"; do
            rm -rf -- "$BASE_DIR/$item"
            if [[ -e "$BACKUP/$item" ]]; then
                cp -a -- "$BACKUP/$item" "$BASE_DIR/$item" || { echo "Błąd przywracania: $BACKUP" >&2; exit 1; }
            fi
        done
        cp -a "$BACKUP/config.ini" "$CONFIG" || exit 1
        systemctl start "$SERVICE" || true
    fi
    rm -rf -- "$TMP"
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
[[ $EUID -eq 0 ]] || { echo 'Uruchom jako root.'; exit 1; }
[[ -f "$CONFIG" && -x "$BASE_DIR/env/bin/python" ]] || { echo 'Wymagana istniejąca instalacja HaierPi.'; exit 1; }
PYTHON="$BASE_DIR/env/bin/python"
SITE_PACKAGES="$("$PYTHON" -c 'import sysconfig; print(sysconfig.get_path("purelib"))')"
case "$SITE_PACKAGES" in
    "$BASE_DIR"/env/lib/python3.*/site-packages) ;;
    *) echo "Nieoczekiwany katalog bibliotek: $SITE_PACKAGES" >&2; exit 1 ;;
esac
[[ -d "$SITE_PACKAGES" ]] || { echo 'Brak katalogu site-packages.' >&2; exit 1; }
TARGET_PYHAIER="${SITE_PACKAGES#"$BASE_DIR/"}/PyHaier"
ITEMS+=("$TARGET_PYHAIER")
echo "Python: $("$PYTHON" --version)"
echo "PyHaier: $SITE_PACKAGES/PyHaier"
systemctl cat "$SERVICE" >/dev/null
echo "📦 Wklejam pliki z paczki 1.4.5 Stable"
curl -fsSL --retry 2 https://github.com/kamilostatek/hpi/raw/refs/heads/main/1.4.5_stable.tar.gz -o "$TMP/$PACKAGE"
printf '%s  %s\n' "$SHA" "$TMP/$PACKAGE" | sha256sum -c -
mkdir "$TMP/stage"
tar -xzf "$TMP/$PACKAGE" -C "$TMP/stage"
[[ -f "$TMP/stage/$SOURCE_PYHAIER/__init__.py" ]] || { echo 'Brak biblioteki PyHaier w paczce.' >&2; exit 1; }
if [[ "$SOURCE_PYHAIER" != "$TARGET_PYHAIER" ]]; then
    mkdir -p "$TMP/stage/$(dirname "$TARGET_PYHAIER")"
    mv -- "$TMP/stage/$SOURCE_PYHAIER" "$TMP/stage/$TARGET_PYHAIER"
fi
for item in "${ITEMS[@]}"; do [[ -e "$TMP/stage/$item" ]]; done
systemctl stop "$SERVICE"
BACKUP="/var/backups/haierpi-145-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -m 700 -p "$BACKUP"
# W razie błędu tworzenia kopii nie zmieniamy żadnego pliku aplikacji.
if ! (set -e; cp -a "$CONFIG" "$BACKUP/config.ini" || exit 1; for item in "${ITEMS[@]}"; do if [[ -e "$BASE_DIR/$item" ]]; then mkdir -p "$BACKUP/$(dirname "$item")" || exit 1; cp -a "$BASE_DIR/$item" "$BACKUP/$item" || exit 1; fi; done); then
    systemctl start "$SERVICE" || true
    exit 1
fi
CHANGING=1
cp -a "$CONFIG" "${CONFIG}.backup"
cd "$BASE_DIR"
for item in "${ITEMS[@]}"; do rm -rf -- "$BASE_DIR/$item"; cp -a "$TMP/stage/$item" "$BASE_DIR/$item"; done
echo "✅ Podmiana zakończona"
echo
# -------------------------------------------------
# FUNKCJE
# -------------------------------------------------
config_has() {
    local section="$1" key="$2"
    awk -v sec="[$section]" -v key="$key" '
    { sub(/\r$/, ""); if ($0 ~ /^[[:space:]]*\[/) {line=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", line); inside=(line==sec)} }
    inside && $0 ~ "^[[:space:]]*" key "[[:space:]]*=" {found=1}
    END {exit !found}' "$CONFIG"
}
insert_after_section() {
    local section="$1" content="$2" tmp
    tmp="$(mktemp "${CONFIG}.XXXXXX")"
    if ! awk -v sec="[$section]" -v txt="$content" '
    {line=$0; sub(/\r$/, "", line); gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)}
    line == sec {print; print txt; found=1; next}
    {print}
    END {if (!found) exit 1}' "$CONFIG" > "$tmp"; then
        rm -f "$tmp"; echo "Brak sekcji $section" >&2; return 1
    fi
    chmod --reference="$CONFIG" "$tmp"
    chown --reference="$CONFIG" "$tmp"
    mv "$tmp" "$CONFIG"
}
ensure() {
    local section="$1" key="$2" value="$3"
    if ! config_has "$section" "$key"; then
        insert_after_section "$section" "$key = $value"
        echo "ℹ️  Wpis $key dodany"
    else
        echo "ℹ️  Wpis $key istnieje"
    fi
}
# -------------------------------------------------
# CWU
# -------------------------------------------------
if ! config_has SETTINGS dhwuse; then
    read -r -p "Czy korzystasz z CWU? [t/n]: " -n 1 answer < /dev/tty
    echo
    [[ "$answer" =~ [Tt] ]] && DHW=1 || DHW=0
    ensure SETTINGS dhwuse "$DHW"
else
    echo "ℹ️  Wpis dhwuse istnieje"
fi
# ZONE
ensure SETTINGS zone_frost_enable 0
ensure SETTINGS zone_frost_temp -5
ensure SETTINGS zone_frost_mode quiet
ensure SETTINGS zone_warm_enable 0
ensure SETTINGS zone_warm_temp 10
ensure SETTINGS zone_warm_mode quiet_flimit
# EMERGENCY
ensure SETTINGS emergency_intemp 20.0
# DHW TEMP
ensure SETTINGS dhwtemp builtin
ensure HOMEASSISTANT dhwsensor ''
# ANTI LEGIONELLA & DHW HEATER ASSIST
ensure SETTINGS dhw_heater_assist_below_temp 10
ensure SETTINGS dhw_heater_assist_enable 0
ensure SETTINGS anti_legionella_temp 60.0
ensure SETTINGS anti_legionella_enable 0
# NO LIMIT MODE
ensure SETTINGS dhwnolimit_mode turbo
# DIRECT THERMOSTAT
ensure SETTINGS direct_inside_settemp 22.0
# UI_FONT
ensure MAIN ui_font inter
ensure SETTINGS antifreeze_custom_enable 0
ensure SETTINGS antifreeze_custom_outtemp 1
ensure SETTINGS antifreeze_custom_twi 4
ensure SETTINGS antifreeze_custom_two 4
ensure SETTINGS antifreeze_custom_runtime_min 0.5
ensure SETTINGS service_test_duration_s 30
ensure SETTINGS thermostat_on 1
ensure SETTINGS heatingcurve_last manual
# MQTT SNAPSHOT INTERVAL
ensure MQTT snapshot_interval_s 30
# RESTORE LAST OPERATING STATE
ensure SETTINGS restore_state_on_boot 1
# FLIMIT - nowy wpis, bez nadpisywania istniejacego
ensure SETTINGS flimit_manual_state 0
# -------------------------------------------------
# START
# -------------------------------------------------
echo
echo "🚀 Startuję usługę Haier..."
systemctl start "$SERVICE"
sleep 3
systemctl is-active --quiet "$SERVICE"
CHANGING=0
echo "✅ OK: USŁUGA WYSTARTOWAŁA"
echo "Kopia zapasowa: $BACKUP"
