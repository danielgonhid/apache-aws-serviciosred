#!/bin/bash
# Pide la web desde ~40 nodos de check-host.net (varios países) y muestra el resultado de cada uno.
# Uso: ./checkhost.sh [URL]      (por defecto https://donis-asir.ddns.net/)
URL=${1:-https://donis-asir.ddns.net/}

# 1. Lanzar la prueba: devuelve un id y la lista de nodos (país, ciudad...)
PRUEBA=$(curl -s -H 'Accept: application/json' "https://check-host.net/check-http?host=$URL&max_nodes=40")
ID=$(echo "$PRUEBA" | python3 -c 'import sys,json; print(json.load(sys.stdin)["request_id"])')
echo "Prueba $ID para $URL; esperando 15 s a que respondan los nodos..."
sleep 15

# 2. Recoger los resultados y mostrarlos ordenados por país
RESULTADO=$(curl -s -H 'Accept: application/json' "https://check-host.net/check-result/$ID")
python3 -c '
import sys, json
nodos = json.loads(sys.argv[1])["nodes"]
res = json.loads(sys.argv[2])
for nodo, r in sorted(res.items(), key=lambda x: nodos[x[0]][0]):
    pais, ciudad = nodos[nodo][0], nodos[nodo][2]
    if not r or not r[0]:
        estado = "sin respuesta todavía"
    elif r[0][0] == 1:
        estado = "OK " + str(r[0][3])
    else:
        estado = "FALLA: " + r[0][2]
    print(f"{pais}  {ciudad:20} {estado}")
' "$PRUEBA" "$RESULTADO"
