#!/usr/bin/env bash
# =============================================================================
#  PASSO 3 - Fallback: o usuário recebe uma resposta útil em vez do erro
#  Uso: ./scripts/demo-passo3.sh [pagamento|entrega|catalogo|checkout|todos]
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
CATALOGO=${CATALOGO_URL:-http://localhost:8081}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}
ENTREGA=${ENTREGA_URL:-http://localhost:8083}
PAG='{"pedidoId":"PED-1","valor":100,"metodo":"PIX"}'
CHECKOUT='{"produtoId":3,"quantidade":1,"cepDestino":"60160-230","metodoPagamento":"PIX"}'
RESP=$(mktemp)
trap 'rm -f "$RESP"' EXIT

campo()    { grep -o "\"$1\" *: *\"[^\"]*\"" "$RESP" | head -1 | sed 's/.*: *"\(.*\)"$/\1/'; }
campo_nr() { grep -o "\"$1\" *: *[0-9.a-z]*" "$RESP" | head -1 | sed 's/.*: *//'; }

estado() {
  curl -s --max-time 5 "$LOJA/actuator/circuitbreakers" | tr -d ' \n' \
    | grep -o "\"$1\":{[^}]*\"state\":\"[A-Z_]*\"" | grep -o '"state":"[A-Z_]*"' | cut -d'"' -f4
}

chamar() { # chamar <rotulo> <tipo-resumo> <curl args...>
  local rotulo=$1 tipo=$2; shift 2
  local r http tempo info
  r=$(curl -s -o "$RESP" -w '%{http_code} %{time_total}' --max-time 20 "$@")
  http=${r% *}; tempo=${r#* }
  case "$tipo" in
    pagamento) info="status=$(campo status)" ;;
    frete)     info="frete R\$ $(campo_nr valor) em $(campo_nr prazoDias) dias ($(campo transportadora))" ;;
    produtos)  info="$(grep -o '"id" *: *[0-9]*' "$RESP" | wc -l | tr -d ' ') produto(s) na vitrine" ;;
  esac
  printf "  %-4s HTTP %s em %5.2fs | circuito %-9s | fallback=%-5s | %s\n" \
    "$rotulo" "$http" "$tempo" "$(campo estadoCircuitBreaker)" "$(campo_nr fallback)" "$info"
}

pagar()    { chamar "#$1" pagamento -X POST -H 'Content-Type: application/json' -d "$PAG" "$LOJA/api/loja/pagamentos"; }
frete()    { chamar "#$1" frete "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2"; }
produtos() { chamar "#$1" produtos "$LOJA/api/loja/produtos"; }

caos()     { curl -s -X PUT -H 'Content-Type: application/json' -d "$2" "$1/chaos" > /dev/null; echo "   sabotagem ligada em $1 -> $2"; }
sem_caos() { curl -s -X DELETE "$1/chaos" > /dev/null; }
aguardar() { local s=$1; while [ "$s" -gt 0 ]; do printf "\r   aguardando %2ss..." "$s"; sleep 1; s=$((s-1)); done; printf "\r   pronto.              \n"; }
titulo()   { echo; echo "========================================================================"; echo " $*"; echo "========================================================================"; }
pendentes(){ curl -s "$LOJA/api/loja/pagamentos/pendentes" | grep -o '"transacaoId"' | wc -l | tr -d ' '; }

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

cenario_pagamento() {
  titulo "Pagamento com TIMEOUT -> fallback: pagamento PENDENTE"
  sem_caos "$PAGAMENTO"; garantir_fechado pagamento "$LOJA/api/loja/pagamentos" "$PAG"
  local antes depois; antes=$(pendentes)
  echo; echo "1) Tudo normal"; for i in 1 2; do pagar $i; done
  echo; echo "2) Pagamento trava por 60s"
  caos "$PAGAMENTO" '{"mode":"TIMEOUT","latencyMs":60000}'
  for i in 3 4 5 6 7 8 9; do pagar $i; done
  echo "   -> No Passo 2 eram 504/503. Agora: HTTP 200 com o pagamento PENDENTE."
  echo "      As 5 primeiras ainda esperam o timeout (~2s); com o circuito aberto, o fallback responde na hora."
  depois=$(pendentes)
  echo; echo "3) Fila de pendentes (GET /api/loja/pagamentos/pendentes): $((depois - antes)) pagamento(s) novo(s), nenhum pedido perdido"
  echo; echo "4) Pagamento recuperado"
  sem_caos "$PAGAMENTO"; aguardar 11
  for i in 10 11 12 13; do pagar $i; done
}

cenario_entrega() {
  titulo "Entrega INTERMITENTE (50% de erro) -> fallback: frete estimado"
  sem_caos "$ENTREGA"; garantir_fechado entrega "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2"
  caos "$ENTREGA" '{"mode":"INTERMITTENT","failureRate":50}'
  echo; echo "20 cálculos de frete, um a cada 0,5s:"
  for i in $(seq 1 20); do frete $i; sleep 0.5; done
  echo "   -> No Passo 2 as falhas eram 502/503. Agora toda chamada responde 200:"
  echo "      frete real (fallback=false) quando o serviço responde, tabela de contingência (fallback=true) quando falha."
  echo; echo "Ainda instável: se o circuito abriu, após 10s o HALF_OPEN testa o serviço com 3 chamadas"
  [ "$(estado entrega)" = "OPEN" ] && aguardar 11
  for i in $(seq 21 26); do frete $i; sleep 0.5; done
  echo; echo "Entrega estabilizada"
  sem_caos "$ENTREGA"
  [ "$(estado entrega)" = "OPEN" ] && aguardar 11
  for i in 27 28 29 30; do frete $i; done
}

cenario_catalogo() {
  titulo "Catálogo com ALTA LATÊNCIA (3s) -> fallback: vitrine do cache"
  sem_caos "$CATALOGO"; garantir_fechado catalogo "$LOJA/api/loja/produtos"
  echo; echo "1) Tudo normal (esta resposta alimenta o cache da loja)"; produtos 1
  echo; echo "2) Catálogo passa a responder em 3s"
  caos "$CATALOGO" '{"mode":"LATENCY","latencyMs":3000}'
  for i in 2 3 4 5 6 7 8 9; do produtos $i; done
  echo "   -> As 5 lentas vieram do próprio serviço (fallback=false). Com o circuito aberto,"
  echo "      a vitrine passou a vir do cache, instantânea, em vez do 503 do Passo 2."
  echo; echo "3) Latência normalizada"
  sem_caos "$CATALOGO"; aguardar 11
  for i in 10 11 12 13; do produtos $i; done
}

cenario_checkout() {
  titulo "Checkout com Pagamento e Entrega fora -> pedido em MODO DEGRADADO"
  for s in "$CATALOGO" "$PAGAMENTO" "$ENTREGA"; do sem_caos "$s"; done
  curl -s -o /dev/null "$LOJA/api/loja/produtos"   # garante o produto no cache
  echo; echo "1) Checkout normal"
  curl -s -o "$RESP" -X POST -H 'Content-Type: application/json' -d "$CHECKOUT" "$LOJA/api/loja/checkout"
  echo "   pedido $(campo pedidoId): status=$(campo status) modoDegradado=$(campo_nr modoDegradado) total=R\$ $(campo_nr total)"
  echo; echo "2) Pagamento travado e Entrega fora do ar"
  caos "$PAGAMENTO" '{"mode":"TIMEOUT","latencyMs":60000}'
  caos "$ENTREGA" '{"mode":"ERROR"}'
  local t
  t=$(curl -s -o "$RESP" -w '%{time_total}' --max-time 20 -X POST -H 'Content-Type: application/json' -d "$CHECKOUT" "$LOJA/api/loja/checkout")
  echo "   pedido $(campo pedidoId) em ${t}s: status=$(campo status) modoDegradado=$(campo_nr modoDegradado) total=R\$ $(campo_nr total)"
  echo "   avisos:"
  grep -o '"avisos" *: *\[[^]]*\]' "$RESP" | sed 's/^"avisos" *: *\[//; s/\]$//' | sed 's/","/"\n"/g' | sed 's/^"/     - /; s/"$//'
  echo "   -> Com dois serviços com problema, o pedido foi aceito: frete estimado e pagamento PENDENTE."
  for s in "$PAGAMENTO" "$ENTREGA"; do sem_caos "$s"; done
}

case "${1:-pagamento}" in
  pagamento) cenario_pagamento ;;
  entrega) cenario_entrega ;;
  catalogo) cenario_catalogo ;;
  checkout) cenario_checkout ;;
  todos) cenario_pagamento; cenario_entrega; cenario_catalogo; cenario_checkout ;;
  *) echo "Use: pagamento | entrega | catalogo | checkout | todos" ;;
esac
