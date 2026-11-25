#!/usr/bin/env bash
# Examen Parcial 2 de SAD · registro del examen (NO lo borres ni lo pares).
# Lo arranca solo ./lab.sh y va en segundo plano. Apunta en .registro/registro.txt:
#   - cuándo se activa y se desactiva internet (cada 5 s),
#   - si entra mucho texto de golpe en uno de los ficheros del examen (pegado); lo que entra se guarda en .registro/pegados/,
#   - una copia de los ficheros del examen cada minuto (si han cambiado) en .registro/copias/,
#   - qué ficheros se abren FUERA del kit (carpeta personal, /tmp y discos externos) y qué repositorios de Git,
#   - qué ficheros aparecen en el kit que no venían en el zip (con copia),
#   - si se conecta una memoria USB, se arranca otro contenedor o se abre otro programa,
#   - si el registro ha estado parado.
# El registro va dentro de la entrega.
cd "$(dirname "$0")" || exit 1
KIT=$PWD
REG="$KIT/.registro"
ESTADO="$HOME/.sad-ex2-registro/$(echo "$KIT" | md5sum | cut -c1-8)"   # fuera del kit
SAL=faro-marea-2026
FICHEROS="firewall/nftables.conf firewall/wireguard/wg0.conf remoto/wireguard/wg0.conf ids/local.rules ssh/bastionado.conf"
UMBRAL=200        # caracteres nuevos en un intervalo que se consideran «pegado»
INTERVALO=2
CADA_COPIA=60
CADA_RED=5

mkdir -p "$REG/pegados" "$REG/copias" "$REG/nuevos" "$ESTADO" || exit 1

# Cada línea lleva la huella de la anterior: si se borra o se cambia una, al corregir se nota
apunta() {
    (
        flock -w 5 8
        mkdir -p "$REG"
        linea="$(date '+%d/%m/%Y %H:%M:%S')  $*"
        ant=$(cat "$ESTADO/cadena" 2>/dev/null || echo inicio)
        h=$(printf '%s' "$ant|$linea|$SAL" | sha256sum | cut -c1-12)
        echo "$linea  #$h" >> "$REG/registro.txt"
        echo "$h" > "$ESTADO/cadena"
    ) 8>"$ESTADO/cadena.lock" 9>&-
}
if [ "${1:-}" = --apunta ]; then shift; apunta "$@"; exit; fi
exec 9>"$ESTADO/lock"
flock -n 9 || exit 0               # ya hay uno en marcha

plano() { echo "${1//\//_}"; }     # firewall/nftables.conf → firewall_nftables.conf

if [ -s "$REG/registro.txt" ] && [ ! -f "$ESTADO/latido" ]; then apunta "⚠️  Falta el estado del registro (borrado)"; fi
if [ -f "$ESTADO/latido" ]; then
    ultimo=$(cat "$ESTADO/latido")
    (( $(date +%s) - ultimo > 15 )) && apunta "⚠️  Registro reanudado: estuvo parado desde $(date -d "@$ultimo" '+%H:%M:%S')"
fi
apunta "Registro en marcha (equipo $(hostname), usuario $USER)"

for f in $FICHEROS; do [ -f "$f" ] && cp "$f" "$ESTADO/$(plano "$f")"; done

hay_red() { timeout 1 bash -c '</dev/tcp/1.1.1.1/443' 2>/dev/null || timeout 1 bash -c '</dev/tcp/8.8.8.8/53' 2>/dev/null; }

copias() {   # copia de los ficheros que han cambiado desde la última
    local f p hora
    hora=$(date +%H%M%S)
    for f in $FICHEROS; do
        [ -f "$f" ] || continue
        p=$(plano "$f")
        cmp -s "$f" "$ESTADO/copia-$p" 2>/dev/null && continue
        cp "$f" "$REG/copias/$hora-$p"
        cp "$f" "$ESTADO/copia-$p"
    done
}

# ---------- ficheros abiertos fuera del examen ----------
VIGIA="sad-ex2-vigia-$(basename "$ESTADO")"
vigia_en_marcha() { [ "$(docker inspect -f '{{.State.Running}}' "$VIGIA" 2>/dev/null)" = "true" ]; }
USUARIO="$(id -u):$(id -g)"
docker info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless && USUARIO=0:0
OCULTAS='cache|config|local|mozilla|vscode[^/]*|docker|sad-ex2-registro|gnupg|dbus|pki|nv|npm|nvm|var|java|gradle|thunderbird|cursor[^/]*|windsurf[^/]*|steam|wine|cargo|rustup|m2|android'
modo=completo; fallos=0
arrancar_vigia() {
    local montar=(-v "$HOME":/casa:ro -v "$ESTADO":/estado) mirar=/casa fuera d
    fuera="/(\.($OCULTAS)|node_modules|snap)(/|\$)|/\.git/(objects|logs|hooks|refs)(/|\$)"
    if [ $modo = completo ]; then
        for d in /tmp /media /run/media /mnt; do
            [ -d "$d" ] && montar+=(-v "$d":"/fuera$d":ro) && mirar+=" /fuera$d"
        done
    else
        fuera='/(\.[^/]*|node_modules|snap)(/|$)'
    fi
    docker rm -f "$VIGIA" >/dev/null 2>&1
    docker run -d --rm --name "$VIGIA" --label com.docker.compose.project=sad-ex2-vigia --network none \
        --user "$USUARIO" "${montar[@]}" -e FUERA="$fuera" -e MIRAR="$mirar" sad-ex2:1 \
        sh -c 'exec inotifywait -m -r -q -e open --format "%e|%w%f" --exclude "$FUERA" $MIRAR >> /estado/aperturas' >/dev/null 2>&1
}
interesa() {   # de /tmp y de los .git, solo lo que dice algo
    sed -E "s|^/casa|$HOME|; s|^/fuera||; s|^(.*)/\.git/.*|\1 (repositorio Git)|; s|^(.*)/\.git\$|\1 (repositorio Git)|" |
        grep -vF "$KIT/" | grep -vxF "$KIT (repositorio Git)" |
        grep -E '^/tmp/.*\.(txt|md|conf|rules|sh|pdf|docx?|odt|html?|zip|gz|png|jpe?g)$|^/[^t]|^/t[^m]|^/tm[^p]|^/tmp[^/]|\(repositorio Git\)$'
}
revisar_aperturas() {   # lo nuevo del vigía: cada fichero de fuera del kit se apunta una vez
    local total leidas nuevos
    [ -f "$ESTADO/aperturas" ] || return
    total=$(wc -l < "$ESTADO/aperturas")
    leidas=$(cat "$ESTADO/leidas" 2>/dev/null || echo 0)
    (( total < leidas )) && { apunta "⚠️  Han vaciado la lista del vigilante de ficheros"; leidas=0; }
    (( total > leidas )) || return
    mkdir -p "$REG"; touch "$REG/fuera-del-examen.txt" "$ESTADO/vistos"
    sed -n "$((leidas + 1)),${total}p" "$ESTADO/aperturas" | grep -v ISDIR | cut -d'|' -f2- | interesa |
        sort -u | grep -vxFf "$ESTADO/vistos" > "$ESTADO/nuevos"
    echo "$total" > "$ESTADO/leidas"
    [ -s "$ESTADO/nuevos" ] || return
    cat "$ESTADO/nuevos" >> "$ESTADO/vistos"
    cat "$ESTADO/nuevos" >> "$REG/fuera-del-examen.txt"
    nuevos=$(wc -l < "$ESTADO/nuevos")
    head -10 "$ESTADO/nuevos" | while read -r ruta; do apunta "⚠️  Abierto fuera del examen: ${ruta/#$HOME/\~}"; done
    (( nuevos > 10 )) && apunta "⚠️  … y $((nuevos - 10)) ficheros más abiertos fuera del examen (lista: .registro/fuera-del-examen.txt)"
}
vigia_avisado=0
vigilar_vigia() {
    [ $modo = no ] && return
    if vigia_en_marcha; then fallos=0; return; fi
    if (( vigia_avisado )); then
        fallos=$((fallos + 1))
        apunta "Vigilante de ficheros parado: vuelto a arrancar (puede ser el equipo, no el alumno)"
        # Si no se sostiene (límite de inotify del equipo), vigila menos; y si tampoco, se deja
        if (( fallos >= 3 )); then
            fallos=0
            if [ $modo = completo ]; then modo=basico; apunta "Vigilante de ficheros: modo básico (solo la carpeta personal)"
            else modo=no; apunta "Vigilante de ficheros: no se puede usar en este equipo"; return; fi
        fi
    fi
    if arrancar_vigia; then (( vigia_avisado )) || apunta "Vigilante de ficheros en marcha"
    else (( vigia_avisado )) || apunta "⚠️  No he podido arrancar el vigilante de ficheros (¿falta la imagen? ./lab.sh arrancar)"; fi
    vigia_avisado=1
}

# ---------- ficheros que no venían en el kit ----------
revisar_kit() {
    [ -f manifiesto.txt ] || return
    touch "$ESTADO/kit-vistos"
    find . -path ./.registro -prune -o ! -type d -print | cut -c3- | grep -vxFf manifiesto.txt |
        grep -vE '^(entrega\.txt|entrega-ex2-[^/]*\.tar\.gz|(firewall|remoto|ids|ssh)/.*(nftables\.conf|wg0\.conf|local\.rules|bastionado\.conf)~)$|(^|/)(4913|\.[^/]*\.sw[a-z]|sed[A-Za-z0-9]{6})$' |
        grep -vxFf "$ESTADO/kit-vistos" | head -30 | while read -r f; do
            echo "$f" >> "$ESTADO/kit-vistos"
            apunta "⚠️  Fichero que no venía en el kit: $f ($(stat -Lc %s "$f" 2>/dev/null) bytes)"
            [ -f "$f" ] && [ "$(stat -Lc %s "$f")" -lt 200000 ] && cp -L "$f" "$REG/nuevos/$(plano "$f")" 2>/dev/null
        done
}

# ---------- programas ----------
PROGRAMAS='code|codium|cursor|windsurf|firefox.*|chrome|chromium.*|brave.*|opera|msedge|evince|okular|atril|xreader|soffice.*|gedit|gnome-text-edit|kate|xed|mousepad|obsidian|typora|ollama|lm-studio|LM Studio|gpt4all|jan|discord|Discord|telegram.*|Telegram|whatsapp.*|anydesk|teamviewer.*|rustdesk|VirtualBoxVM|VBoxHeadless|qemu-system.*|vmware.*|ssh|sshd-session|nc|ncat'
RAROS='ollama|lm-studio|LM Studio|gpt4all|jan|discord|Discord|telegram.*|Telegram|whatsapp.*|anydesk|teamviewer.*|rustdesk|VirtualBoxVM|VBoxHeadless|qemu-system.*|vmware.*|ssh|sshd-session|nc|ncat|firefox.*|chrome|chromium.*|brave.*|opera|msedge'
programas() { ps -u "$(id -u)" -o comm= 2>/dev/null | grep -xE "$PROGRAMAS" | sort -u; }
programas > "$ESTADO/programas"
[ -s "$ESTADO/programas" ] && apunta "Programas abiertos al empezar: $(tr '\n' ' ' < "$ESTADO/programas")"
revisar_programas() {
    programas > "$ESTADO/programas.nuevo"
    comm -13 "$ESTADO/programas" "$ESTADO/programas.nuevo" | while read -r c; do
        if grep -qxE "$RAROS" <<<"$c"; then apunta "⚠️  Programa abierto: $c"; else apunta "Programa abierto: $c"; fi
    done
    sort -u "$ESTADO/programas" "$ESTADO/programas.nuevo" -o "$ESTADO/programas"
}

# ---------- otros contenedores ----------
otros_contenedores() { docker ps --format '{{.Names}}|{{.Label "com.docker.compose.project"}}' 2>/dev/null | grep -vE '\|sad-ex2(a|b|-vigia)$' | cut -d'|' -f1 | sort; }
otros_contenedores > "$ESTADO/contenedores"
[ -s "$ESTADO/contenedores" ] && apunta "Otros contenedores en marcha al empezar: $(tr '\n' ' ' < "$ESTADO/contenedores")"
# Docker avisa de cada contenedor que arranca, aunque dure un segundo
EVENTOS=""
trap '[ -n "$EVENTOS" ] && kill "$EVENTOS" 2>/dev/null' EXIT
trap 'exit 0' TERM INT
escuchar_docker() {
    [ -n "$EVENTOS" ] && kill -0 "$EVENTOS" 2>/dev/null && return
    docker events --filter type=container --filter event=start \
        --format '{{index .Actor.Attributes "name"}} (imagen {{index .Actor.Attributes "image"}})|{{index .Actor.Attributes "com.docker.compose.project"}}' \
        >> "$ESTADO/eventos" 2>/dev/null 9>&- &
    EVENTOS=$!
}
: > "$ESTADO/eventos"; ev_leidos=0
revisar_contenedores() {
    local total
    escuchar_docker
    total=$(wc -l < "$ESTADO/eventos")
    (( total > ev_leidos )) || return
    sed -n "$((ev_leidos + 1)),${total}p" "$ESTADO/eventos" | grep -vE '\|sad-ex2(a|b|-vigia)$' | cut -d'|' -f1 |
        while read -r c; do apunta "⚠️  Se ha arrancado otro contenedor: $c"; done
    ev_leidos=$total
}
escuchar_docker

# ---------- memorias USB y discos ----------
discos() { findmnt -rn -o TARGET 2>/dev/null | grep -E '^(/media|/run/media|/mnt)/' | sort; }
discos > "$ESTADO/discos.nuevo"
[ -f "$ESTADO/discos" ] || cp "$ESTADO/discos.nuevo" "$ESTADO/discos"
revisar_discos() {
    discos > "$ESTADO/discos.nuevo"
    comm -13 "$ESTADO/discos" "$ESTADO/discos.nuevo" | while read -r d; do apunta "⚠️  Memoria USB o disco conectado: $d"; done
    cmp -s "$ESTADO/discos" "$ESTADO/discos.nuevo" || docker rm -f "$VIGIA" >/dev/null 2>&1   # el vigilante arranca otra vez y mira también el disco
    mv "$ESTADO/discos.nuevo" "$ESTADO/discos"
}
[ -s "$ESTADO/discos" ] && apunta "Discos externos ya conectados al empezar: $(tr '\n' ' ' < "$ESTADO/discos")"

if hay_red; then red=1; apunta "Internet: activado"; else red=0; apunta "Internet: desactivado"; fi
copias; ultima_copia=$(date +%s); ultima_red=$(date +%s); ultima_vigia=0

inicio=$(date +%s)
revisar_kit
while [ -d "$KIT/firewall" ] && (( $(date +%s) - inicio < 5 * 3600 )); do
    date +%s > "$ESTADO/latido"

    for f in $FICHEROS; do
        [ -f "$f" ] || continue
        p=$(plano "$f")
        [ -f "$ESTADO/$p" ] || { cp "$f" "$ESTADO/$p"; continue; }
        cmp -s "$f" "$ESTADO/$p" && continue
        nuevos=$(diff "$ESTADO/$p" "$f" | grep '^>' | cut -c3- | wc -c)   # lo añadido, aunque se borre otra cosa
        if (( nuevos >= UMBRAL )); then
            lineas=$(diff "$ESTADO/$p" "$f" | grep -c '^>')
            prueba="pegados/$(date +%H%M%S)-$p.diff"
            diff -u "$ESTADO/$p" "$f" > "$REG/$prueba"
            apunta "⚠️  Texto de golpe en $f: +$nuevos caracteres (+$lineas líneas) en ${INTERVALO} s → .registro/$prueba"
        fi
        cp "$f" "$ESTADO/$p"
    done

    ahora=$(date +%s)
    if (( ahora - ultima_copia >= CADA_COPIA )); then copias; ultima_copia=$ahora; fi
    revisar_aperturas
    if (( ahora - ultima_vigia >= 10 )); then vigilar_vigia; revisar_discos; revisar_contenedores; revisar_kit; revisar_programas; ultima_vigia=$ahora; fi
    if (( ahora - ultima_red >= CADA_RED )); then
        if hay_red; then ahora_red=1; else ahora_red=0; fi
        if (( ahora_red != red )); then
            (( ahora_red )) && apunta "⚠️  Internet: ACTIVADO" || apunta "Internet: desactivado"
        fi
        red=$ahora_red; ultima_red=$ahora
    fi
    sleep "$INTERVALO"
done
revisar_aperturas
docker rm -f "$VIGIA" >/dev/null 2>&1
