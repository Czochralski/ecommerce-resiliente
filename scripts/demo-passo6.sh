#!/usr/bin/env bash
# =============================================================================
#  PASSO 6 - APM: rastreamento distribuído com OpenTelemetry + Grafana Tempo
#
#  Faz requisições na loja e busca o TRACE de cada uma no Tempo.
#  Com o jq instalado, mostra os spans (serviço, operação, duração) no terminal;
#  sem ele, mostra o Trace ID para abrir no Grafana (Explore -> Tempo).
#
#  Uso: ./scripts/demo-passo6.sh [normal|timeout|retry|todos]
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}
ENTREGA=${ENTREGA_URL:-http://localhost:8083}
TEMPO=${TEMPO_URL:-http://localhost:3200}
CHECKOUT='{"produtoId":3,"quantidade":1,"cepDestino":"60160-230","metodoPagamento":"PIX"}'

titulo()   { echo; echo "============================================================================"; echo " $*"; echo "============================================================================"; }
caos()     { curl -s -X PUT -H 'Content-Type: application/json' -d "$2" "$1/chaos" > /dev/null; echo "   sabotagem ligada em $1 -> $2"; }
sem_caos() { curl -s -X DELETE "$1/chaos" > /dev/null; }

buscar_trace() { # buscar_trace <rota> <desde (unix)>  -> imprime o traceID mais recente
  local q t res
  q=$(printf '{resource.service.name="loja-bff" && span.http.route="%s"}' "$1" | sed 's/ /%20/g; s/{/%7B/g; s/}/%7D/g; s/"/%22/g; s/&/%26/g; s/=/%3D/g')
  for t in 1 2 3 4 5 6 7 8 9 10; do
    sleep 2
    res=$(curl -s --max-time 10 "$TEMPO/api/search?q=$q&start=$2&end=$(( $(date +%s) + 5 ))&limit=20")
    if echo "$res" | grep -q '"traceID"'; then
      if command -v jq > /dev/null; then
        echo "$res" | jq -r '.traces | sort_by(.startTimeUnixNano | tonumber) | last | .traceID'
      else
        echo "$res" | grep -o '"traceID" *: *"[^"]*"' | head -1 | sed 's/.*"\([^"]*\)"$/\1/'
      fi
      return
    fi
  done
}

mostrar_trace() { # mostrar_trace <traceID>
  echo "   Trace ID: $1"
  if command -v jq > /dev/null; then
    curl -s "$TEMPO/api/traces/$1" | jq -r '
      (.batches // .resourceSpans)[] as $b
      | ($b.resource.attributes[] | select(.key=="service.name") | .value.stringValue) as $svc
      | ($b.scopeSpans // $b.instrumentationLibrarySpans)[].spans[]
      | [(.startTimeUnixNano|tonumber), $svc, .name,
         ((([.attributes[]? | select(.key=="server.address") | .value.stringValue] | first) // "") ),
         (((.endTimeUnixNano|tonumber) - (.startTimeUnixNano|tonumber)) / 1e6 | floor),
         (if .status.code == "STATUS_CODE_ERROR" then "ERRO" else "" end)]
      | @tsv' | sort -n | awk -F'\t' '{ dest = ($4 != "") ? " -> " $4 : ""; printf "   %-18s %-45s %6d ms %s\n", $2, $3 dest, $5, $6 }'
  else
    echo "   (instale o jq para ver os spans aqui; ou abra o Grafana: Explore -> Tempo -> cole o Trace ID)"
  fi
}

aguardar_servico() { # aguardar_servico <traceID> <serviço> <segundos>: spans que terminam tarde chegam depois
  local t=0
  echo "   aguardando os spans do $2 chegarem ao Tempo (até ${3}s)..."
  while [ $t -lt "$3" ]; do
    curl -s --max-time 10 "$TEMPO/api/traces/$1" | grep -q "\"$2\"" && return
    sleep 2; t=$((t + 2))
  done
}

rodar() { # rodar <rota> <curl args...>   (ESPERAR_SERVICO=<nome> faz esperar os spans desse serviço)
  local rota=$1 desde id t; shift
  desde=$(( $(date +%s) - 2 ))
  t=$(curl -s -o /dev/null -w '%{time_total}' --max-time 30 "$@")
  echo "   requisição respondida em ${t}s; buscando o trace no Tempo..."
  id=$(buscar_trace "$rota" "$desde")
  if [ -n "$id" ] && [ -n "${ESPERAR_SERVICO:-}" ]; then aguardar_servico "$id" "$ESPERAR_SERVICO" 20; fi
  if [ -n "$id" ]; then echo; mostrar_trace "$id"; else echo "   trace não encontrado (confira: docker compose logs tempo)"; fi
}

cenario_normal() {
  titulo "1) Checkout normal: cada serviço chamado e quanto tempo levou"
  sem_caos "$PAGAMENTO"; sem_caos "$ENTREGA"
  rodar /api/loja/checkout -X POST -H 'Content-Type: application/json' -d "$CHECKOUT" "$LOJA/api/loja/checkout"
}

cenario_timeout() {
  titulo "2) Checkout com o Pagamento travado: o trace mostra ONDE o tempo foi gasto"
  # 6s de trava: passa do timeout de 2s da loja, mas termina logo, para o span do Pagamento chegar ao Tempo
  caos "$PAGAMENTO" '{"mode":"TIMEOUT","latencyMs":6000}'
  ESPERAR_SERVICO=pagamento-service rodar /api/loja/checkout -X POST -H 'Content-Type: application/json' -d "$CHECKOUT" "$LOJA/api/loja/checkout"
  sem_caos "$PAGAMENTO"
  echo; echo "   -> A métrica dizia 'o checkout ficou lento'. O trace diz: catálogo e entrega levaram poucos ms;"
  echo "      o resto foi esperando o Pagamento, que ficou 6s preso. A loja desistiu em 2s (timeout) e usou o fallback."
}

cenario_retry() {
  titulo "3) Frete com a Entrega intermitente: o trace mostra as NOVAS TENTATIVAS do Retry"
  caos "$ENTREGA" '{"mode":"INTERMITTENT","failureRate":60}'
  local i t ms desde id achou=0
  for i in $(seq 1 15); do
    desde=$(( $(date +%s) - 2 ))
    t=$(curl -s -o /dev/null -w '%{time_total}' "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2")
    ms=$(awk -v t="$t" 'BEGIN{printf "%d", t*1000}')
    if [ "$ms" -gt 80 ]; then
      achou=1
      echo "   chamada #$i levou ${t}s (houve retry); buscando o trace no Tempo..."
      id=$(buscar_trace /api/loja/frete "$desde")
      [ -n "$id" ] && { echo; mostrar_trace "$id"; }
      break
    fi
    sleep 0.3
  done
  sem_caos "$ENTREGA"
  if [ $achou -eq 1 ]; then echo; echo "   -> Cada GET com ERRO foi uma tentativa que falhou; a seguinte foi o Retry."
  else echo "   nenhuma chamada precisou de retry desta vez; rode o cenário de novo."; fi
}

if ! curl -sf --max-time 5 "$TEMPO/ready" > /dev/null; then
  echo "[erro] Tempo não respondeu em $TEMPO/ready. Rode: docker compose up -d --build  e aguarde ~30s."; exit 1
fi
case "${1:-todos}" in
  normal) cenario_normal ;;
  timeout) cenario_timeout ;;
  retry) cenario_retry ;;
  todos) cenario_normal; cenario_timeout; cenario_retry ;;
  *) echo "Use: normal | timeout | retry | todos" ;;
esac
