# =============================================================================
#  PASSO 4 - Métricas: Prometheus + Grafana
#
#  1) Confere se o Prometheus está coletando as métricas dos 4 serviços
#  2) Gera tráfego contínuo e liga/desliga falhas em fases (~3 minutos),
#     para o painel do Grafana mostrar os circuitos abrindo e fechando.
#
#  Deixe o Grafana aberto ao lado: http://localhost:3000  (admin / admin)
#
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo4.ps1 [verificar|roteiro]
# =============================================================================
param([string]$Comando = "roteiro")

$LOJA       = if ($env:LOJA_URL)       { $env:LOJA_URL }       else { "http://localhost:8080" }
$CATALOGO   = if ($env:CATALOGO_URL)   { $env:CATALOGO_URL }   else { "http://localhost:8081" }
$PAGAMENTO  = if ($env:PAGAMENTO_URL)  { $env:PAGAMENTO_URL }  else { "http://localhost:8082" }
$ENTREGA    = if ($env:ENTREGA_URL)    { $env:ENTREGA_URL }    else { "http://localhost:8083" }
$PROMETHEUS = if ($env:PROMETHEUS_URL) { $env:PROMETHEUS_URL } else { "http://localhost:9090" }
$GRAFANA    = if ($env:GRAFANA_URL)    { $env:GRAFANA_URL }    else { "http://localhost:3000" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http
[System.Net.ServicePointManager]::DefaultConnectionLimit = 200

function Titulo([string]$t) {
    Write-Host ""; Write-Host ("=" * 72) -ForegroundColor Cyan
    Write-Host " $t" -ForegroundColor Cyan; Write-Host ("=" * 72) -ForegroundColor Cyan
}
function Cor([string]$estado) {
    switch ($estado) { "CLOSED" { "Green" } "OPEN" { "Red" } "HALF_OPEN" { "Yellow" } default { "Gray" } }
}
function Caos([string]$url, [string]$json) {
    Invoke-RestMethod -Method Put -Uri "$url/chaos" -ContentType "application/json" -Body $json | Out-Null
    Write-Host "   sabotagem ligada em $url -> $json" -ForegroundColor DarkYellow
}
function Sem-Caos([string]$url) { Invoke-RestMethod -Method Delete -Uri "$url/chaos" | Out-Null }

# -----------------------------------------------------------------------------
function Verificar {
    Titulo "Verificando o monitoramento"
    $ok = $true

    # 1) A loja expõe as métricas do Resilience4j?
    try {
        $metricas = (Invoke-WebRequest -Uri "$LOJA/actuator/prometheus" -UseBasicParsing -TimeoutSec 10).Content
        $linhas = ($metricas -split "`n" | Where-Object { $_ -like "resilience4j_circuitbreaker_state*" }).Count
        Write-Host "   [ok] loja-bff expõe /actuator/prometheus ($linhas séries de resilience4j_circuitbreaker_state)" -ForegroundColor Green
    } catch {
        Write-Host "   [erro] loja-bff não respondeu em $LOJA/actuator/prometheus" -ForegroundColor Red; $ok = $false
    }

    # 2) O Prometheus está coletando os 4 alvos?
    try {
        $alvos = (Invoke-RestMethod -Uri "$PROMETHEUS/api/v1/targets" -TimeoutSec 10).data.activeTargets
        foreach ($a in $alvos) {
            $cor = if ($a.health -eq "up") { "Green" } else { "Red" }
            Write-Host ("   [{0}] Prometheus -> {1}" -f $a.health, $a.labels.instance) -ForegroundColor $cor
            if ($a.health -ne "up") { $ok = $false }
        }
    } catch {
        Write-Host "   [erro] Prometheus não respondeu em $PROMETHEUS" -ForegroundColor Red; $ok = $false
    }

    # 3) O Grafana está no ar?
    try {
        $saude = Invoke-RestMethod -Uri "$GRAFANA/api/health" -TimeoutSec 10
        Write-Host "   [ok] Grafana no ar (versão $($saude.version)) -> $GRAFANA  (admin / admin)" -ForegroundColor Green
    } catch {
        Write-Host "   [erro] Grafana não respondeu em $GRAFANA" -ForegroundColor Red; $ok = $false
    }

    if (-not $ok) {
        Write-Host "`n   Algo não está de pé. Rode: docker compose up -d --build   e aguarde ~30s." -ForegroundColor Red
    }
    return $ok
}

# -----------------------------------------------------------------------------
# Tráfego contínuo: a cada 0,5s dispara vitrine, frete e pagamento sem esperar a resposta
$script:cliente = New-Object System.Net.Http.HttpClient
$script:cliente.Timeout = [TimeSpan]::FromSeconds(30)
$script:n = 0
$PAG = '{"pedidoId":"PED-TRF","valor":89.90,"metodo":"CARTAO"}'

function Disparar {
    $script:n++
    [void]$script:cliente.GetAsync("$LOJA/api/loja/produtos")
    [void]$script:cliente.GetAsync("$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=1.5")
    $corpo = New-Object System.Net.Http.StringContent($PAG, [System.Text.Encoding]::UTF8, "application/json")
    [void]$script:cliente.PostAsync("$LOJA/api/loja/pagamentos", $corpo)
}

function Estados {
    try {
        $cbs = (Invoke-RestMethod -Uri "$LOJA/actuator/circuitbreakers" -TimeoutSec 5).circuitBreakers
        foreach ($nome in @("catalogo", "pagamento", "entrega")) {
            $e = $cbs.$nome.state
            Write-Host ("{0}=" -f $nome) -NoNewline
            Write-Host ("{0,-9} " -f $e) -ForegroundColor (Cor $e) -NoNewline
        }
    } catch { Write-Host "(sem resposta do actuator) " -NoNewline }
}

# Mantém o tráfego por N segundos, mostrando o estado dos circuitos a cada 5s
function Fase([int]$segundos) {
    $fim = (Get-Date).AddSeconds($segundos)
    $proximo = Get-Date
    while ((Get-Date) -lt $fim) {
        Disparar
        if ((Get-Date) -ge $proximo) {
            $restante = [int]($fim - (Get-Date)).TotalSeconds
            Write-Host ("   [{0,3}s] " -f $restante) -NoNewline; Estados; Write-Host ""
            $proximo = (Get-Date).AddSeconds(5)
        }
        Start-Sleep -Milliseconds 500
    }
}

function Roteiro {
    if (-not (Verificar)) { return }
    Write-Host "`nAbra o painel no navegador: $GRAFANA  (atualiza a cada 5s)" -ForegroundColor Cyan
    Write-Host "O roteiro leva ~3 minutos. Ctrl+C interrompe (depois rode o script de novo para limpar as falhas)."
    foreach ($s in @($CATALOGO, $PAGAMENTO, $ENTREGA)) { Sem-Caos $s }

    try {
        Titulo "Fase 1 (30s): tudo normal"
        Fase 30

        Titulo "Fase 2 (40s): Pagamento com TIMEOUT"
        Caos $PAGAMENTO '{"mode":"TIMEOUT","latencyMs":60000}'
        Write-Host "   No Grafana: 'pagamento' vai para OPEN, a latência média cai e os fallbacks sobem"
        Fase 40

        Titulo "Fase 3 (40s): Pagamento recuperado, Entrega INTERMITENTE (60%)"
        Sem-Caos $PAGAMENTO
        Caos $ENTREGA '{"mode":"INTERMITTENT","failureRate":60}'
        Write-Host "   No Grafana: 'pagamento' passa por HALF_OPEN e fecha; 'entrega' oscila entre os estados"
        Fase 40

        Titulo "Fase 4 (40s): Entrega estável, Catálogo com ALTA LATÊNCIA (3s)"
        Sem-Caos $ENTREGA
        Caos $CATALOGO '{"mode":"LATENCY","latencyMs":3000}'
        Write-Host "   No Grafana: a taxa de chamadas lentas do 'catalogo' chega a 100% e o circuito abre"
        Fase 40

        Titulo "Fase 5 (30s): tudo normal de novo"
        Sem-Caos $CATALOGO
        Write-Host "   No Grafana: todos os circuitos voltam a CLOSED"
        Fase 30
    } finally {
        foreach ($s in @($CATALOGO, $PAGAMENTO, $ENTREGA)) { try { Sem-Caos $s } catch {} }
        $script:cliente.Dispose()
    }
    Write-Host ("`nFim do roteiro: {0} rodadas de tráfego ({1} requisições)." -f $script:n, ($script:n * 3)) -ForegroundColor Green
    Write-Host "No Grafana, ajuste o intervalo para 'Last 5 minutes' para ver o roteiro inteiro."
}

switch ($Comando) {
    "verificar" { Verificar | Out-Null }
    "roteiro"   { Roteiro }
    default     { Write-Host "Use: verificar | roteiro" }
}
