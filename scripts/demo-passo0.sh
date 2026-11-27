#!/usr/bin/env bash
# =============================================================================
#  PASSO 0 - Mostra o PROBLEMA: falha em cascata sem nenhuma proteção
#
#  O Pagamento passa a travar por 60s. A loja (com só 10 threads) fica com
#  todas as threads presas esperando o Pagamento... e a VITRINE, que nem usa
#  o Pagamento, para de responder também.
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}

medir() { # medir <descricao> <curl args...>
  local desc=$1; shift
  local r
  r=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 20 "$@")
  printf "   %-45s HTTP %s em %ss\n" "$desc" "${r% *}" "${r#* }"
}

echo
echo "1) Tudo normal: a vitrine responde rápido"
medir "GET /api/loja/produtos" "$LOJA/api/loja/produtos"

echo
echo "2) Sabotando o Pagamento: cada pagamento passa a demorar 60s"
curl -s -X PUT -H 'Content-Type: application/json' -d '{"mode":"TIMEOUT","latencyMs":60000}' "$PAGAMENTO/chaos" > /dev/null

echo
echo "3) 12 clientes tentam pagar ao mesmo tempo (a loja tem só 10 threads)"
for i in $(seq 1 12); do
  curl -s -o /dev/null --max-time 70 -X POST -H 'Content-Type: application/json' \
    -d "{\"pedidoId\":\"PED-$i\",\"valor\":100,\"metodo\":\"PIX\"}" "$LOJA/api/loja/pagamentos" &
done
sleep 2

echo
echo "4) Agora um cliente só quer VER os produtos (o Catálogo está saudável!)"
medir "GET /api/loja/produtos (limite de 20s)" "$LOJA/api/loja/produtos"
echo "   -> HTTP 000 = desistiu após 20s sem resposta: a vitrine caiu junto com o Pagamento."
echo "      Isso é a FALHA EM CASCATA: todas as threads da loja estão presas esperando o Pagamento."

echo
echo "5) Desligando a sabotagem (as threads presas só voltam quando os 60s acabarem)"
curl -s -X DELETE "$PAGAMENTO/chaos" > /dev/null
echo "   aguardando as requisições presas terminarem..."
wait
medir "GET /api/loja/produtos" "$LOJA/api/loja/produtos"
echo
echo "No PASSO 1 vamos colocar TIMEOUT e repetir este mesmo teste."
