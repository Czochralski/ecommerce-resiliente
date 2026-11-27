#!/usr/bin/env bash
# =============================================================================
#  PASSO 4 - Métricas: Prometheus + Grafana
#
#  1) Confere se o Prometheus está coletando as métricas dos 4 serviços
#  2) Gera tráfego contínuo e liga/desliga falhas em fases (~3 minutos),
#     para o painel do Grafana mostrar os circuitos abrindo e fechando.
#
#  Deixe o Grafana aberto ao lado: http://localhost:3000  (admin / admin)
#
#  Uso: ./scripts/demo-passo4.sh [verificar|roteiro]
# =============================================================================
set -u
export LC_ALL=C
LOJA=${LOJA_URL:-http://localhost:8080}
CATALOGO=${CATALOGO_URL:-http://localhost:8081}
PAGAMENTO=${PAGAMENTO_URL:-http://localhost:8082}
ENTREGA=${ENTREGA_URL:-http://localhost:8083}
PROMETHEUS=${PROMETHEUS_URL:-http://localhost:9090}
GRAFANA=${GRAFANA_URL:-http://localhost:3000}
PAG='{"pedidoId":"PED-TRF","valor":89.90,"metodo":"CARTAO"}'

titulo()   { echo; echo "========================================================================"; echo " $*"; echo "========================================================================"; }
caos()     { curl -s -X PUT -H 'Content-Type: application/json' -d "$2" "$1/chaos" > /dev/null; echo "   sabotagem ligada em $1 -> $2"; }
sem_caos() { curl -s -X DELETE "$1/chaos" > /dev/null; }

estado() {
  curl -s --max-time 5 "$LOJA/actuator/circuitbreakers" | tr -d ' \n' \
    | grep -o "\"$1\":{[^}]*\"state\":\"[A-Z_]*\"" | grep -o '"state":"[A-Z_]*"' | cut -d'"' -f4
}

verificar() {
  titulo "Verificando o monitoramento"
  local ok=0 linhas alvos
  if linhas=$(curl -sf --max-time 10 "$LOJA/actuator/prometheus" | grep -c '^resilience4j_circuitbreaker_state'); then
    echo "   [ok] loja-bff expõe /actuator/prometheus ($linhas séries de resilience4j_circuitbreaker_state)"
  else
    echo "   [erro] loja-bff não respondeu em $LOJA/actuator/prometheus"; ok=1
  fi
  if alvos=$(curl -sf --max-time 10 "$PROMETHEUS/api/v1/targets"); then
    echo "$alvos" | tr -d '\n' | grep -o '"instance":"[^"]*"[^}]*}[^}]*"health":"[a-z]*"' \
      | sed 's/"instance":"\([^"]*\)".*"health":"\([a-z]*\)"/   [\2] Prometheus -> \1/'
    echo "$alvos" | grep -q '"health":"down"' && ok=1
  else
    echo "   [erro] Prometheus não respondeu em $PROMETHEUS"; ok=1
  fi
  if curl -sf --max-time 10 "$GRAFANA/api/health" > /dev/null; then
    echo "   [ok] Grafana no ar -> $GRAFANA  (admin / admin)"
  else
    echo "   [erro] Grafana não respondeu em $GRAFANA"; ok=1
  fi
  [ $ok -ne 0 ] && echo && echo "   Algo não está de pé. Rode: docker compose up -d --build   e aguarde ~30s."
  return $ok
}

disparar() {
  curl -s -o /dev/null --max-time 30 "$LOJA/api/loja/produtos" &
  curl -s -o /dev/null --max-time 30 "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=1.5" &
  curl -s -o /dev/null --max-time 30 -X POST -H 'Content-Type: application/json' -d "$PAG" "$LOJA/api/loja/pagamentos" &
}

fase() { # fase <segundos>
  local fim=$(( $(date +%s) + $1 )) proximo=0 agora
  while [ "$(date +%s)" -lt "$fim" ]; do
    disparar
    agora=$(date +%s)
    if [ "$agora" -ge "$proximo" ]; then
      printf "   [%3ss] catalogo=%-9s pagamento=%-9s entrega=%-9s\n" "$((fim - agora))" "$(estado catalogo)" "$(estado pagamento)" "$(estado entrega)"
      proximo=$((agora + 5))
    fi
    sleep 0.5
  done
}

limpar() { for s in "$CATALOGO" "$PAGAMENTO" "$ENTREGA"; do sem_caos "$s"; done; }

roteiro() {
  verificar || return
  echo; echo "Abra o painel no navegador: $GRAFANA  (atualiza a cada 5s)"
  echo "O roteiro leva ~3 minutos. Ctrl+C interrompe e desliga as falhas."
  trap 'limpar; exit' INT
  limpar
  titulo "Fase 1 (30s): tudo normal"; fase 30
  titulo "Fase 2 (40s): Pagamento com TIMEOUT"
  caos "$PAGAMENTO" '{"mode":"TIMEOUT","latencyMs":60000}'
  echo "   No Grafana: 'pagamento' vai para OPEN, a latência média cai e os fallbacks sobem"; fase 40
  titulo "Fase 3 (40s): Pagamento recuperado, Entrega INTERMITENTE (60%)"
  sem_caos "$PAGAMENTO"; caos "$ENTREGA" '{"mode":"INTERMITTENT","failureRate":60}'
  echo "   No Grafana: 'pagamento' passa por HALF_OPEN e fecha; 'entrega' oscila entre os estados"; fase 40
  titulo "Fase 4 (40s): Entrega estável, Catálogo com ALTA LATÊNCIA (3s)"
  sem_caos "$ENTREGA"; caos "$CATALOGO" '{"mode":"LATENCY","latencyMs":3000}'
  echo "   No Grafana: a taxa de chamadas lentas do 'catalogo' chega a 100% e o circuito abre"; fase 40
  titulo "Fase 5 (30s): tudo normal de novo"
  sem_caos "$CATALOGO"; echo "   No Grafana: todos os circuitos voltam a CLOSED"; fase 30
  limpar; wait
  echo; echo "Fim do roteiro. No Grafana, ajuste o intervalo para 'Last 5 minutes' para ver o roteiro inteiro."
}

case "${1:-roteiro}" in
  verificar) verificar ;;
  roteiro) roteiro ;;
  *) echo "Use: verificar | roteiro" ;;
esac
