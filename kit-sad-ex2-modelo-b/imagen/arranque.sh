#!/bin/bash
# Arranque de cada máquina según su ROL: firewall, web, servicio o remoto. Los datos (redes, nombres, puertos)
# vienen de compose.yaml, así la misma imagen vale para los dos modelos.
#   firewall  CALLE, DMZ y LAN: el principio de cada red (198.19.40, 10.40.20…)
#   web       NOMBRE, PUERTA (su router), USUARIO (el que entra con llave) y CLAVE_ROOT
#   servicio  NOMBRE, PUERTOS, PUERTA (si no tiene, es de la calle) y LLAVE=1 si es el PC del administrador
#   remoto    nada: la casa, cliente de la VPN
set -u
ROL=${ROL:-?}

# Prompt de color con el nombre de la máquina, para no confundirse de terminal
case "$ROL" in
  firewall) C=31 ;; web) C=33 ;; remoto) C=36 ;; servicio) [ -n "${PUERTA:-}" ] && C=34 || C=35 ;; *) C=37 ;;
esac
grep -q "PS1=" /root/.bashrc || echo "PS1='\[\e[1;${C}m\]$(hostname)\[\e[0m\]:\w# '" >> /root/.bashrc

# Cada puerto contesta quién es y desde qué IP le llega la petición (curl http://IP:PUERTO)
pagina() {
  local nombre=$1; shift
  { echo "server {"; for p in "$@"; do echo "  listen $p;"; done
    printf '  location / { default_type text/plain; return 200 "%s (puerto $server_port) · te llega una peticion desde $remote_addr\\n"; }\n}\n' "$nombre"
  } > /etc/nginx/sites-enabled/lab
  nginx
}

# Lo que se edita vive en /lab (tu carpeta firewall/ o remoto/): /etc/nftables.conf y /etc/wireguard apuntan ahí
if [ -d /lab ]; then
  [ -f /lab/nftables.conf ] && ln -sf /lab/nftables.conf /etc/nftables.conf
  mkdir -p /lab/wireguard && rm -rf /etc/wireguard && ln -s /lab/wireguard /etc/wireguard
  # Lo que se crea aquí dentro es de root y desde tu ordenador no podrías editarlo: cada 2 s pasa a ser tuyo
  ( while sleep 2; do find /lab ! -user "$(stat -c %u /lab)" -exec chown -h "$(stat -c %u:%g /lab)" {} + 2>/dev/null; done ) &
fi

case "$ROL" in
  firewall)
    # Las interfaces se llaman por la red a la que van: wan, dmz y lan (Docker las crea como eth0, eth1…)
    for i in $(ls /sys/class/net | grep -v -e '^lo$' -e '^wg'); do
      ip=$(ip -4 -o addr show "$i" | awk '{print $4}')
      case "$ip" in "$CALLE".*) n=wan ;; "$DMZ".*) n=dmz ;; "$LAN".*) n=lan ;; *) continue ;; esac
      ip link set "$i" down && ip link set "$i" name "$n" && ip link set "$n" up
    done
    ip route replace default via "$CALLE.1" dev wan 2>/dev/null
    nft -f /etc/nftables.conf 2>/dev/null || echo "nftables.conf tiene errores: corrígelo y ./lab.sh aplicar"
    [ -s /etc/wireguard/wg0.conf ] && wg-quick up wg0 >/dev/null 2>&1
    ;;
  web)
    ip route replace default via "$PUERTA"
    pagina "$NOMBRE" 80 443
    # Un servidor «recién instalado y descuidado»: root entra con contraseña
    if [ ! -e /etc/lab/sembrado ]; then
      echo "root:$CLAVE_ROOT" | chpasswd
      useradd -m -s /bin/bash "$USUARIO" && echo "$USUARIO:$CLAVE_ROOT" | chpasswd
      mkdir -p "/home/$USUARIO/.ssh" && cp /etc/lab/llave.pub "/home/$USUARIO/.ssh/authorized_keys"
      chown -R "$USUARIO:$USUARIO" "/home/$USUARIO/.ssh" && chmod 700 "/home/$USUARIO/.ssh" && chmod 600 "/home/$USUARIO/.ssh/authorized_keys"
      printf '\n# Lo que dejó el instalador\nPermitRootLogin yes\nPasswordAuthentication yes\nMaxAuthTries 6\n' >> /etc/ssh/sshd_config
      touch /etc/lab/sembrado
    fi
    mkdir -p /run/sshd && ssh-keygen -A >/dev/null 2>&1
    /usr/sbin/sshd || echo "La configuración de SSH tiene errores: ./lab.sh ssh"
    ;;
  servicio)
    [ -n "${PUERTA:-}" ] && ip route replace default via "$PUERTA"
    pagina "$NOMBRE" $PUERTOS
    if [ "${LLAVE:-}" = 1 ]; then
      mkdir -p /root/.ssh && cp /etc/lab/llave /root/.ssh/id_ed25519 && chmod 600 /root/.ssh/id_ed25519
      printf 'Host *\n  StrictHostKeyChecking no\n  UserKnownHostsFile /dev/null\n  LogLevel ERROR\n' > /root/.ssh/config
    fi
    ;;
  remoto) [ -s /etc/wireguard/wg0.conf ] && wg-quick up wg0 >/dev/null 2>&1 ;;
esac
echo "$(hostname) listo"
exec sleep infinity
