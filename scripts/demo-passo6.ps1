# =============================================================================
#  PASSO 6 - APM: rastreamento distribuído com OpenTelemetry + Grafana Tempo
#
#  Faz algumas requisições na loja, busca o TRACE de cada uma no Tempo e mostra
#  a árvore de chamadas entre os serviços, com o tempo gasto em cada uma.
#
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo6.ps1 [normal|timeout|retry|todos]
# =============================================================================
param([string]$Cenario = "todos")

$LOJA      = if ($env:LOJA_URL)      { $env:LOJA_URL }      else { "http://localhost:8080" }
$PAGAMENTO = if ($env:PAGAMENTO_URL) { $env:PAGAMENTO_URL } else { "http://localhost:8082" }
$ENTREGA   = if ($env:ENTREGA_URL)   { $env:ENTREGA_URL }   else { "http://localhost:8083" }
$TEMPO     = if ($env:TEMPO_URL)     { $env:TEMPO_URL }     else { "http://localhost:3200" }
$GRAFANA   = if ($env:GRAFANA_URL)   { $env:GRAFANA_URL }   else { "http://localhost:3000" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$CHECKOUT = '{"produtoId":3,"quantidade":1,"cepDestino":"60160-230","metodoPagamento":"PIX"}'

function Titulo([string]$t) {
    Write-Host ""; Write-Host ("=" * 76) -ForegroundColor Cyan
    Write-Host " $t" -ForegroundColor Cyan; Write-Host ("=" * 76) -ForegroundColor Cyan
}
function Caos([string]$url, [string]$json) {
    Invoke-RestMethod -Method Put -Uri "$url/chaos" -ContentType "application/json" -Body $json | Out-Null
    Write-Host "   sabotagem ligada em $url -> $json"
}
function Sem-Caos([string]$url) { Invoke-RestMethod -Method Delete -Uri "$url/chaos" | Out-Null }
function Agora { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

function Ler-Json([string]$url) {
    $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 15
    return ([System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json)
}

# Procura no Tempo o trace mais recente de uma rota da loja (TraceQL)
function Buscar-Trace([string]$rota, [long]$desde) {
    $q = [uri]::EscapeDataString("{resource.service.name=`"loja-bff`" && span.http.route=`"$rota`"}")
    for ($t = 1; $t -le 10; $t++) {
        Start-Sleep -Seconds 2
        try {
            $res = Ler-Json "$TEMPO/api/search?q=$q&start=$desde&end=$((Agora) + 5)&limit=20"
            $traces = @($res.traces)
            if ($traces.Count -gt 0) {
                return ($traces | Sort-Object { [decimal]$_.startTimeUnixNano } -Descending | Select-Object -First 1).traceID
            }
        } catch {}
    }
    return $null
}

function Atributo($span, [string]$chave) {
    foreach ($a in @($span.attributes)) { if ($a.key -eq $chave) { return "$($a.value.stringValue)$($a.value.intValue)" } }
    return ""
}

# Baixa o trace do Tempo e imprime a árvore: serviço, operação, duração
function Mostrar-Trace([string]$traceId) {
    $t = Ler-Json "$TEMPO/api/traces/$traceId"
    $lotes = if ($t.batches) { @($t.batches) } else { @($t.resourceSpans) }
    $spans = @()
    foreach ($b in $lotes) {
        $servico = ""
        foreach ($a in @($b.resource.attributes)) { if ($a.key -eq "service.name") { $servico = $a.value.stringValue } }
        $escopos = if ($b.scopeSpans) { @($b.scopeSpans) } else { @($b.instrumentationLibrarySpans) }
        foreach ($s in $escopos) {
            foreach ($sp in @($s.spans)) {
                $ini = [decimal]$sp.startTimeUnixNano; $fim = [decimal]$sp.endTimeUnixNano
                $nome = $sp.name
                $destino = Atributo $sp "server.address"
                if ($sp.kind -eq "SPAN_KIND_CLIENT" -and $destino) { $nome = "$nome -> $destino" }
                $spans += [pscustomobject]@{
                    id = $sp.spanId; pai = $sp.parentSpanId; servico = $servico; nome = $nome
                    inicio = $ini; ms = [math]::Round(($fim - $ini) / 1e6)
                    erro = ($sp.status.code -eq "STATUS_CODE_ERROR"); status = Atributo $sp "http.response.status_code"
                }
            }
        }
    }
    $ids = @{}; foreach ($s in $spans) { $ids[$s.id] = $true }
    $raiz = $spans | Where-Object { -not $_.pai -or -not $ids.ContainsKey($_.pai) } | Sort-Object inicio

    function Imprimir($s, [int]$nivel) {
        $recuo = "   " + ("  " * $nivel)
        $texto = ("{0}{1,-18} {2}" -f $recuo, $s.servico, $s.nome)
        $cor = if ($s.erro) { "Red" } elseif ($s.ms -ge 1000) { "Yellow" } else { "Gray" }
        $sufixo = if ($s.status) { " [HTTP $($s.status)]" } else { "" }
        Write-Host ("{0,-74} {1,6} ms{2}" -f $texto, $s.ms, $sufixo) -ForegroundColor $cor
        foreach ($f in ($spans | Where-Object { $_.pai -eq $s.id } | Sort-Object inicio)) { Imprimir $f ($nivel + 1) }
    }
    foreach ($r in $raiz) { Imprimir $r 0 }

    $painel = '{"a":{"datasource":"tempo","queries":[{"refId":"A","datasource":{"type":"tempo","uid":"tempo"},"queryType":"traceql","query":"' + $traceId + '"}],"range":{"from":"now-1h","to":"now"}}}'
    Write-Host ""
    Write-Host "   Trace ID: $traceId"
    Write-Host ("   Ver no Grafana: {0}/explore?schemaVersion=1&orgId=1&panes={1}" -f $GRAFANA, [uri]::EscapeDataString($painel)) -ForegroundColor Cyan
}

# Espera até o trace conter spans de um serviço (spans que terminam tarde chegam depois)
function Aguardar-Servico([string]$traceId, [string]$servico, [int]$segundos) {
    Write-Host "   aguardando os spans do $servico chegarem ao Tempo (até ${segundos}s)..."
    for ($t = 0; $t -lt $segundos; $t += 2) {
        try {
            $json = (Invoke-WebRequest -Uri "$TEMPO/api/traces/$traceId" -UseBasicParsing -TimeoutSec 10).Content
            if ($json -match [regex]::Escape("`"$servico`"")) { return }
        } catch {}
        Start-Sleep -Seconds 2
    }
}

function Rodar([string]$rota, [scriptblock]$requisicao, [string]$esperarServico = "", [int]$segundos = 0) {
    $desde = (Agora) - 2
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    & $requisicao
    $sw.Stop()
    Write-Host ("   requisição respondida em {0:N2}s; buscando o trace no Tempo..." -f $sw.Elapsed.TotalSeconds)
    $id = Buscar-Trace $rota $desde
    if ($id -and $esperarServico) { Aguardar-Servico $id $esperarServico $segundos }
    if ($id) { Write-Host ""; Mostrar-Trace $id }
    else { Write-Host "   trace não encontrado no Tempo (confira: docker compose logs tempo)" -ForegroundColor Red }
}

# -----------------------------------------------------------------------------
function Verificar {
    try {
        $r = Invoke-WebRequest -Uri "$TEMPO/ready" -UseBasicParsing -TimeoutSec 5
        Write-Host "   [ok] Tempo no ar ($TEMPO)" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "   [erro] Tempo não respondeu em $TEMPO/ready. Rode: docker compose up -d --build  e aguarde ~30s." -ForegroundColor Red
        return $false
    }
}

function Cenario-Normal {
    Titulo "1) Checkout normal: a árvore mostra cada serviço chamado e quanto tempo levou"
    foreach ($s in @($PAGAMENTO, $ENTREGA)) { Sem-Caos $s }
    Rodar "/api/loja/checkout" { Invoke-RestMethod -Method Post -Uri "$LOJA/api/loja/checkout" -ContentType "application/json" -Body $CHECKOUT | Out-Null }
}

function Cenario-Timeout {
    Titulo "2) Checkout com o Pagamento travado: o trace mostra ONDE o tempo foi gasto"
    # 6s de trava: passa do timeout de 2s da loja, mas termina logo, para o span do Pagamento chegar ao Tempo
    Caos $PAGAMENTO '{"mode":"TIMEOUT","latencyMs":6000}'
    Rodar "/api/loja/checkout" { Invoke-RestMethod -Method Post -Uri "$LOJA/api/loja/checkout" -ContentType "application/json" -Body $CHECKOUT -TimeoutSec 30 | Out-Null } "pagamento-service" 20
    Sem-Caos $PAGAMENTO
    Write-Host "`n   -> A métrica dizia 'o checkout ficou lento'. O trace diz: catálogo e entrega levaram poucos ms;" -ForegroundColor Yellow
    Write-Host "      o resto foi esperando o Pagamento, que ficou 6s preso. A loja desistiu em 2s (timeout) e usou o fallback." -ForegroundColor Yellow
}

function Cenario-Retry {
    Titulo "3) Frete com a Entrega intermitente: o trace mostra as NOVAS TENTATIVAS do Retry"
    Caos $ENTREGA '{"mode":"INTERMITTENT","failureRate":60}'
    # repete até pegar uma chamada que precisou de retry (demorou mais de 80 ms)
    $achou = $false
    for ($i = 1; $i -le 15 -and -not $achou; $i++) {
        $desde = (Agora) - 2
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        Invoke-RestMethod -Uri "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2" | Out-Null
        $sw.Stop()
        if ($sw.Elapsed.TotalMilliseconds -gt 80) {
            $achou = $true
            Write-Host ("   chamada #{0} levou {1:N2}s (houve retry); buscando o trace no Tempo..." -f $i, $sw.Elapsed.TotalSeconds)
            $id = Buscar-Trace "/api/loja/frete" $desde
            if ($id) { Write-Host ""; Mostrar-Trace $id }
        }
        Start-Sleep -Milliseconds 300
    }
    Sem-Caos $ENTREGA
    if ($achou) { Write-Host "`n   -> Cada GET em vermelho foi uma tentativa que falhou; a seguinte foi o Retry." -ForegroundColor Yellow }
    else { Write-Host "   nenhuma chamada precisou de retry desta vez; rode o cenário de novo." }
}

if (-not (Verificar)) { exit 1 }
switch ($Cenario) {
    "normal"  { Cenario-Normal }
    "timeout" { Cenario-Timeout }
    "retry"   { Cenario-Retry }
    "todos"   { Cenario-Normal; Cenario-Timeout; Cenario-Retry }
    default   { Write-Host "Use: normal | timeout | retry | todos" }
}
