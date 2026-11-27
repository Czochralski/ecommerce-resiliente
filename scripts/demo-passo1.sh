#!/usr/bin/env bash
# =============================================================================
#  PASSO 1 - Timeout: o mesmo teste do Passo 0, agora com timeout de 2s no Pagamento
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}
PAG='{"pedidoId":"PED-0","valor":100,"metodo":"PIX"}'

medir() { # medir <descricao> <curl args...>
  local desc=$1; shift
  local r
  r=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 20 "$@")
  printf "   %-45s HTTP %s em %ss\n" "$desc" "${r% *}" "${r#* }"
}
pagar() { medir "POST /api/loja/pagamentos" -X POST -H 'Content-Type: application/json' -d "$PAG" "$LOJA/api/loja/pagamentos"; }
disparar() {
  for i in $(seq 1 "$1"); do
    curl -s -o /dev/null --max-time 70 -X POST -H 'Content-Type: application/json' \
      -d "{\"pedidoId\":\"PED-$i\",\"valor\":100,\"metodo\":\"PIX\"}" "$LOJA/api/loja/pagamentos" &
  done
}

echo; echo "1) Tudo normal"
medir "GET  /api/loja/produtos" "$LOJA/api/loja/produtos"
pagar

echo; echo "2) Sabotando o Pagamento: cada pagamento passa a demorar 60s"
curl -s -X PUT -H 'Content-Type: application/json' -d '{"mode":"TIMEOUT","latencyMs":60000}' "$PAGAMENTO/chaos" > /dev/null
pagar
echo "   -> HTTP 504 em ~2s: a loja DESISTIU no read-timeout em vez de esperar 60s."

echo; echo "3) O mesmo ataque do Passo 0: 12 pagamentos ao mesmo tempo"
disparar 12; sleep 2
medir "GET  /api/loja/produtos" "$LOJA/api/loja/produtos"
echo "   -> A vitrine voltou a responder: cada thread fica presa no máximo 2s, não 60s."
wait

echo; echo "4) O LIMITE do timeout: 60 pagamentos de uma vez"
disparar 60; sleep 0.5
medir "GET  /api/loja/produtos" "$LOJA/api/loja/produtos"
echo "   -> Mais lenta: 10 threads x 2s de espera = no máximo 5 pagamentos por segundo."
echo "      A loja continua INSISTINDO num serviço que já sabemos que está ruim."
echo "      É isso que o Circuit Breaker (Passo 2) resolve: parar de chamar quem está falhando."
wait

echo; echo "5) Voltando ao normal"
curl -s -X DELETE "$PAGAMENTO/chaos" > /dev/null
pagar
