# redes.sh — que el examen no choque con los otros laboratorios de Docker del ordenador.
# Lo cargan lab.sh y preparar.sh, después de definir REDES_EXAMEN (las subredes del examen) y los colores.

ip_a_numero() { local IFS=.; set -- $1; echo $(( ($1 << 24) + ($2 << 16) + ($3 << 8) + $4 )); }

se_solapan() {   # dos subredes (10.40.10.0/24 y 10.40.0.0/16) comparten alguna dirección
    local a=${1%/*} m=${1#*/} b=${2%/*} n=${2#*/}
    local p=$(( m < n ? m : n ))
    local mascara=$(( p == 0 ? 0 : (0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF ))
    (( ($(ip_a_numero "$a") & mascara) == ($(ip_a_numero "$b") & mascara) ))
}

# Redes de Docker (que no sean del examen) que usan direcciones del examen: «red|laboratorio|subred»
redes_que_chocan() {
    local nombre proyecto subredes s r
    docker network ls -q | xargs -r docker network inspect \
        -f '{{.Name}}|{{index .Labels "com.docker.compose.project"}}|{{range .IPAM.Config}}{{.Subnet}} {{end}}' 2>/dev/null |
    while IFS='|' read -r nombre proyecto subredes; do
        case "$proyecto" in sad-ex2a|sad-ex2b) continue ;; esac
        for s in $subredes; do
            [[ $s == *:* ]] && continue                        # IPv6
            for r in $REDES_EXAMEN; do
                if se_solapan "$s" "$r"; then echo "$nombre|$proyecto|$s"; continue 3; fi
            done
        done
    done
}

# Si hay choques, los enseña y, si el alumno dice que sí, quita esos laboratorios (contenedores y redes).
# Sus ficheros y sus volúmenes no se tocan: cada laboratorio se vuelve a crear con su lab.sh.
liberar_redes() {
    local choques nombre proyecto s r
    choques=$(redes_que_chocan)
    [ -z "$choques" ] && return 0
    aviso "Estas redes de Docker usan las mismas direcciones que el examen:"
    while IFS='|' read -r nombre proyecto s; do
        echo "    $nombre ($s)${proyecto:+ · laboratorio «$proyecto»}"
    done <<<"$choques"
    echo "  Para hacer el examen hay que quitarlas: se quitan los contenedores y las redes de esos laboratorios."
    echo "  ${N}Tus ficheros y tus volúmenes NO se tocan${X}: después, cada uno se vuelve a crear con su ./lab.sh arrancar."
    read -r -p "  ¿Las quito? [s/N] " r
    [[ $r =~ ^[sS] ]] || { error "Sin quitarlas, el examen no puede arrancar. Avisa al profesor."; return 1; }
    while IFS='|' read -r nombre proyecto s; do
        if [ -n "$proyecto" ]; then
            docker compose -p "$proyecto" down >/dev/null 2>&1
        else
            docker network inspect -f '{{range .Containers}}{{.Name}} {{end}}' "$nombre" 2>/dev/null | xargs -r docker rm -f >/dev/null 2>&1
        fi
        docker network rm "$nombre" >/dev/null 2>&1
    done <<<"$choques"
    if [ -n "$(redes_que_chocan)" ]; then error "No he podido quitarlas todas. Avisa al profesor."; return 1; fi
    bien "Redes libres"
}

# Durante el examen solo puede estar en marcha su laboratorio: se paran TODOS los demás contenedores (no se borra nada)
parar_otros() {
    local otros
    otros=$(docker ps --format '{{.Names}}|{{.Label "com.docker.compose.project"}}' | grep -vE '\|sad-ex2(a|b|-vigia)$')
    [ -z "$otros" ] && return 0
    aviso "Paro tus otros $(wc -l <<<"$otros") contenedores de Docker: durante el examen solo va el suyo (no se borra nada)."
    cut -d'|' -f1 <<<"$otros" | xargs -r docker stop >/dev/null
}
