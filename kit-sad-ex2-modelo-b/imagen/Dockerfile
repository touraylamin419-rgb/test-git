# Examen Parcial 2 de SAD · imagen común a los dos modelos (sad-ex2:1)
# Una sola imagen para todas las máquinas: cada una hace su papel según ROL (ver arranque.sh).
FROM debian:trixie-slim
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      nftables iproute2 iputils-ping wireguard-tools tcpdump curl netcat-openbsd nginx-light procps less nano vim-tiny inotify-tools \
      openssh-server openssh-client suricata \
    && rm -rf /var/lib/apt/lists/* && rm -f /etc/nginx/sites-enabled/default
# La llave del usuario que administra la web: la privada va al PC de la LAN y la pública a la web
RUN mkdir -p /etc/lab && ssh-keygen -q -t ed25519 -N "" -C admin@lab -f /etc/lab/llave
COPY arranque.sh /usr/local/bin/arranque.sh
COPY sysctl /usr/local/sbin/sysctl
RUN chmod +x /usr/local/bin/arranque.sh /usr/local/sbin/sysctl
CMD ["/usr/local/bin/arranque.sh"]


