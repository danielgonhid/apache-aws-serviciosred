# Apache en AWS con dominio y HTTPS (Let's Encrypt) + benchmark con ab y gnuplot

Práctica de **Servicios en Red** (2º ASIR): servidor web Apache en una instancia
EC2 de AWS, con un nombre de dominio dinámico y certificado HTTPS gratuito
obtenido con Certbot. Como ampliación, se mide su rendimiento con **ApacheBench
(`ab`)** y se grafican los resultados con **gnuplot**.

![Página servida por HTTPS en donis-asir.ddns.net](capturas/web.png)

## Infraestructura

| Pieza | Detalle |
|---|---|
| Servidor | AWS EC2 (AWS Academy Learner Lab, us-east-1), Debian, IP elástica |
| Web | Apache 2.4, VirtualHost propio para `donis-asir.ddns.net` |
| Proxy | HAProxy 3.0 delante de dos VirtualHosts de Apache (balanceo `roundrobin`, HTTPS en el proxy) |
| Dominio | No-IP (DNS dinámico gratuito), registro `A` hacia la IP elástica |
| Certificado | Let's Encrypt con `certbot --apache` (clave ECDSA, renovación automática) |
| Red | Grupo de seguridad con 80 y 443 abiertos; HTTP redirige a HTTPS (301) |

La página (`index.html`) detecta en el navegador si la conexión es HTTP o
HTTPS y lo muestra en vivo.

## Cómo encajan las piezas

```
Navegador ──DNS──▶ No-IP: donis-asir.ddns.net = 34.207.154.160
    │
    └──HTTPS (443)──▶ Grupo de seguridad AWS ──▶ EC2 Debian ──▶ HAProxy ──┬──▶ Apache 1 (:8081)
                                                                │       └──▶ Apache 2 (:8082)
                                                                └─ certificado de Let's Encrypt
                                                                   (obtenido y renovado por Certbot)
```

Las secciones 1–4 son el montaje inicial (Apache sirviendo directamente en
80/443); la 5 añade HAProxy delante y cambia lo necesario.

Cada paso depende del anterior: sin IP fija el dominio se queda apuntando a
una IP vieja, y sin dominio no hay certificado (Let's Encrypt no emite
certificados para direcciones IP sueltas, solo para nombres de dominio).

## 1. Instancia EC2

- Instancia Debian lanzada desde el AWS Academy Learner Lab (región
  `us-east-1`), acceso por SSH con el usuario `admin` y un par de claves `.pem`.
- **Grupo de seguridad** (el cortafuegos de AWS): reglas de entrada para
  **22** (SSH), **80** (HTTP) y **443** (HTTPS) desde `0.0.0.0/0`. El 80 hace
  falta aunque la web vaya por HTTPS: Let's Encrypt valida el dominio por ahí
  y además sirve para redirigir a quien entre por `http://`.
- **IP elástica** (EC2 → *Elastic IPs* → *Allocate* → *Associate*): una IP
  pública fija. Sin ella, AWS asigna una IP distinta cada vez que se para y
  arranca la instancia (el laboratorio se apaga solo al acabar la sesión), y
  habría que cambiar el DNS cada vez.

## 2. Dominio con No-IP

[No-IP](https://www.noip.com/) es un servicio de **DNS dinámico**: da gratis un
subdominio de sus dominios (`ddns.net`, `hopto.org`…) y permite apuntarlo a
cualquier IP. Pensado para conexiones domésticas cuya IP cambia, sirve
igualmente para un servidor en la nube.

Pasos:

1. Crear una cuenta gratuita en No-IP.
2. *Dynamic DNS* → *No-IP Hostnames* → *Create Hostname*.
3. Hostname `donis-asir`, dominio `ddns.net`, tipo de registro **A**
   (nombre → dirección IPv4) y como IP la IP elástica de la instancia.

![Registro A en No-IP: donis-asir.ddns.net apunta a 34.207.154.160](capturas/noip.png)

Comprobación desde cualquier equipo (puede tardar unos minutos en propagarse):

```bash
dig +short donis-asir.ddns.net     # o: nslookup donis-asir.ddns.net
# 34.207.154.160
```

> La cuenta gratuita de No-IP envía un correo cada 30 días para confirmar que
> el hostname sigue en uso; si no se confirma, lo elimina.

## 3. Apache y VirtualHost

```bash
sudo apt update && sudo apt install apache2
```

En lugar de usar el sitio por defecto se crea un **VirtualHost** propio para
el dominio en `/etc/apache2/sites-available/donis-asir.ddns.net.conf`:

```apache
<VirtualHost *:80>
    ServerName donis-asir.ddns.net
    DocumentRoot /var/www/html
</VirtualHost>
```

(Sin `ErrorLog`/`CustomLog` propios: se usan los generales de Apache,
`/var/log/apache2/error.log` y `access.log`.)

El `ServerName` es importante: es lo que Certbot busca después para saber qué
VirtualHost tiene que convertir a HTTPS.

```bash
sudo a2ensite donis-asir.ddns.net.conf
sudo apache2ctl configtest          # "Syntax OK"
sudo systemctl reload apache2
```

La página ([`index.html`](index.html)) se sube con `scp` y se copia a
`/var/www/html/`.

## 4. HTTPS con Certbot y Let's Encrypt

**Let's Encrypt** es una autoridad de certificación gratuita y automatizada,
reconocida por todos los navegadores. **Certbot** es su cliente oficial: pide
el certificado, demuestra que controlamos el dominio y configura el servidor
web.

```bash
sudo apt install certbot python3-certbot-apache
sudo certbot --apache -d donis-asir.ddns.net
```

### Qué pasa al ejecutar `certbot --apache`

1. **Validación del dominio (reto HTTP-01 del protocolo ACME).** Let's Encrypt
   le da a Certbot un *token*; Certbot lo publica temporalmente en
   `http://donis-asir.ddns.net/.well-known/acme-challenge/<token>` y los
   servidores de Let's Encrypt lo descargan desde Internet. Si lo encuentran,
   queda demostrado que quien pide el certificado controla el servidor al que
   apunta el dominio. Por eso, antes de lanzar Certbot, **el DNS tiene que
   resolver a la IP correcta y el puerto 80 tiene que estar abierto**.
2. **Emisión del certificado.** Se guarda en `/etc/letsencrypt/live/donis-asir.ddns.net/`:
   - `fullchain.pem`: certificado del dominio + certificado intermedio de Let's Encrypt.
   - `privkey.pem`: clave privada (**ECDSA**, la que usa Certbot por defecto).
3. **Configuración de Apache.** El plugin `--apache`:
   - Activa `mod_ssl` y crea `donis-asir.ddns.net-le-ssl.conf`, una copia del
     VirtualHost en el puerto **443** con el certificado:

     ```apache
     <IfModule mod_ssl.c>
     <VirtualHost *:443>
         ServerName donis-asir.ddns.net
         DocumentRoot /var/www/html

     SSLCertificateFile /etc/letsencrypt/live/donis-asir.ddns.net/fullchain.pem
     SSLCertificateKeyFile /etc/letsencrypt/live/donis-asir.ddns.net/privkey.pem
     Include /etc/letsencrypt/options-ssl-apache.conf
     </VirtualHost>
     </IfModule>
     ```

     `options-ssl-apache.conf` lo mantiene Certbot y fija protocolos y
     cifrados seguros (sin SSLv3, TLS 1.0 ni 1.1).
   - Añade al VirtualHost del puerto 80 una **redirección permanente (301)** a
     HTTPS, que queda así:

     ```apache
     <VirtualHost *:80>
         ServerName donis-asir.ddns.net
         DocumentRoot /var/www/html
     RewriteEngine on
     RewriteCond %{SERVER_NAME} =donis-asir.ddns.net
     RewriteRule ^ https://%{SERVER_NAME}%{REQUEST_URI} [END,NE,R=permanent]
     </VirtualHost>
     ```

### Renovación automática

Los certificados de Let's Encrypt **duran 90 días** (a propósito: obliga a
automatizar la renovación). El paquete de Debian instala un temporizador de
systemd, `certbot.timer`, que ejecuta `certbot renew` dos veces al día; solo
renueva cuando quedan menos de 30 días, así que no hay que hacer nada a mano.

```bash
systemctl list-timers certbot.timer   # cuándo se ejecuta la próxima vez
```

### Comprobaciones

```bash
sudo certbot certificates
#   Certificate Name: donis-asir.ddns.net
#   Key Type: ECDSA
#   Domains: donis-asir.ddns.net
#   Expiry Date: 2027-02-16 ... (VALID: 89 days)

sudo certbot renew --dry-run          # simula la renovación contra el entorno de pruebas
#   Congratulations, all simulated renewals succeeded

curl -I http://donis-asir.ddns.net    # HTTP/1.1 301 Moved Permanently
                                      # Location: https://donis-asir.ddns.net/
curl -I https://donis-asir.ddns.net   # HTTP/1.1 200 OK
```

| `certbot certificates` | `certbot renew --dry-run` |
|---|---|
| ![](capturas/certbotCertificado.png) | ![](capturas/renovacionCertbot.png) |

El mismo certificado visto desde el navegador (emisor, dominio y validez):

![Certificado de Let's Encrypt para donis-asir.ddns.net, válido hasta el 16 de febrero de 2027](capturas/certificado.png)

> En la captura sale la **ruta** de la clave privada, no su contenido. La ruta
> es la misma en cualquier servidor con Certbot; el certificado en sí es
> público (se envía a cada visitante y aparece en los registros de
> Certificate Transparency, p. ej. [crt.sh](https://crt.sh/?q=donis-asir.ddns.net)).

En el navegador aparece el candado y, en los detalles del certificado, el
emisor es Let's Encrypt. La propia página muestra **"HTTPS (cifrada)"** (lo
detecta con JavaScript a partir de `location.protocol`).

## 5. Balanceo de carga con HAProxy

[HAProxy](https://www.haproxy.org/) es un **proxy inverso y balanceador de
carga**: recibe todas las conexiones de los clientes y las reparte entre
varios servidores web, que quedan ocultos detrás. En un despliegue real serían
varias máquinas; aquí, para no crear otra instancia, se simulan con **dos
VirtualHosts de un mismo Apache**, cada uno en un puerto local. Para HAProxy
son dos servidores distintos, pero comparten proceso: si se para el servicio
`apache2` caen los dos y HAProxy responde **503**. En este documento, "Apache 1"
y "Apache 2" se refieren a esos dos VirtualHosts.

| Antes | Después |
|---|---|
| Apache escucha en 80 y 443 y hace el HTTPS | **HAProxy** escucha en 80 y 443 y hace el HTTPS |
| | Apache escucha solo en `127.0.0.1:8081` y `127.0.0.1:8082` (inaccesible desde fuera) |
| Certbot valida y configura a través de Apache | Certbot valida en modo *standalone*; HAProxy le pasa el reto |

Todos los ficheros están en [`haproxy/`](haproxy/).

### Apache: dos VirtualHosts en local

[`ports.conf`](haproxy/ports.conf) deja a Apache escuchando solo en local, y
[`servidores.conf`](haproxy/servidores.conf) define un VirtualHost por puerto,
cada uno con su carpeta (`/var/www/servidor1` y `/var/www/servidor2`, con el
mismo `index.html`).

Para que se vea qué servidor responde, cada VirtualHost define una variable
(`SetEnv SERVIDOR "Apache 1 (puerto 8081)"`) y la página la imprime con
**SSI** (`mod_include`): `<!--#echo var="SERVIDOR" -->`. Tiene que ir en el
propio HTML: si la página la pidiera en una segunda petición, el balanceo la
mandaría al *otro* servidor.

Como ahora todas las conexiones a Apache vienen de HAProxy (`127.0.0.1`),
`mod_remoteip` lee la cabecera `X-Forwarded-For` para que los logs guarden la
IP real del cliente.

```bash
sudo a2dissite 000-default donis-asir.ddns.net donis-asir.ddns.net-le-ssl
sudo a2ensite servidores
sudo a2enmod include remoteip
sudo apache2ctl configtest && sudo systemctl restart apache2
```

### HAProxy

```bash
sudo apt install haproxy
```

HAProxy quiere el certificado y la clave **en un solo fichero**:

```bash
sudo mkdir -p /etc/haproxy/certs
sudo sh -c 'cat /etc/letsencrypt/live/donis-asir.ddns.net/fullchain.pem \
                /etc/letsencrypt/live/donis-asir.ddns.net/privkey.pem \
              > /etc/haproxy/certs/donis-asir.ddns.net.pem'
sudo chmod 600 /etc/haproxy/certs/donis-asir.ddns.net.pem
```

La configuración ([`haproxy.cfg`](haproxy/haproxy.cfg)) tiene dos partes:

- **`frontend web`** (la entrada): escucha en 80 y 443 con el certificado,
  redirige HTTP → HTTPS (301), manda el reto de Let's Encrypt a Certbot y el
  resto a los Apache.
- **`backend apaches`** (la salida): los dos VirtualHosts con `balance roundrobin`
  (uno y uno) y `check`: HAProxy comprueba cada pocos segundos que responden
  (`option httpchk GET /index.html`) y deja de enviar tráfico al que se caiga. Además
  añade la cabecera `X-Servidor` con el nombre del que respondió.

```bash
sudo haproxy -c -f /etc/haproxy/haproxy.cfg     # comprobar la sintaxis
sudo systemctl restart haproxy
```

> Detalle que avisó `haproxy -c`: las reglas `http-request` (como la
> redirección a HTTPS) se ejecutan **antes** que `use_backend`, aunque estén
> escritas después. Por eso la redirección excluye explícitamente
> `/.well-known/acme-challenge/`.

### Certbot detrás de HAProxy

`certbot --apache` ya no sirve: Apache no está en el puerto 80. Se cambia la
renovación a modo **standalone**: Certbot levanta su propio mini servidor web
en `127.0.0.1:8888` solo durante la renovación, y HAProxy le reenvía las
peticiones a `/.well-known/acme-challenge/`.

```bash
sudo certbot reconfigure --cert-name donis-asir.ddns.net \
     --standalone --http-01-port 8888 --http-01-address 127.0.0.1
# y quitar la línea "installer = apache" de /etc/letsencrypt/renewal/donis-asir.ddns.net.conf
```

Tras renovar hay que volver a juntar certificado y clave y recargar HAProxy.
De eso se encarga un *deploy hook*
([`haproxy-deploy-hook.sh`](haproxy/haproxy-deploy-hook.sh)) en
`/etc/letsencrypt/renewal-hooks/deploy/`, que Certbot ejecuta tras cada
renovación con éxito.

```bash
sudo certbot renew --dry-run --run-deploy-hooks
#   Congratulations, all simulated renewals succeeded
```

### Comprobaciones

```bash
for i in 1 2 3 4; do curl -sI https://donis-asir.ddns.net/ | grep -i x-servidor; done
#   x-servidor: servidor1
#   x-servidor: servidor2
#   x-servidor: servidor1
#   x-servidor: servidor2

curl -I http://donis-asir.ddns.net/      # 301 -> https:// (ahora lo hace HAProxy)
sudo ss -ltnp | grep -E ':(80|443|8081|8082) '
#   0.0.0.0:80       haproxy
#   0.0.0.0:443      haproxy
#   127.0.0.1:8081   apache2
#   127.0.0.1:8082   apache2
```

![Alternancia con curl y redirección 301](capturas/alternanciaRedireccion.png)

En el navegador, recargando la página, el campo **"Servidor que responde"**
va alternando entre Apache 1 y Apache 2:

| Primera recarga | Segunda recarga |
|---|---|
| ![](capturas/apache1.png) | ![](capturas/apache2.png) |

 Además, ahora la conexión va por
**HTTP/2** y **TLS 1.3** (HAProxy lo negocia con `alpn h2,http/1.1`).

### Página de estadísticas

En `https://donis-asir.ddns.net/estadisticas` (con usuario y contraseña)
HAProxy muestra en vivo el estado de cada servidor (verde = responde a los
*health checks*) y las sesiones y peticiones que ha atendido cada uno. Con
`stats admin` se puede además poner un servidor en mantenimiento desde la
propia página (casilla del servidor → *Set state to MAINT* → *Apply*).

![Estadísticas de HAProxy: los dos Apache UP, ~4500 sesiones cada uno](capturas/estadisticasHaProxy.png)

Se ve el reparto: `servidor1` y `servidor2` con ~4 500 sesiones cada uno
(la mayoría del benchmark), los dos **UP** con el *health check* en
`L7OK/200`.

### Tolerancia a fallos

El *health check* pide `/index.html` a cada Apache cada 2 s. Para simular que
un servidor se estropea se le quita la web:

```bash
sudo mv /var/www/servidor1/index.html /var/www/servidor1/index.html.off
sudo journalctl -u haproxy -f
#   Server apaches/servidor1 is DOWN, reason: Layer7 wrong status, code: 404 ...
#   1 active and 0 backup servers left.
```

A partir de ahí todas las peticiones van a `servidor2` (siguen saliendo
200, el cliente no nota nada). Al devolver el fichero:

```bash
sudo mv /var/www/servidor1/index.html.off /var/www/servidor1/index.html
#   Server apaches/servidor1 is UP, reason: Layer7 check passed, code: 200
#   2 active and 0 backup servers online.
```

> En el navegador al principio siempre salía "Apache 1": cada recarga hacía
> dos peticiones, la página y `/favicon.ico`, y con el reparto uno y uno la
> página caía siempre en el mismo servidor. Se arregló con
> `<link rel="icon" href="data:,">` en el HTML (sin icono, una sola petición).

Prueba completa: se rompe `servidor1`, se piden 4 páginas (todas las
atiende `servidor2` con 200) y se arregla:

![Caída de servidor1: DOWN por 404, tráfico a servidor2, y vuelta a UP](capturas/caidaServer.png)

> Con `GET /` no funcionaba: sin `index.html`, Apache devuelve el listado del
> directorio con un 200 y HAProxy seguía dándolo por bueno.

### Logs e IP pública / privada

La instancia solo conoce su IP **privada**; la elástica la traduce AWS (NAT).
Con un proxy delante hay además otra conexión en medio, así que en cada punto
se ve una IP distinta (`203.0.113.10` es un ejemplo de IP de cliente):

| Dónde | IP | Por qué |
|---|---|---|
| Cliente en los logs | `203.0.113.10` (pública) | La del router del cliente; la privada de su PC no llega, por el NAT |
| Tarjeta de red de la EC2 (`ens5`) | `172.31.22.40` (privada) | La instancia no tiene la pública en su tarjeta |
| IP elástica | `34.207.154.160` (pública) | AWS la traduce a la privada |
| Conexión HAProxy → Apache | `127.0.0.1` | HAProxy abre una conexión nueva desde la propia máquina |

```bash
ip -4 -br addr                       # IP privada
T=$(curl -s -X PUT http://169.254.169.254/latest/api/token \
     -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
curl -s -H "X-aws-ec2-metadata-token: $T" \
     http://169.254.169.254/latest/meta-data/public-ipv4    # IP pública (metadatos de AWS)
```

Los logs de HAProxy están en `journalctl` (no hay `/var/log/haproxy.log`
porque `rsyslog` no está activo) y los de Apache en su fichero de siempre:

```bash
sudo journalctl -u haproxy -f -o cat
#   203.0.113.10:9862 [25/Nov/2026:07:52:46.528] web~ apaches/servidor1 0/0/1/1/2 200 4615 ... "GET https://donis-asir.ddns.net/ HTTP/2.0"

# sin los health checks de HAProxy (GET /index.html HTTP/1.0 desde 127.0.0.1)
sudo tail -f /var/log/apache2/other_vhosts_access.log \
  | grep --line-buffered -v 'GET /index.html HTTP/1.0'
#   donis-asir.ddns.net:80 203.0.113.10 - - [25/Nov/2026:08:01:52 +0000] "GET / HTTP/1.1" 200 14562 "-" "prueba-logs"

# Quién ha entrado más
sudo journalctl -u haproxy --since 2026-11-18 --no-pager -o cat \
  | grep -oE '^[0-9.]+' | sort | uniq -c | sort -rn | head
```

En la línea de HAProxy: IP y puerto del cliente, frontend (`web~`, la `~`
indica TLS), backend y servidor que respondió, tiempos en ms (el último es el
total), código HTTP y bytes.

Apache registra la IP pública del cliente, y no `127.0.0.1`, gracias a
`X-Forwarded-For` (lo añade HAProxy) y `mod_remoteip`. Se probó además a
falsear la cabecera y Apache siguió registrando la IP real:

```bash
curl -s -o /dev/null -H 'X-Forwarded-For: 1.2.3.4' https://donis-asir.ddns.net/
```

**El problema y la solución.** Sin las dos líneas `RemoteIP` de
[`servidores.conf`](haproxy/servidores.conf), Apache solo guarda la IP de
HAProxy (`127.0.0.1`) y la del cliente queda únicamente en el log de HAProxy.
Para comprobarlo se comentaron, se recargó Apache y después se restauraron
(la IP del cliente está tapada en las capturas):

Sin `RemoteIP`: Apache registra `127.0.0.1`; la última visita en HAProxy sí
lleva la IP del cliente:

![Log de Apache con 127.0.0.1 y log de HAProxy con la IP del cliente](capturas/logs_antes.png)

Con `RemoteIP`: Apache registra la IP del cliente:

![Log de Apache con la IP del cliente](capturas/logs_despues.png)

> En los logs aparecen también visitas de desconocidos: peticiones a páginas
> que no existen (404) y conexiones con fallo TLS (`unsupported protocol`), lo
> que encaja con exigir TLS 1.2 o superior.

### Análisis de los logs con GoAccess

[GoAccess](https://goaccess.io/) lee los logs de Apache y los resume en un panel
(visitas, URLs, errores 404, navegadores…), en la terminal o en HTML.

```bash
sudo apt update && sudo apt install -y goaccess
```

El 25 de noviembre el log tenía 28 626 líneas, casi todas de *health checks* de
HAProxy y del benchmark con `ab`. Se filtran (y las líneas antiguas, sin el
dominio delante) para quedarse con las 98 restantes:

```bash
sudo grep '^donis-asir' /var/log/apache2/other_vhosts_access.log \
  | grep -vE ' 127\.0\.0\.1 .*"GET /(index\.html)? HTTP/1\.0"' \
  | grep -v ApacheBench > ~/visitas.log

# Panel en la terminal (Tab y flechas para moverse, q para salir)
goaccess ~/visitas.log --log-format=VCOMBINED --anonymize-ip

# Informe HTML
goaccess ~/visitas.log --log-format=VCOMBINED --anonymize-ip -o ~/informe.html
```

`VCOMBINED` es el formato combinado de Apache con el dominio delante.
`--anonymize-ip` pone a 0 el final de cada IP. El informe **no se publica en
`/var/www`** (mostraría quién visita la web): se descarga con `scp`.

![Informe HTML de GoAccess: 98 peticiones, 0 fallidas, 37 visitantes únicos](capturas/goaccess_web.png)

![GoAccess en la terminal](capturas/goaccess_terminal.png)

Los 37 visitantes únicos no son 37 personas: GoAccess cuenta como visita cada
combinación de IP, fecha y navegador, y aquí entran también las pruebas propias,
los bots y los servidores de Let's Encrypt que validan el dominio (peticiones a
`/.well-known/acme-challenge/`).

Sin `mod_remoteip` este análisis no serviría: detrás de HAProxy todas las
visitas saldrían como `127.0.0.1`.

### Segundo backend con Nginx (Apache + Nginx)

Hasta aquí los dos "servidores" eran dos VirtualHosts del **mismo** Apache. Se
cambia el segundo por un **Nginx** real, así HAProxy reparte entre dos
programas distintos:

| Puerto | Antes | Ahora |
|---|---|---|
| `127.0.0.1:8081` | Apache (VirtualHost 1) | Apache |
| `127.0.0.1:8082` | Apache (VirtualHost 2) | **Nginx** |

Estado inicial: HAProxy en 80/443 y Apache ocupando el 8081 y el 8082.

![Antes: Apache en 8081 y 8082](capturas/antes_puertos.png)

**1. Liberar el 8082 en Apache.** Se quitan el `Listen 8082` de
[`ports.conf`](haproxy/ports.conf) y su VirtualHost de
[`servidores.conf`](haproxy/servidores.conf) (copias previas en
`/root/*.antes-nginx`):

```bash
sudo apache2ctl configtest && sudo systemctl restart apache2
sudo ss -tlnp | grep -E ':(8081|8082)\b'     # solo queda el 8081
```

![Apache solo en el 8081](capturas/apache_sin_8082.png)

**2. Instalar Nginx sin que arranque.** Al instalarse, Debian lo arranca en el
puerto 80, que es de HAProxy, y fallaría. Con `policy-rc.d` se impide que
arranque durante la instalación, y se quita el sitio por defecto:

```bash
echo 'exit 101' | sudo tee /usr/sbin/policy-rc.d && sudo chmod +x /usr/sbin/policy-rc.d
sudo apt install -y nginx
sudo rm /usr/sbin/policy-rc.d
sudo rm /etc/nginx/sites-enabled/default
```

![Nginx instalado y parado](capturas/nginx_instalado.png)

**3. Sitio de Nginx en el 8082** ([`nginx/servidor2`](nginx/servidor2)):
escucha solo en local, usa la carpeta `/var/www/servidor2` y, como Apache,
rellena el nombre del servidor en la página con SSI (`ssi on` +
`set $SERVIDOR`). `set_real_ip_from` + `real_ip_header` hacen lo mismo que
`mod_remoteip`: registrar la IP real del cliente.

```bash
sudo ln -s /etc/nginx/sites-available/servidor2 /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl enable --now nginx
curl -sI http://127.0.0.1:8082/ | grep -i '^server'    # Server: nginx
```

Nginx no muestra su versión en la cabecera (`server_tokens off` en la
configuración de Debian); Apache sí (`Apache/2.4.71 (Debian)`).

![Nginx escuchando en el 8082](capturas/nginx_8082.png)

**4. Renombrar en HAProxy** el backend `apaches` → `web` y los servidores
`servidor1`/`servidor2` → `apache`/`nginx`, para que la cabecera `X-Servidor`
y las estadísticas digan quién responde:

```bash
sudo cp /etc/haproxy/haproxy.cfg /root/haproxy.cfg.antes-nginx
sudo sed -i \
  -e 's/server servidor1 127.0.0.1:8081/server apache 127.0.0.1:8081/' \
  -e 's/server servidor2 127.0.0.1:8082/server nginx  127.0.0.1:8082/' \
  -e 's/\bapaches\b/web/g' \
  /etc/haproxy/haproxy.cfg
sudo haproxy -c -f /etc/haproxy/haproxy.cfg && sudo systemctl reload haproxy
```

(`haproxy -c` no escribe nada si la configuración es correcta.)

**Resultado:** las peticiones se alternan entre los dos.

```bash
for i in 1 2 3 4 5 6; do curl -sI https://donis-asir.ddns.net/ | grep -iE "x-servidor|^server"; done
```

![Alternancia Apache / Nginx](capturas/haproxy_apache_nginx.png)

![Estadísticas: backend web con apache y nginx UP, 3 sesiones cada uno](capturas/estadisticas_apache_nginx.png)

![La página servida por Nginx](capturas/web_nginx.png)

**Prueba: parar Apache de verdad.** Con dos VirtualHosts del mismo Apache,
parar `apache2` tiraba los dos; ahora Nginx es independiente:

```bash
sudo systemctl stop apache2
for i in 1 2 3 4; do curl -sI https://donis-asir.ddns.net/ | grep -iE "^HTTP|x-servidor"; done
sudo systemctl start apache2
```

![Apache parado: las peticiones a Nginx dan 200, las de Apache 503](capturas/parar_apache.png)

Las peticiones alternan entre **503** (le tocaba a Apache, que está parado) y
**200 de Nginx**. Nginx sigue sirviendo la web solo. Salen 503 porque el bucle
se lanzó justo después del `stop`: HAProxy comprueba cada servidor cada 2 s y
no lo marca DOWN hasta que falla 3 veces seguidas (unos 6 s). Mientras tanto
sigue mandándole su turno. Pasado ese tiempo, todo iría a Nginx.

## 6. Bloqueo por países (ipset + iptables)

Se bloquea en el propio Debian todo el tráfico que llegue desde rangos de IP
de **China, Rusia, Corea del Norte, Irán, Siria, Vietnam, Kazajistán,
Afganistán y Turquía**. Las listas de rangos por país salen de
[ipdeny.com](https://www.ipdeny.com/ipblocks/).

- **`ipset`** guarda todos los rangos en una sola lista (`blocked_countries`)
  y la consulta muy rápido, aunque tenga miles de entradas.
- **`iptables`** necesita una sola regla: si el origen está en la lista, `DROP`.

Poner una regla de `iptables` por cada rango serían 27 000 reglas, y cada
paquete tendría que recorrerlas todas.

### 1. Crear la lista y llenarla

```bash
sudo apt install -y ipset iptables
sudo ipset create blocked_countries hash:net        # hash:net = guarda redes (1.2.3.0/24)

for pais in cn ru kp ir sy vn kz af tr; do
  curl -s https://www.ipdeny.com/ipblocks/data/countries/$pais.zone | sed 's/^/add blocked_countries /'
done | sudo ipset restore -exist                    # todo de golpe, mucho más rápido que ipset add uno a uno

sudo ipset list blocked_countries | head -8
sudo ipset test blocked_countries 1.2.4.8           # DNS público chino → is in set
sudo ipset test blocked_countries 80.58.61.250      # DNS de Telefónica → is NOT in set
```

![27 003 rangos en la lista; la IP china está dentro y la española no](capturas/iptables/ipsetlista.png)

Antes de poner la regla conviene comprobar que **la IP desde la que se está
conectado por SSH no está en la lista**, porque si no te quedas fuera:
`sudo ipset test blocked_countries ${SSH_CLIENT%% *}`.

### 2. La regla

```bash
sudo iptables -I INPUT -m set --match-set blocked_countries src -j DROP
sudo iptables -L INPUT -v -n
```

`-I INPUT` la pone la primera de la cadena de entrada; `--match-set ... src`
mira la IP de **origen**; `DROP` tira el paquete sin contestar (el otro lado
solo ve que se le agota el tiempo).

![Regla DROP recién puesta, con los contadores a 0](capturas/iptables/iptables_regla.png)

### 3. Prueba desde otros países

Con [check-host.net](https://check-host.net) (pestaña **HTTP**, URL
`https://donis-asir.ddns.net`), la web se pide desde nodos de todo el mundo:

![check-host: Irán y otros con timeout, el resto 200 OK](capturas/iptables/checkhost.png)

- Europa, América, Japón… → **200 OK**.
- Irán, Rusia, Kazajistán, Vietnam, Turquía → **Connection timed out**.
- Por `http://` pasa lo mismo: los permitidos reciben el **301** a HTTPS y los
  bloqueados, *timeout*.

Lo mismo desde la terminal, sin navegador, con el script
[`bloqueo/checkhost.sh`](bloqueo/checkhost.sh). Usa la API de check-host:
lanza la prueba, espera 15 s y lista país, ciudad y resultado de cada nodo.

```bash
./bloqueo/checkhost.sh                                # https://donis-asir.ddns.net/
./bloqueo/checkhost.sh http://donis-asir.ddns.net/    # por HTTP (los permitidos dan 301)
```

```
es  Madrid               OK 200
ir  Isfahan              FALLA: Connection timed out
kz  Karaganda            FALLA: Connection timed out
ru  Saint Petersburg     FALLA: Connection timed out
tr  Istanbul             FALLA: Connection timed out
us  Miami                OK 200
...
```

Cada vez responden nodos distintos y alguno falla por su cuenta, así que
conviene lanzarlo un par de veces. Si un nodo sale "sin respuesta todavía", es
que tardó más de 15 s.

Hay algunos resultados que a primera vista no cuadran:

- **Mumbai (India) y Atlanta (EE. UU.) también fallan.** Sus IP están en la
  lista porque los rangos están registrados a empresas rusas. El bloqueo por
  país va por **a quién está asignado el rango**, no por dónde está la
  máquina.

  ![Las IP de los nodos de Mumbai y Atlanta están en la lista](capturas/iptables/ipset_test_nodos.png)

- Un nodo de Turquía da *Connection reset* y uno de Irán *Connection refused*.
  Nuestro `DROP` nunca contesta, así que esas respuestas vienen de la red de
  su propio país. Con check-host solo no se puede asegurar que el bloqueo sea
  nuestro.

La prueba que sí lo demuestra son los **contadores de la regla**, que suben
con cada intento descartado:

![53 paquetes descartados por la regla](capturas/iptables/iptables_contadores.png)

Con la primera prueba eran 30 paquetes y 1 800 bytes: **60 bytes cada uno**,
el tamaño de un SYN de TCP. Los clientes bloqueados no llegan ni a abrir la
conexión.

### 4. Que sobreviva a un reinicio

La lista y la regla solo existen en memoria, y el Learner Lab apaga la
instancia al acabar cada sesión. Para que se carguen solas al arrancar:

```bash
sudo apt install -y iptables-persistent ipset-persistent   # "Sí" a guardar las reglas IPv4 e IPv6
sudo netfilter-persistent save
ls -l /etc/iptables/
```

![ipsets (~1 MB, los 27 000 rangos), rules.v4 con la regla y rules.v6 vacío](capturas/iptables/persistencia.png)

Al arrancar se carga primero `ipsets` y después `rules.v4`, porque la regla
necesita que la lista ya exista. `rules.v6` está vacío porque las listas de
ipdeny cargadas son solo de IPv4.

Si se cambia la lista o la regla, hay que repetir `sudo netfilter-persistent save`.

## Problemas encontrados

- **`index.html` corrupto al pegarlo con `nano`** por SSH: el pegado de un
  archivo largo en la terminal se rompía. Solución: subirlo con `scp` (o
  escribirlo con `sudo tee archivo <<'EOF' ... EOF`).
- **Olvidar `sudo`** con `apt`: falla por falta de permisos (lo mismo pasa
  al editar ficheros de `/etc/apache2`).
- **Caché del navegador**: para ver la versión nueva de la página tras los
  cambios, recargar con Ctrl+Shift+R.
- Certbot se registró **sin correo electrónico**, así que Let's Encrypt no
  avisará si la renovación fallara. En producción conviene dar un email
  (`sudo certbot update_account --email ...`).

## Benchmark con ab + gnuplot

En [`benchmark/`](benchmark/):

- [`benchmark.sh`](benchmark/benchmark.sh): lanza `ab -n 1000` con concurrencia
  10, 50 y 100 contra `https://donis-asir.ddns.net/`, guardando cada petición
  con `ab -g` (formato para gnuplot), y genera las gráficas.
- [`graficas.gp`](benchmark/graficas.gp): tiempo de respuesta de cada petición
  (ordenadas) y peticiones por segundo según la concurrencia.
- [`comparativa.gp`](benchmark/comparativa.gp): compara las dos ejecuciones.

Se ejecutó **desde dos sitios**: desde el PC del aula (cliente real, a través
de Internet hasta EE. UU.) y desde el propio servidor (sin red de por medio).
Los resultados completos de `ab` están en [`benchmark/pc/`](benchmark/pc/) y
[`benchmark/servidor/`](benchmark/servidor/).

### Resultados

| Concurrencia | PC: pet/s | PC: ms/petición | Servidor: pet/s | Servidor: ms/petición |
|---:|---:|---:|---:|---:|
| 10  | 20,5  | 488 | 383 | 26  |
| 50  | 94,8  | 528 | 499 | 100 |
| 100 | 177,6 | 563 | 474 | 211 |

0 peticiones fallidas en todas las pruebas.

![Peticiones por segundo](benchmark/comparativa_rps.png)
![Tiempo medio por petición](benchmark/comparativa_tiempos.png)

### Conclusiones

- **Desde el PC el límite es la distancia.** Cada petición tarda ~480 ms casi
  sin importar la concurrencia: ~220 ms en conectar (TCP + negociación TLS) y
  ~260 ms en recibir la página, casi todo viaje de ida y vuelta a Virginia.
  Las peticiones/s crecen en proporción a la concurrencia, así que el servidor
  nunca llegó a saturarse.
- **Desde el servidor se ve el límite real: ~500 peticiones HTTPS/s.** A partir
  de concurrencia 50 ya no sube más, y el tiempo por petición crece en
  proporción (26 → 100 → 211 ms): las peticiones esperan en cola.
- **El cuello de botella es la CPU.** `ab` abre una conexión nueva por petición,
  así que cada una exige una negociación TLS completa; además `ab` compite por
  la CPU con Apache en la misma instancia, por lo que el límite real de Apache
  es algo mayor que el medido.

### Repetido con HAProxy delante

Mismo `benchmark.sh`, mismas condiciones, después de montar HAProxy (sección 5).
Resultados en [`benchmark/servidor-haproxy/`](benchmark/servidor-haproxy/) y
[`benchmark/pc-haproxy/`](benchmark/pc-haproxy/); gráficas con
[`comparativa_haproxy.gp`](benchmark/comparativa_haproxy.gp).

| Concurrencia | Servidor: Apache solo | Servidor: HAProxy | PC: Apache solo | PC: HAProxy |
|---:|---:|---:|---:|---:|
| 10  | 383 pet/s · 26 ms  | 502 pet/s · 20 ms  | 20,5 pet/s · 488 ms  | 20,4 pet/s · 489 ms |
| 50  | 499 pet/s · 100 ms | 482 pet/s · 104 ms | 94,8 pet/s · 528 ms  | 96,6 pet/s · 518 ms |
| 100 | 474 pet/s · 211 ms | 455 pet/s · 220 ms | 177,6 pet/s · 563 ms | 175,7 pet/s · 569 ms |

0 peticiones fallidas en todas.

![Peticiones por segundo: Apache solo vs HAProxy](benchmark/comparativa_haproxy_rps.png)
![Tiempo medio por petición: Apache solo vs HAProxy](benchmark/comparativa_haproxy_tiempos.png)

- **Desde el PC no cambia nada** (diferencias de ±2 %, ruido): el límite
  sigue siendo la distancia, y un salto más dentro del servidor no se nota
  al lado de ~480 ms de red.
- **El techo sigue en ~500 peticiones/s.** Con dos servidores detrás no se gana
  capacidad porque los dos están en la **misma máquina** (2 vCPU) y el
  cuello de botella era la CPU haciendo negociaciones TLS; ahora las hace
  HAProxy, pero siguen siendo las mismas y en la misma CPU. Para ganar
  capacidad de verdad los Apache tendrían que estar en instancias distintas.
- **Con poca carga (c=10) mejora (~+25 %)** (repetido varias veces: 470–500
  pet/s frente a 383): HAProxy está muy optimizado para hacer TLS y con poca
  concurrencia lo resuelve antes que `mod_ssl`. Con c=50/100 queda un ~4 % por
  debajo: el coste del salto extra HAProxy → Apache.
- Lo que sí aporta HAProxy aquí no es velocidad sino **tolerancia a fallos**
  (si una de las dos webs falla, la otra sigue) y un punto único para HTTPS, redirecciones
  y estadísticas.

## Capturas

| Benchmark desde el PC | Benchmark desde el servidor |
|---|---|
| ![](capturas/benchmark_pc_terminal.png) | ![](capturas/benchmark_servidor_terminal.png) |

Gráficas individuales de cada ejecución:

| | Tiempos de respuesta | Peticiones por segundo |
|---|---|---|
| PC | ![](benchmark/pc/grafica_tiempos.png) | ![](benchmark/pc/grafica_rps.png) |
| Servidor | ![](benchmark/servidor/grafica_tiempos.png) | ![](benchmark/servidor/grafica_rps.png) |
| PC, con HAProxy | ![](benchmark/pc-haproxy/grafica_tiempos.png) | ![](benchmark/pc-haproxy/grafica_rps.png) |
| Servidor, con HAProxy | ![](benchmark/servidor-haproxy/grafica_tiempos.png) | ![](benchmark/servidor-haproxy/grafica_rps.png) |

## Reproducirlo

```bash
sudo apt install apache2-utils gnuplot   # en un servidor sin escritorio: gnuplot-nox
cd benchmark
./benchmark.sh                           # cambia URL dentro del script para otro sitio
```

> El servidor de AWS y el dominio se eliminan al terminar la práctica, así que
> es posible que `donis-asir.ddns.net` ya no responda.
