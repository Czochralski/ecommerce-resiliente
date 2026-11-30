# =============================================================================
#  PASSO 5 - Retry e Bulkhead
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo5.ps1 [retry|bulkhead|todos]
# =============================================================================
param([string]$Cenario = "todos")

$LOJA      = if ($env:LOJA_URL)      { $env:LOJA_URL }      else { "http://localhost:8080" }
$PAGAMENTO = if ($env:PAGAMENTO_URL) { $env:PAGAMENTO_URL } else { "http://localhost:8082" }
$ENTREGA   = if ($env:ENTREGA_URL)   { $env:ENTREGA_URL }   else { "http://localhost:8083" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http
[System.Net.ServicePointManager]::DefaultConnectionLimit = 200

$PAG = '{"pedidoId":"PED-1","valor":100,"metodo":"PIX"}'

function Titulo([string]$t) {
    Write-Host ""; Write-Host ("=" * 72) -ForegroundColor Cyan
    Write-Host " $t" -ForegroundColor Cyan; Write-Host ("=" * 72) -ForegroundColor Cyan
}
function Caos([string]$url, [string]$json) {
    Invoke-RestMethod -Method Put -Uri "$url/chaos" -ContentType "application/json" -Body $json | Out-Null
    Write-Host "   sabotagem ligada em $url -> $json"
}
function Sem-Caos([string]$url) { Invoke-RestMethod -Method Delete -Uri "$url/chaos" | Out-Null }

# Requisição com a resposta lida como UTF-8 (o PowerShell 5.1 erra os acentos sem isso)
function Requisitar([string]$metodo, [string]$url, [string]$corpo = $null) {
    if ($corpo) { $r = Invoke-WebRequest -Method $metodo -Uri $url -Body $corpo -ContentType "application/json" -UseBasicParsing -TimeoutSec 30 }
    else        { $r = Invoke-WebRequest -Method $metodo -Uri $url -UseBasicParsing -TimeoutSec 30 }
    return ([System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json)
}

function Estado([string]$cb) {
    try { return (Invoke-RestMethod -Uri "$LOJA/actuator/circuitbreakers" -TimeoutSec 5).circuitBreakers.$cb.state }
    catch { return "?" }
}

# Valor de uma métrica do Actuator (ex.: resilience4j.retry.calls com name=entrega e kind=...)
function Metrica([string]$nome, [string[]]$tags) {
    $q = ($tags | ForEach-Object { "tag=$_" }) -join "&"
    try { return [double]((Invoke-RestMethod -Uri "$LOJA/actuator/metrics/$nome`?$q" -TimeoutSec 5).measurements[0].value) }
    catch { return 0 }
}
function Retry-Contadores {
    $c = @{}
    foreach ($k in @("successful_without_retry", "successful_with_retry", "failed_with_retry", "failed_without_retry")) {
        $c[$k] = Metrica "resilience4j.retry.calls" @("name:entrega", "kind:$k")
    }
    return $c
}

function Garantir-Fechado([string]$cb, [scriptblock]$chamadaOk) {
    for ($i = 0; $i -lt 30 -and (Estado $cb) -ne "CLOSED"; $i++) {
        if ((Estado $cb) -eq "HALF_OPEN") { try { & $chamadaOk | Out-Null } catch {} } else { Start-Sleep -Seconds 1 }
    }
}

# -----------------------------------------------------------------------------
function Cenario-Retry {
    Titulo "RETRY - Entrega intermitente (50% de erro), até 3 tentativas por chamada"
    Sem-Caos $ENTREGA
    Garantir-Fechado "entrega" { Invoke-RestMethod -Uri "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2" }
    $antes = Retry-Contadores

    Caos $ENTREGA '{"mode":"INTERMITTENT","failureRate":50}'
    Write-Host "`n20 cálculos de frete, um a cada 0,5s:"
    $reais = 0; $estimados = 0
    for ($i = 1; $i -le 20; $i++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Requisitar "GET" "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2"
        $sw.Stop()
        if ($r.fallback) { $estimados++ } else { $reais++ }
        $cor = if ($r.fallback) { "Magenta" } else { "Gray" }
        Write-Host ("  #{0,-3} {1,5:N2}s | circuito {2,-9} | fallback={3,-5} | frete R$ {4} ({5})" -f $i, $sw.Elapsed.TotalSeconds, $r.estadoCircuitBreaker, "$($r.fallback)".ToLower(), $r.dados.valor, $r.dados.transportadora) -ForegroundColor $cor
        Start-Sleep -Milliseconds 500
    }
    Sem-Caos $ENTREGA

    $depois = Retry-Contadores
    $d = @{}; foreach ($k in $antes.Keys) { $d[$k] = [int]($depois[$k] - $antes[$k]) }
    Write-Host "`nO que o Retry fez (métrica resilience4j_retry_calls_total):"
    Write-Host ("   deram certo de primeira ........................ {0}" -f $d["successful_without_retry"])
    Write-Host ("   falharam, mas o retry SALVOU ................... {0}" -f $d["successful_with_retry"]) -ForegroundColor Green
    Write-Host ("   falharam mesmo após as tentativas (fallback) ... {0}" -f ($d["failed_with_retry"] + $d["failed_without_retry"])) -ForegroundColor Magenta
    Write-Host ("`n   Resultado: {0} fretes reais e {1} estimados." -f $reais, $estimados)
    Write-Host "   -> No Passo 3, com 50% de erro, cerca de metade virava frete estimado." -ForegroundColor Yellow
    Write-Host "      Com 3 tentativas, só falha se as 3 falharem: 0,5 x 0,5 x 0,5 = 12,5%." -ForegroundColor Yellow
}

function Cenario-Bulkhead {
    Titulo "BULKHEAD - Pagamento lento (1,5s), 12 pagamentos ao mesmo tempo"
    Sem-Caos $PAGAMENTO
    Garantir-Fechado "pagamento" { Invoke-RestMethod -Method Post -Uri "$LOJA/api/loja/pagamentos" -ContentType "application/json" -Body $PAG }

    Write-Host "`nO Pagamento passa a demorar 1,5s (abaixo do timeout de 2s: as chamadas DÃO CERTO, só são lentas)"
    Caos $PAGAMENTO '{"mode":"LATENCY","latencyMs":1500}'

    Write-Host "`n12 clientes pagam ao mesmo tempo (o bulkhead deixa só 3 em andamento):"
    $cliente = New-Object System.Net.Http.HttpClient
    $cliente.Timeout = [TimeSpan]::FromSeconds(30)
    $tarefas = @()
    for ($i = 1; $i -le 12; $i++) {
        $corpo = New-Object System.Net.Http.StringContent("{`"pedidoId`":`"PED-BH-$i`",`"valor`":100,`"metodo`":`"PIX`"}", [System.Text.Encoding]::UTF8, "application/json")
        $tarefas += $cliente.PostAsync("$LOJA/api/loja/pagamentos", $corpo)
    }
    Start-Sleep -Milliseconds 300

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Requisitar "GET" "$LOJA/api/loja/produtos" | Out-Null
    $sw.Stop()
    Write-Host ("   vitrine durante o ataque: {0:N2}s" -f $sw.Elapsed.TotalSeconds) -ForegroundColor Green

    try { [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tarefas) } catch {}
    $aprovados = 0; $bulkhead = 0; $outros = 0
    foreach ($t in $tarefas) {
        try {
            $bytes = $t.Result.Content.ReadAsByteArrayAsync().Result
            $j = [System.Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
            if (-not $j.fallback) { $aprovados++ }
            elseif ($j.mensagem -like "*bulkhead*") { $bulkhead++ }
            else { $outros++ }
        } catch { $outros++ }
    }
    $cliente.Dispose()
    Sem-Caos $PAGAMENTO

    Write-Host ""
    Write-Host ("   processados pelo Pagamento (APROVADO, ~1,5s) .......... {0}" -f $aprovados) -ForegroundColor Green
    Write-Host ("   recusados pelo bulkhead na hora (PENDENTE) ............ {0}" -f $bulkhead) -ForegroundColor Magenta
    if ($outros -gt 0) { Write-Host ("   outros ................................................ {0}" -f $outros) }
    Write-Host ("   estado do circuito do pagamento: {0}" -f (Estado "pagamento"))
    Write-Host "   -> No máximo 3 threads da loja ficaram presas no Pagamento lento; as outras seguiram livres." -ForegroundColor Yellow
    Write-Host "      As recusas do bulkhead NÃO abrem o circuito: o serviço não falhou, a loja é que se protegeu." -ForegroundColor Yellow
}

switch ($Cenario) {
    "retry"    { Cenario-Retry }
    "bulkhead" { Cenario-Bulkhead }
    "todos"    { Cenario-Retry; Cenario-Bulkhead }
    default    { Write-Host "Use: retry | bulkhead | todos" }
}
