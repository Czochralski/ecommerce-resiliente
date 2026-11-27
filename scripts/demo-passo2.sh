#!/usr/bin/env bash
# =============================================================================
#  PASSO 2 - Circuit Breaker com Resilience4j
#  Uso: ./scripts/demo-passo2.sh [pagamento|entrega|catalogo|todos]
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
CATALOGO=${CATALOGO_URL:-http://localhost:8081}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}
ENTREGA=${ENTREGA_URL:-http://localhost:8083}
PAG='{"pedidoId":"PED-1","valor":100,"metodo":"PIX"}'

estado() { # estado <circuit breaker>
  curl -s --max-time 5 "$LOJA/actuator/circuitbreakers" | tr -d ' \n' \
    | grep -o "\"$1\":{[^}]*\"state\":\"[A-Z_]*\"" | grep -o '"state":"[A-Z_]*"' | cut -d'"' -f4
}

chamar() { # chamar <rotulo> <cb> <curl args...>
  local rotulo=$1 cb=$2; shift 2
  local r http tempo sig
  r=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 20 "$@")
  http=${r% *}; tempo=${r#* }
  case "$http" in
    200|201) sig="ok" ;; 504) sig="timeout: esperou e desistiu" ;;
    502) sig="o serviço respondeu com erro" ;; 503) sig="circuito ABERTO: nem chamou o serviço" ;; *) sig="" ;;
  esac
  printf "  %-4s HTTP %s em %5.2fs | circuito %-9s | %s\n" "$rotulo" "$http" "$tempo" "$(estado "$cb")" "$sig"
}

pagar()    { chamar "#$1" pagamento -X POST -H 'Content-Type: application/json' -d "$PAG" "$LOJA/api/loja/pagamentos"; }
frete()    { chamar "#$1" entrega "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2"; }
produtos() { chamar "#$1" catalogo "$LOJA/api/loja/produtos"; }

caos()     { curl -s -X PUT -H 'Content-Type: application/json' -d "$2" "$1/chaos" > /dev/null; echo "   sabotagem ligada em $1 -> $2"; }
sem_caos() { curl -s -X DELETE "$1/chaos" > /dev/null; }
aguardar() { local s=$1; while [ "$s" -gt 0 ]; do printf "\r   aguardando %2ss..." "$s"; sleep 1; s=$((s-1)); done; printf "\r   pronto.              \n"; }
titulo()   { echo; echo "========================================================================"; echo " $*"; echo "========================================================================"; }

garantir_fechado() { # garantir_fechado <cb> <url de uma chamada ok> [corpo POST]
  local i
  for i in $(seq 1 30); do
    case "$(estado "$1")" in
      CLOSED) return ;;
      HALF_OPEN) if [ -n "${3:-}" ]; then curl -s -o /dev/null -X POST -H 'Content-Type: application/json' -d "$3" "$2"; else curl -s -o /dev/null "$2"; fi ;;
      *) sleep 1 ;;
    esac
  done
}

cenario_pagamento() {
  titulo "Pagamento com TIMEOUT"
  sem_caos "$PAGAMENTO"; garantir_fechado pagamento "$LOJA/api/loja/pagamentos" "$PAG"

  echo; echo "1) Tudo normal"
  for i in 1 2; do pagar $i; done

  echo; echo "2) Pagamento trava por 60s (a loja desiste em 2s pelo timeout do Passo 1)"
  caos "$PAGAMENTO" '{"mode":"TIMEOUT","latencyMs":60000}'
  for i in 3 4 5 6 7 8 9 10; do pagar $i; done
  echo "   -> 5 timeouts seguidos ABRIRAM o circuito. Daí em diante: 503 em milissegundos."

  echo; echo "3) O ataque que travou a loja no Passo 1: 60 pagamentos de uma vez, com o circuito ABERTO"
  for i in $(seq 1 60); do curl -s -o /dev/null -X POST -H 'Content-Type: application/json' -d "$PAG" "$LOJA/api/loja/pagamentos" & done
  sleep 0.3
  chamar vitr catalogo "$LOJA/api/loja/produtos"
  echo "   -> A vitrine continua rápida: as 60 chamadas foram recusadas na hora, sem prender threads."
  wait

  echo; echo "4) Após 10s o circuito vai para HALF_OPEN e deixa passar 3 chamadas de teste"
  aguardar 11
  echo "   estado agora: $(estado pagamento)"
  echo "   O Pagamento AINDA está travado -> os 3 testes falham e o circuito REABRE:"
  for i in 11 12 13 14; do pagar $i; done

  echo; echo "5) Pagamento recuperado"
  sem_caos "$PAGAMENTO"; aguardar 11
  for i in 15 16 17 18; do pagar $i; done
  echo "   -> Os 3 testes em HALF_OPEN passaram e o circuito FECHOU."
}

cenario_entrega() {
  titulo "Entrega INTERMITENTE (70% das chamadas falham ao acaso)"
  sem_caos "$ENTREGA"; garantir_fechado entrega "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2"
  caos "$ENTREGA" '{"mode":"INTERMITTENT","failureRate":70}'
  echo; echo "30 cálculos de frete, um a cada 0,5s:"
  for i in $(seq 1 30); do frete $i; sleep 0.5; done
  echo "   -> Falhas soltas (502) não abrem o circuito: um sucesso no meio quebra a sequência."
  echo "      Só 5 falhas SEGUIDAS abrem o circuito."
  echo; echo "Ainda instável: após 10s aberto, o HALF_OPEN testa o serviço com 3 chamadas"
  [ "$(estado entrega)" = "OPEN" ] && aguardar 11
  for i in $(seq 31 38); do frete $i; sleep 0.5; done
  echo "   -> Com 70% de erro, os testes do HALF_OPEN podem falhar (reabre) ou passar (fecha)."
  echo; echo "Entrega estabilizada"
  sem_caos "$ENTREGA"
  [ "$(estado entrega)" = "OPEN" ] && aguardar 11
  for i in 39 40 41 42; do frete $i; done
}

cenario_catalogo() {
  titulo "Catálogo com ALTA LATÊNCIA (3s por resposta)"
  sem_caos "$CATALOGO"; garantir_fechado catalogo "$LOJA/api/loja/produtos"
  echo; echo "1) Tudo normal"; produtos 1
  echo; echo "2) Catálogo passa a responder em 3s (o limite de chamada LENTA é 2s)"
  caos "$CATALOGO" '{"mode":"LATENCY","latencyMs":3000}'
  for i in 2 3 4 5 6 7 8 9; do produtos $i; done
  echo "   -> As respostas chegaram (200), mas lentas. 5 lentas seguidas ABRIRAM o circuito."
  echo "      Sem fallback ainda, a vitrine passa a dar 503. No Passo 3 ela virá do cache."
  echo; echo "3) Latência normalizada"
  sem_caos "$CATALOGO"; aguardar 11
  for i in 10 11 12 13; do produtos $i; done
}

case "${1:-pagamento}" in
  pagamento) cenario_pagamento ;;
  entrega) cenario_entrega ;;
  catalogo) cenario_catalogo ;;
  todos) cenario_pagamento; cenario_entrega; cenario_catalogo ;;
  *) echo "Use: pagamento | entrega | catalogo | todos" ;;
esac
