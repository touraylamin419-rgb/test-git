#!/usr/bin/env bash
#
# lab.sh — Examen Parcial 2 de SAD · Modelo B · Talleres Marea
#
# No necesitas saber Docker: todo lo que hace falta está aquí.
#   ./lab.sh ayuda        -> lista de órdenes
#
set -uo pipefail
cd "$(dirname "$0")"

MODELO=b
MAQUINAS="firewall citas recepcion facturas cliente encargado mantenimiento"
WEB=citas; REMOTO=encargado
HOME_NET="[198.18.10.254,10.50.20.0/24,10.50.10.0/24]"
c() { echo "sad-ex2$MODELO-$1"; }

# ---------- colores ----------
if [ -t 1 ]; then
    R=$'\e[1;31m'; V=$'\e[1;32m'; A=$'\e[1;33m'; Z=$'\e[1;34m'; N=$'\e[1m'; X=$'\e[0m'
else
    R=""; V=""; A=""; Z=""; N=""; X=""
fi
info()  { echo "${Z}▶${X} $*"; }
bien()  { echo "${V}✔${X} $*"; }
aviso() { echo "${A}!${X} $*"; }
error() { echo "${R}✘ $*${X}" >&2; }

necesita_docker() {
    if ! command -v docker >/dev/null 2>&1; then error "Docker no está instalado en este equipo."; exit 1; fi
    if ! docker info >/dev/null 2>&1; then
        error "Docker está instalado pero no puedo usarlo."
        echo "  - ¿Está arrancado?           sudo systemctl start docker"
        echo "  - ¿Tu usuario está en el grupo docker?  sudo usermod -aG docker \$USER  (y cierra sesión)"
        exit 1
    fi
}
corriendo() { [ "$(docker inspect -f '{{.State.Running}}' "$(c "$1")" 2>/dev/null)" = "true" ]; }
necesita_lab() {
    necesita_docker
    for m in $MAQUINAS; do
        corriendo "$m" || { error "El laboratorio no está arrancado (falta «$m»)."; echo "  Arráncalo con:  ./lab.sh arrancar"; exit 1; }
    done
}
en() { local m=$1; shift; docker exec "$(c "$m")" "$@"; }

REDES_EXAMEN="198.18.10.0/24 10.50.20.0/24 10.50.10.0/24"
. ./redes.sh     # que no choque con los otros laboratorios de Docker

ayuda() {
    cat <<EOF
${N}Examen Parcial 2 de SAD · Modelo B · Talleres Marea${X}

  la calle 198.18.10.0/24      DMZ 10.50.20.0/24     LAN 10.50.10.0/24
  cliente .50 · encargado .70   citas .10             recepcion .5 · facturas .30
             \\_________ firewall .254 (wan · dmz · lan) + VPN wg0 10.88.0.1 _________/

${N}Arrancar y parar${X}
  ./lab.sh arrancar        arranca las 7 máquinas
  ./lab.sh parar           las apaga (tus ficheros se quedan en esta carpeta)
  ./lab.sh reiniciar       las apaga y las vuelve a arrancar desde cero (si algo se ha liado)
  ./lab.sh estado          qué máquinas están en marcha

${N}Entrar en una máquina${X} (sales con exit)
  ./lab.sh firewall · citas · recepcion · facturas · cliente · encargado · mantenimiento

${N}Tareas 1, 2 y 3 · cortafuegos${X}  (firewall/nftables.conf)
  ./lab.sh aplicar         comprueba la sintaxis y carga el cortafuegos
  ./lab.sh ver             enseña las reglas cargadas, con sus contadores
  ./lab.sh vaciar          quita todas las reglas (vuelve a dejar pasar todo)

${N}Tarea 4 · VPN${X}  (remoto/wireguard/wg0.conf y firewall/wireguard/wg0.conf; los datos, en los DATOS.txt)
  ./lab.sh vpn             levanta el túnel en el cortafuegos y en casa del encargado y enseña «wg show»

${N}Tarea 5 · Suricata y SSH${X}  (ids/local.rules y ssh/bastionado.conf)
  ./lab.sh reglas          comprueba SOLO la sintaxis de ids/local.rules
  ./lab.sh ssh             aplica ssh/bastionado.conf en la web de citas y enseña cómo queda

${N}Cómo lo pruebas tú${X} (no hay comprobador: pruébalo desde las máquinas)
  ./lab.sh recepcion       y dentro:  ping -c 1 10.50.10.254
                                      nc -zv -w 3 10.50.20.10 22
                                      ssh taller@10.50.20.10     (recepcion tiene la llave de taller)
  ./lab.sh cliente         y dentro:  curl http://198.18.10.254     curl --max-time 3 http://198.18.10.254:8443
  ./lab.sh encargado       y dentro:  curl http://10.50.10.30:8443   (con el túnel levantado)
  ./lab.sh mantenimiento   y dentro:  nc -zv -w 3 10.50.20.10 22   (con el túnel levantado)
  ./lab.sh citas           y dentro:  curl --max-time 3 http://198.18.10.50:80
  curl --max-time 3: si tarda y se rinde, el cortafuegos lo tira. «Connection refused»: pasa, pero no hay nadie.

${N}Al acabar${X}
  ./lab.sh entregar "Apellidos Nombre"   crea el .tar.gz con tus 5 ficheros para subirlo

${A}El examen lleva un registro${X}: apunta si hay internet, qué ficheros abres fuera del kit o metes en él,
qué programas y contenedores arrancas y si conectas una memoria USB, y guarda copias de tus ficheros. Solo puedes abrir los ficheros del kit.
No lo borres ni lo pares: va dentro de la entrega.
EOF
}

# El registro del examen (registro.sh) va siempre en marcha en segundo plano; si ya lo está, no hace nada
registro_en_marcha() {
    [ -f ./registro.sh ] && setsid -f bash ./registro.sh >/dev/null 2>&1 < /dev/null
}

arrancar() {
    necesita_docker
    parar_otros
    liberar_redes || exit 1
    info "Arrancando el laboratorio…"
    local log; log=$(docker compose up -d 2>&1)
    if [ $? -ne 0 ]; then
        if grep -q "overlaps" <<<"$log"; then
            error "Otro laboratorio de Docker usa las mismas redes (198.18.10.0/24, 10.50.x.0/24)."
            echo "  Páralo con  docker compose down  en su carpeta (o ./lab.sh reiniciar en ese kit) y vuelve a probar."
            echo "  Para ver cuál es:  docker network ls"
        else
            error "No se pudo arrancar. Esto es lo que dice Docker:"; echo "$log" | tail -5
        fi
        exit 1
    fi
    sleep 2
    for m in $MAQUINAS; do corriendo "$m" && bien "$m en marcha" || error "$m no arrancó: docker logs $(c "$m")"; done
    echo; echo "Ahora: ${N}./lab.sh ayuda${X} para ver qué hacer."
}

aplicar() {
    necesita_lab
    info "Comprobando la sintaxis de firewall/nftables.conf…"
    if ! en firewall nft -c -f /etc/nftables.conf; then
        error "Hay un error en nftables.conf (arriba te dice la línea). No he cargado nada: sigue el cortafuegos de antes."
        exit 1
    fi
    en firewall nft -f /etc/nftables.conf && bien "Cortafuegos cargado. Míralo con ./lab.sh ver"
}

vpn() {
    necesita_lab
    for m in firewall "$REMOTO" mantenimiento; do
        en "$m" bash -c 'wg-quick down wg0 >/dev/null 2>&1; wg-quick up wg0' >/dev/null 2>&1 \
            && bien "túnel levantado en $m" || { error "wg-quick no pudo levantar wg0 en $m:"; en "$m" wg-quick up wg0; }
    done
    en "$REMOTO" ping -c 1 -W 2 10.88.0.1 >/dev/null 2>&1   # provoca el primer saludo
    echo; info "wg show en el cortafuegos:"; en firewall wg show
    echo; info "wg show en casa del $REMOTO:"; en "$REMOTO" wg show
    en mantenimiento ping -c 1 -W 2 10.88.0.1 >/dev/null 2>&1
    echo; info "wg show en mantenimiento:"; en mantenimiento wg show
}

reglas() {
    necesita_lab
    info "Comprobando la sintaxis de ids/local.rules…"
    local salida
    if salida=$(en firewall suricata -T -c /etc/suricata/suricata.yaml -S /ids/local.rules -l /tmp -k none \
                 --set "vars.address-groups.HOME_NET=$HOME_NET" 2>&1); then
        bien "Sintaxis correcta"
    else
        error "La sintaxis tiene errores:"; grep "^E:" <<<"$salida" | sed 's/^/  /' | head -10
        exit 1
    fi
}

ssh_aplicar() {
    necesita_lab
    info "Comprobando ssh/bastionado.conf…"
    en "$WEB" sshd -t || { error "Hay un error en ssh/bastionado.conf (arriba te dice cuál). No he aplicado nada."; exit 1; }
    if en "$WEB" test -s /run/sshd.pid; then en "$WEB" sh -c 'kill -HUP $(cat /run/sshd.pid)'; else en "$WEB" /usr/sbin/sshd; fi
    bien "SSH de la web ($WEB) aplicado. Así queda:"
    en "$WEB" sh -c "sshd -T | grep -Ei 'permitrootlogin|passwordauthentication|maxauthtries|allowusers'"
}

entregar() {
    local nombre=${1:-}
    [ -n "$nombre" ] || { error "Pon tu nombre:  ./lab.sh entregar \"Apellidos Nombre\""; exit 1; }
    necesita_docker
    docker image inspect sad-ex2:1 >/dev/null 2>&1 || { error "Falta la imagen del examen: ./lab.sh arrancar"; exit 1; }
    local red="no" r=.registro/registro.txt
    timeout 3 bash -c '</dev/tcp/1.1.1.1/443' 2>/dev/null && red="SÍ (¡debería estar desactivada!)"
    {
        echo "Modelo:        ${MODELO^^}"
        echo "Alumno/a:      $nombre"
        echo "Empaquetado:   $(date '+%d/%m/%Y %H:%M:%S')"
        echo "Internet:      $red"
        echo "Equipo:        $(hostname)"
        echo
        echo "Registro (.registro/registro.txt):"
        if [ -f $r ]; then
            echo "  Internet activado:           $(grep -c 'Internet: ACTIVADO' $r) veces (al empezar: $(grep -m1 -oE 'Internet: (activado|desactivado)' $r | cut -d" " -f2))"
            echo "  Texto de golpe (pegado):     $(grep -c 'Texto de golpe' $r) veces"
            echo "  Registro parado y reanudado: $(grep -c 'Registro reanudado' $r) veces"
            echo "  Abiertos fuera del examen:   $(cat .registro/fuera-del-examen.txt 2>/dev/null | wc -l) ficheros"
            echo "  Memorias USB o discos:       $(grep -c 'Memoria USB' $r) veces"
            echo "  Otros contenedores arrancados: $(grep -c 'Se ha arrancado otro contenedor' $r) veces"
            echo "  Ficheros que no venían en el kit: $(grep -c 'no venía en el kit' $r)"
            echo "  Vigilante de ficheros:       $(grep -q 'Vigilante de ficheros en marcha' $r && echo 'en marcha' || echo '⚠️ NO ARRANCÓ')$(grep -q 'Vigilante de ficheros parado' $r && echo ' · se paró y se volvió a arrancar')"
            echo "  Copias de los ficheros:      $(ls .registro/copias 2>/dev/null | wc -l)"
        else
            echo "  ⚠️  NO HAY REGISTRO"
        fi
    } > entrega.txt
    local f
    f=$(docker run --rm --label com.docker.compose.project=sad-ex2-vigia -v "$PWD":/kit -w /kit -e LC_ALL=C.UTF-8 -e NOMBRE="$nombre" -e MODELO=$MODELO sad-ex2:1 sh -c '
        n=$(printf "%s" "$NOMBRE" | iconv -f utf-8 -t ascii//TRANSLIT | tr "A-Z" "a-z" | tr -cs "a-z0-9" "-" | sed "s/^-//; s/-$//")
        f="entrega-ex2-$MODELO-$n.tar.gz"
        tar czf "$f" firewall/nftables.conf firewall/wireguard/wg0.conf remoto/wireguard/wg0.conf ids/local.rules ssh/bastionado.conf \
            entrega.txt lab.sh redes.sh $(ls -d registro.sh .registro 2>/dev/null)
        [ $? -le 1 ] || exit 1      # 1 = el registro ha escrito mientras se empaquetaba: la entrega vale
        chown "$(stat -c %u:%g .)" "$f" && echo "$f"') || { error "No he podido crear la entrega."; exit 1; }
    # Código de entrega: huella del .tar.gz. Lo apuntan en la hoja; si lo subido no da el mismo código, no es lo de clase.
    local codigo; codigo=$(sha256sum "$f" | cut -c1-6 | tr 'a-f' 'A-F')
    [ -d .registro ] && bash ./registro.sh --apunta "Entrega $f · código $codigo"
    bien "Entrega creada: ${N}$f${X}"
    echo
    echo "  ╔══════════════════════════════════╗"
    echo "  ║   CÓDIGO DE ENTREGA:   $codigo    ║"
    echo "  ╚══════════════════════════════════╝"
    echo
    echo "  1. Apunta el código en tu hoja, junto a tu nombre."
    echo "  2. Avisa al profesor: él vuelve a dar internet."
    echo "  3. Sube ESTE fichero a la tarea «Parcial 2 · parte práctica» (sección «Examen» de Moodle)."
    echo "  4. No cambies nada más ni vuelvas a entregar: si tienes que repetir, avisa al profesor (cambia el código)."
}

case "${1:-ayuda}" in ayuda|-h|--help) ;; *) registro_en_marcha ;; esac

case "${1:-ayuda}" in
    arrancar) arrancar ;;
    parar) necesita_docker; docker compose stop >/dev/null 2>&1 && bien "Laboratorio parado" ;;
    reiniciar) necesita_docker; docker compose down >/dev/null 2>&1; arrancar ;;
    estado) necesita_docker; for m in $MAQUINAS; do corriendo "$m" && bien "$m" || aviso "$m parada"; done ;;
    firewall|citas|recepcion|facturas|cliente|encargado|mantenimiento) necesita_lab; docker exec -it "$(c "$1")" bash ;;
    aplicar) aplicar ;;
    ver) necesita_lab; en firewall nft -a list ruleset ;;
    vaciar) necesita_lab; en firewall nft flush ruleset && aviso "Cortafuegos vacío: ahora pasa todo" ;;
    vpn) vpn ;;
    reglas) reglas ;;
    ssh) ssh_aplicar ;;
    entregar) entregar "${2:-}" ;;
    ayuda|-h|--help) ayuda ;;
    *) error "No conozco la orden «$1»."; ayuda; exit 1 ;;
esac
