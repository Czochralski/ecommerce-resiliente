# =============================================================================
#  PASSO 2 - Circuit Breaker com Resilience4j
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo2.ps1 [pagamento|entrega|catalogo|todos]
# =============================================================================
param([string]$Cenario = "pagamento")

$LOJA      = if ($env:LOJA_URL)      { $env:LOJA_URL }      else { "http://localhost:8080" }
$CATALOGO  = if ($env:CATALOGO_URL)  { $env:CATALOGO_URL }  else { "http://localhost:8081" }
$PAGAMENTO = if ($env:PAGAMENTO_URL) { $env:PAGAMENTO_URL } else { "http://localhost:8082" }
$ENTREGA   = if ($env:ENTREGA_URL)   { $env:ENTREGA_URL }   else { "http://localhost:8083" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http
[System.Net.ServicePointManager]::DefaultConnectionLimit = 200

$PAG = '{"pedidoId":"PED-1","valor":100,"metodo":"PIX"}'

function Estado([string]$cb) {
    try { return (Invoke-RestMethod -Uri "$LOJA/actuator/circuitbreakers" -TimeoutSec 5).circuitBreakers.$cb.state }
    catch { return "?" }
}

function Cor([string]$estado) {
    switch ($estado) { "CLOSED" { "Green" } "OPEN" { "Red" } "HALF_OPEN" { "Yellow" } default { "Gray" } }
}

# Faz a chamada e mostra: status HTTP, tempo e estado do circuito logo depois
function Chamar([string]$rotulo, [string]$cb, [string]$metodo, [string]$url, [string]$corpo = $null) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = "000"
    try {
        if ($corpo) { $r = Invoke-WebRequest -Method $metodo -Uri $url -Body $corpo -ContentType "application/json" -UseBasicParsing -TimeoutSec 20 }
        else        { $r = Invoke-WebRequest -Method $metodo -Uri $url -UseBasicParsing -TimeoutSec 20 }
        $status = $r.StatusCode
    } catch {
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    }
    $sw.Stop()
    $estado = Estado $cb
    $significado = switch ("$status") {
        "200" { "ok" } "201" { "ok" }
        "504" { "timeout: esperou e desistiu" }
        "502" { "o serviço respondeu com erro" }
        "503" { "circuito ABERTO: nem chamou o serviço" }
        default { "" }
    }
    Write-Host ("  {0,-4} HTTP {1} em {2,5:N2}s | circuito " -f $rotulo, $status, $sw.Elapsed.TotalSeconds) -NoNewline
    Write-Host ("{0,-9}" -f $estado) -ForegroundColor (Cor $estado) -NoNewline
    Write-Host " | $significado"
}

function Pagar([int]$i)    { Chamar "#$i" "pagamento" "POST" "$LOJA/api/loja/pagamentos" $PAG }
function Frete([int]$i)    { Chamar "#$i" "entrega" "GET" "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2" }
function Produtos([int]$i) { Chamar "#$i" "catalogo" "GET" "$LOJA/api/loja/produtos" }

function Caos([string]$url, [string]$json) {
    Invoke-RestMethod -Method Put -Uri "$url/chaos" -ContentType "application/json" -Body $json | Out-Null
    Write-Host "   sabotagem ligada em $url -> $json"
}
function Sem-Caos([string]$url) { Invoke-RestMethod -Method Delete -Uri "$url/chaos" | Out-Null }

function Aguardar([int]$segundos) {
    for ($s = $segundos; $s -gt 0; $s--) { Write-Host ("`r   aguardando {0,2}s..." -f $s) -NoNewline; Start-Sleep -Seconds 1 }
    Write-Host "`r   pronto.                 "
}

# Deixa o circuito CLOSED antes de começar (caso tenha sobrado aberto de um teste anterior)
function Garantir-Fechado([string]$cb, [scriptblock]$chamadaOk) {
    for ($i = 0; $i -lt 30 -and (Estado $cb) -ne "CLOSED"; $i++) {
        if ((Estado $cb) -eq "HALF_OPEN") { & $chamadaOk | Out-Null } else { Start-Sleep -Seconds 1 }
    }
}

function Titulo([string]$t) {
    Write-Host ""; Write-Host ("=" * 72) -ForegroundColor Cyan
    Write-Host " $t" -ForegroundColor Cyan; Write-Host ("=" * 72) -ForegroundColor Cyan
}

# -----------------------------------------------------------------------------
function Cenario-Pagamento {
    Titulo "Pagamento com TIMEOUT"
    Sem-Caos $PAGAMENTO
    Garantir-Fechado "pagamento" { Invoke-RestMethod -Method Post -Uri "$LOJA/api/loja/pagamentos" -ContentType "application/json" -Body $PAG }

    Write-Host "`n1) Tudo normal"
    1..2 | ForEach-Object { Pagar $_ }

    Write-Host "`n2) Pagamento trava por 60s (a loja desiste em 2s pelo timeout do Passo 1)"
    Caos $PAGAMENTO '{"mode":"TIMEOUT","latencyMs":60000}'
    3..10 | ForEach-Object { Pagar $_ }
    Write-Host "   -> 5 timeouts seguidos ABRIRAM o circuito. Daí em diante: 503 em milissegundos," -ForegroundColor Yellow
    Write-Host "      a loja nem tenta chamar o Pagamento." -ForegroundColor Yellow

    Write-Host "`n3) O ataque que travou a loja no Passo 1: 60 pagamentos de uma vez, com o circuito ABERTO"
    $cliente = New-Object System.Net.Http.HttpClient
    $tarefas = @()
    for ($i = 1; $i -le 60; $i++) {
        $tarefas += $cliente.PostAsync("$LOJA/api/loja/pagamentos", (New-Object System.Net.Http.StringContent($PAG, [System.Text.Encoding]::UTF8, "application/json")))
    }
    Start-Sleep -Milliseconds 300
    Chamar "vitr" "catalogo" "GET" "$LOJA/api/loja/produtos"
    Write-Host "   -> A vitrine continua rápida: as 60 chamadas foram recusadas na hora, sem prender threads." -ForegroundColor Green
    try { [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tarefas) } catch {}
    $cliente.Dispose()

    Write-Host "`n4) Após 10s o circuito vai para HALF_OPEN e deixa passar 3 chamadas de teste"
    Aguardar 11
    Write-Host ("   estado agora: {0}" -f (Estado "pagamento"))
    Write-Host "   O Pagamento AINDA está travado -> os 3 testes falham e o circuito REABRE:"
    11..14 | ForEach-Object { Pagar $_ }

    Write-Host "`n5) Pagamento recuperado"
    Sem-Caos $PAGAMENTO
    Aguardar 11
    15..18 | ForEach-Object { Pagar $_ }
    Write-Host "   -> Os 3 testes em HALF_OPEN passaram e o circuito FECHOU." -ForegroundColor Green
}

function Cenario-Entrega {
    Titulo "Entrega INTERMITENTE (70% das chamadas falham ao acaso)"
    Sem-Caos $ENTREGA
    Garantir-Fechado "entrega" { Invoke-RestMethod -Uri "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2" }

    Caos $ENTREGA '{"mode":"INTERMITTENT","failureRate":70}'
    Write-Host "`n30 cálculos de frete, um a cada 0,5s:"
    1..30 | ForEach-Object { Frete $_; Start-Sleep -Milliseconds 500 }
    Write-Host "   -> Falhas soltas (502) não abrem o circuito: um sucesso no meio quebra a sequência." -ForegroundColor Yellow
    Write-Host "      Só 5 falhas SEGUIDAS abrem o circuito." -ForegroundColor Yellow

    Write-Host "`nAinda instável: após 10s aberto, o HALF_OPEN testa o serviço com 3 chamadas"
    if ((Estado "entrega") -eq "OPEN") { Aguardar 11 }
    31..38 | ForEach-Object { Frete $_; Start-Sleep -Milliseconds 500 }
    Write-Host "   -> Com 70% de erro, os testes do HALF_OPEN podem falhar (reabre) ou passar (fecha)." -ForegroundColor Yellow

    Write-Host "`nEntrega estabilizada"
    Sem-Caos $ENTREGA
    if ((Estado "entrega") -eq "OPEN") { Aguardar 11 }
    39..42 | ForEach-Object { Frete $_ }
}

function Cenario-Catalogo {
    Titulo "Catálogo com ALTA LATÊNCIA (3s por resposta)"
    Sem-Caos $CATALOGO
    Garantir-Fechado "catalogo" { Invoke-RestMethod -Uri "$LOJA/api/loja/produtos" }

    Write-Host "`n1) Tudo normal"
    Produtos 1

    Write-Host "`n2) Catálogo passa a responder em 3s (o limite de chamada LENTA é 2s)"
    Caos $CATALOGO '{"mode":"LATENCY","latencyMs":3000}'
    2..9 | ForEach-Object { Produtos $_ }
    Write-Host "   -> As respostas chegaram (200), mas lentas. 5 lentas seguidas ABRIRAM o circuito." -ForegroundColor Yellow
    Write-Host "      Sem fallback ainda, a vitrine passa a dar 503. No Passo 3 ela virá do cache." -ForegroundColor Yellow

    Write-Host "`n3) Latência normalizada"
    Sem-Caos $CATALOGO
    Aguardar 11
    10..13 | ForEach-Object { Produtos $_ }
}

switch ($Cenario) {
    "pagamento" { Cenario-Pagamento }
    "entrega"   { Cenario-Entrega }
    "catalogo"  { Cenario-Catalogo }
    "todos"     { Cenario-Pagamento; Cenario-Entrega; Cenario-Catalogo }
    default     { Write-Host "Use: pagamento | entrega | catalogo | todos" }
}
