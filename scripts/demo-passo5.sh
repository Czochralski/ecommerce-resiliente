#!/usr/bin/env bash
# =============================================================================
#  PASSO 5 - Retry e Bulkhead
#  Uso: ./scripts/demo-passo5.sh [retry|bulkhead|todos]
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}
ENTREGA=${ENTREGA_URL:-http://localhost:8083}
PAG='{"pedidoId":"PED-1","valor":100,"metodo":"PIX"}'
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

titulo()   { echo; echo "========================================================================"; echo " $*"; echo "========================================================================"; }
caos()     { curl -s -X PUT -H 'Content-Type: application/json' -d "$2" "$1/chaos" > /dev/null; echo "   sabotagem ligada em $1 -> $2"; }
sem_caos() { curl -s -X DELETE "$1/chaos" > /dev/null; }
campo()    { grep -o "\"$1\" *: *\"[^\"]*\"" "$2" | head -1 | sed 's/.*: *"\(.*\)"$/\1/'; }
campo_nr() { grep -o "\"$1\" *: *[0-9.a-z]*" "$2" | head -1 | sed 's/.*: *//'; }

estado() {
  curl -s --max-time 5 "$LOJA/actuator/circuitbreakers" | tr -d ' \n' \
    | grep -o "\"$1\":{[^}]*\"state\":\"[A-Z_]*\"" | grep -o '"state":"[A-Z_]*"' | cut -d'"' -f4
}

metrica() { # metrica <kind>  -> valor de resilience4j.retry.calls{name=entrega,kind=...}
  curl -s --max-time 5 "$LOJA/actuator/metrics/resilience4j.retry.calls?tag=name:entrega&tag=kind:$1" \
    | grep -o '"value" *: *[0-9.E]*' | head -1 | sed 's/.*: *//' | awk '{printf "%d", $1}'
}

garantir_fechado() { # garantir_fechado <cb> <url> [corpo POST]
  local i
  for i in $(seq 1 30); do
    case "$(estado "$1")" in
      CLOSED) return ;;
      HALF_OPEN) if [ -n "${3:-}" ]; then curl -s -o /dev/null -X POST -H 'Content-Type: application/json' -d "$3" "$2"; else curl -s -o /dev/null "$2"; fi ;;
      *) sleep 1 ;;
    esac
  done
}

cenario_retry() {
  titulo "RETRY - Entrega intermitente (50% de erro), até 3 tentativas por chamada"
  sem_caos "$ENTREGA"; garantir_fechado entrega "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2"
  local a1 a2 a3 a4 b1 b2 b3 b4 reais=0 estimados=0 t i
  a1=$(metrica successful_without_retry); a2=$(metrica successful_with_retry); a3=$(metrica failed_with_retry); a4=$(metrica failed_without_retry)
  caos "$ENTREGA" '{"mode":"INTERMITTENT","failureRate":50}'
  echo; echo "20 cálculos de frete, um a cada 0,5s:"
  for i in $(seq 1 20); do
    t=$(curl -s -o "$TMP/r.json" -w '%{time_total}' --max-time 30 "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2")
    if [ "$(campo_nr fallback "$TMP/r.json")" = "true" ]; then estimados=$((estimados+1)); else reais=$((reais+1)); fi
    printf "  #%-3s %5.2fs | circuito %-9s | fallback=%-5s | frete R\$ %s (%s)\n" "$i" "$t" \
      "$(campo estadoCircuitBreaker "$TMP/r.json")" "$(campo_nr fallback "$TMP/r.json")" "$(campo_nr valor "$TMP/r.json")" "$(campo transportadora "$TMP/r.json")"
    sleep 0.5
  done
  sem_caos "$ENTREGA"
  b1=$(metrica successful_without_retry); b2=$(metrica successful_with_retry); b3=$(metrica failed_with_retry); b4=$(metrica failed_without_retry)
  echo; echo "O que o Retry fez (métrica resilience4j_retry_calls_total):"
  echo "   deram certo de primeira ........................ $((b1-a1))"
  echo "   falharam, mas o retry SALVOU ................... $((b2-a2))"
  echo "   falharam mesmo após as tentativas (fallback) ... $(( (b3-a3) + (b4-a4) ))"
  echo; echo "   Resultado: $reais fretes reais e $estimados estimados."
  echo "   -> No Passo 3, com 50% de erro, cerca de metade virava frete estimado."
  echo "      Com 3 tentativas, só falha se as 3 falharem: 0,5 x 0,5 x 0,5 = 12,5%."
}

cenario_bulkhead() {
  titulo "BULKHEAD - Pagamento lento (1,5s), 12 pagamentos ao mesmo tempo"
  sem_caos "$PAGAMENTO"; garantir_fechado pagamento "$LOJA/api/loja/pagamentos" "$PAG"
  echo; echo "O Pagamento passa a demorar 1,5s (abaixo do timeout de 2s: as chamadas DÃO CERTO, só são lentas)"
  caos "$PAGAMENTO" '{"mode":"LATENCY","latencyMs":1500}'
  echo; echo "12 clientes pagam ao mesmo tempo (o bulkhead deixa só 3 em andamento):"
  local i t aprovados=0 bulkhead=0 outros=0 f
  for i in $(seq 1 12); do
    curl -s -o "$TMP/p$i.json" --max-time 30 -X POST -H 'Content-Type: application/json' \
      -d "{\"pedidoId\":\"PED-BH-$i\",\"valor\":100,\"metodo\":\"PIX\"}" "$LOJA/api/loja/pagamentos" &
  done
  sleep 0.3
  t=$(curl -s -o /dev/null -w '%{time_total}' --max-time 30 "$LOJA/api/loja/produtos")
  echo "   vitrine durante o ataque: ${t}s"
  wait
  for f in "$TMP"/p*.json; do
    if [ "$(campo_nr fallback "$f")" = "false" ]; then aprovados=$((aprovados+1))
    elif grep -q bulkhead "$f"; then bulkhead=$((bulkhead+1))
    else outros=$((outros+1)); fi
  done
  sem_caos "$PAGAMENTO"
  echo
  echo "   processados pelo Pagamento (APROVADO, ~1,5s) .......... $aprovados"
  echo "   recusados pelo bulkhead na hora (PENDENTE) ............ $bulkhead"
  [ "$outros" -gt 0 ] && echo "   outros ................................................ $outros"
  echo "   estado do circuito do pagamento: $(estado pagamento)"
  echo "   -> No máximo 3 threads da loja ficaram presas no Pagamento lento; as outras seguiram livres."
  echo "      As recusas do bulkhead NÃO abrem o circuito: o serviço não falhou, a loja é que se protegeu."
}

case "${1:-todos}" in
  retry) cenario_retry ;;
  bulkhead) cenario_bulkhead ;;
  todos) cenario_retry; cenario_bulkhead ;;
  *) echo "Use: retry | bulkhead | todos" ;;
esac
