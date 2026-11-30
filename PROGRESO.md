# Por dónde voy (actualizado 2026-11-30)

Trabajo en curso; cuando esté terminado pasa al README.

## 1. HAProxy con un Apache y un Nginx — HECHO (en el README)

Antes el segundo backend era un segundo VirtualHost del mismo Apache. Ahora:
Apache en `127.0.0.1:8081` y **Nginx** en `127.0.0.1:8082` (mismo docroot
`/var/www/servidor2`, SSI con `ssi on` + `set $SERVIDOR`).

Hecho en el servidor:

- [x] Paso 1: estado inicial (captura `antes_puertos`).
- [x] Paso 2: Apache sin el 8082 (`haproxy/ports.conf`, `haproxy/servidores.conf`).
      Copias previas en `/root/ports.conf.antes-nginx` y `/root/servidores.conf.antes-nginx`.
- [x] Paso 3: Nginx instalado sin arrancar (`/usr/sbin/policy-rc.d` con
      `exit 101`, instalar, borrarlo) y `sites-enabled/default` quitado.
- [x] Paso 4: sitio `nginx/servidor2` activado; `nginx -t` OK; `ss` muestra
      haproxy 80/443, apache2 8081, nginx 8082; `curl` al 8082 da
      `Nginx (puerto 8082)`. Nginx no enseña versión (`server_tokens off` de Debian).
- [x] Paso 5 (2026-11-30): en `haproxy.cfg` backend `apaches` → `web`, servidores
      `apache` (8081) y `nginx` (8082). Copia previa en `/root/haproxy.cfg.antes-nginx`.
      `haproxy -c` OK + reload; alternancia comprobada (`x-servidor: apache` /
      `nginx`, `server: Apache/2.4.71 (Debian)` / `nginx`). Repo actualizado.
- [x] Paso 6: capturas `haproxy_apache_nginx`, `estadisticas_apache_nginx`
      (opcional `web_nginx`) → `capturas/` y apartado "Apache + Nginx" en el README.

Capturas en `capturas/` (originales en `~/Imágenes/.../haproxy/cambioNginx/` y la carpeta de arriba).

Idea siguiente (RA3 T5): parar Apache de verdad y ver que Nginx sigue atendiendo.

## 2. Bloqueo por países — HECHO 2026-11-30 (README §6)

Como el post del profesor: `ipset` (`blocked_countries`, listas de
ipdeny.com: CN, RU, KP, IR, SY, VN, KZ, AF, TR) + regla `iptables` DROP en
INPUT. Hacerlo en su versión más sencilla, a mano. Probar con check-host.net
y con los contadores de `iptables -L INPUT -v -n`.

Hecho: ipset `blocked_countries` (27 003 rangos), regla DROP en INPUT,
check-host (bloqueados con timeout), contadores. Capturas en `capturas/iptables/`.
Persistencia hecha (`iptables-persistent` + `ipset-persistent`). Comprobar tras el próximo arranque del lab:
`sudo ipset list blocked_countries | head -8` y `sudo iptables -L INPUT -v -n`.

## 3. Compañero — EN PAUSA (decisión de Donis, 30-nov)

Balancear HAProxy entre mi instancia y la de un compañero (cada uno reparte
entre los dos).

## Próximo día (plan del 30-nov)

**Al arrancar el lab:**
1. Comprobar la IP pública en EC2 (debería seguir siendo `34.207.154.160`).
2. Comprobar que el bloqueo por países se ha cargado solo tras el reinicio:
   `sudo ipset list blocked_countries | head -8` (27003) y
   `sudo iptables -L INPUT -v -n` (regla DROP). 📸 `persistencia_tras_reinicio`.

**Después, lo "saltado" del RA3 en AWS** (revisión del enunciado del 30-nov):
1. T2.2 Ocultar versión de Apache: `ServerTokens Prod` + `ServerSignature Off`,
   `curl -I` antes/después (Nginx ya la oculta).
2. T5.2 Health check a `/salud` en vez de `/index.html` (Apache y Nginx).
3. T5.3 Repetir parar Apache **esperando ~10 s** hasta DOWN: todo a Nginx +
   captura de estadísticas con Apache en rojo.
4. T5.4 Cookie `SRV` (`cookie SRV insert indirect nocache`) y demostrar que el
   cliente se queda en un backend. Relacionarlo con el carrito del RA2.
5. T5.1 `/legado/` en Nginx con `proxy_pass` a Apache + Host, X-Real-IP,
   X-Forwarded-For, X-Forwarded-Proto.
6. T5.5 `server-status` (Apache) y `stub_status` (Nginx) solo en local.
7. T6.1 Formato de log con `%D` (Apache) y `$request_time` /
   `$upstream_response_time` (Nginx).
8. T2.10/T4.7 HSTS y cabeceras (`X-Content-Type-Options`, `X-Frame-Options`)
   en HAProxy.

**Preguntar al profesor:** ¿vale AWS para T5/T6 o tiene que ser `asir.lan`?,
¿dónde está `incidencias.tar.gz`?, fecha de entrega.

El bloqueo por países no cuenta para T6.5 (pide fail2ban o `limit_req`).
Script para probarlo desde fuera: `./bloqueo/checkhost.sh` (desde el PC).
