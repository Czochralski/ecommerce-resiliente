# =============================================================================
#  PASSO 3 - Fallback: o usuário recebe uma resposta útil em vez do erro
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo3.ps1 [pagamento|entrega|catalogo|checkout|todos]
# =============================================================================
param([string]$Cenario = "pagamento")

$LOJA      = if ($env:LOJA_URL)      { $env:LOJA_URL }      else { "http://localhost:8080" }
$CATALOGO  = if ($env:CATALOGO_URL)  { $env:CATALOGO_URL }  else { "http://localhost:8081" }
$PAGAMENTO = if ($env:PAGAMENTO_URL) { $env:PAGAMENTO_URL } else { "http://localhost:8082" }
$ENTREGA   = if ($env:ENTREGA_URL)   { $env:ENTREGA_URL }   else { "http://localhost:8083" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$PAG = '{"pedidoId":"PED-1","valor":100,"metodo":"PIX"}'
$CHECKOUT = '{"produtoId":3,"quantidade":1,"cepDestino":"60160-230","metodoPagamento":"PIX"}'

# Faz a requisição e lê a resposta SEMPRE como UTF-8.
# (O PowerShell 5.1 lê como ISO-8859-1 quando o servidor não informa o charset, e os acentos quebram.)
function Requisitar([string]$metodo, [string]$url, [string]$corpo = $null, [int]$timeout = 20) {
    if ($corpo) { $r = Invoke-WebRequest -Method $metodo -Uri $url -Body $corpo -ContentType "application/json" -UseBasicParsing -TimeoutSec $timeout }
    else        { $r = Invoke-WebRequest -Method $metodo -Uri $url -UseBasicParsing -TimeoutSec $timeout }
    $texto = [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
    return @{ status = $r.StatusCode; json = ($texto | ConvertFrom-Json) }
}

# Quantos pagamentos estão na fila de pendentes
function Contar-Pendentes {
    $lista = (Requisitar "GET" "$LOJA/api/loja/pagamentos/pendentes").json
    return ($lista | Measure-Object).Count
}

function Estado([string]$cb) {
    try { return (Invoke-RestMethod -Uri "$LOJA/actuator/circuitbreakers" -TimeoutSec 5).circuitBreakers.$cb.state }
    catch { return "?" }
}
function Cor([string]$estado) {
    switch ($estado) { "CLOSED" { "Green" } "OPEN" { "Red" } "HALF_OPEN" { "Yellow" } default { "Gray" } }
}

# Faz a chamada e mostra: HTTP, tempo, estado do circuito, se veio do fallback e um resumo dos dados
function Chamar([string]$rotulo, [string]$metodo, [string]$url, [string]$corpo, [scriptblock]$resumo) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = "000"; $json = $null
    try {
        $r = Requisitar $metodo $url $corpo
        $status = $r.status
        $json = $r.json
    } catch {
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    }
    $sw.Stop()
    $estado = if ($json) { $json.estadoCircuitBreaker } else { "?" }
    $fallback = if ($json) { "$($json.fallback)".ToLower() } else { "?" }
    $info = if ($json) { & $resumo $json.dados } else { "" }
    Write-Host ("  {0,-4} HTTP {1} em {2,5:N2}s | circuito " -f $rotulo, $status, $sw.Elapsed.TotalSeconds) -NoNewline
    Write-Host ("{0,-9}" -f $estado) -ForegroundColor (Cor $estado) -NoNewline
    Write-Host " | fallback=" -NoNewline
    Write-Host ("{0,-5}" -f $fallback) -ForegroundColor $(if ($fallback -eq "true") { "Magenta" } else { "Gray" }) -NoNewline
    Write-Host " | $info"
}

$resumoPagamento = { param($d) "status=$($d.status) transacao=$($d.transacaoId.Substring(0, [Math]::Min(18, $d.transacaoId.Length)))" }
$resumoFrete     = { param($d) "frete R$ $($d.valor) em $($d.prazoDias) dias ($($d.transportadora))" }
$resumoProdutos  = { param($d) "$(@($d).Count) produto(s) na vitrine" }

function Pagar([int]$i)    { Chamar "#$i" "POST" "$LOJA/api/loja/pagamentos" $PAG $resumoPagamento }
function Frete([int]$i)    { Chamar "#$i" "GET" "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2" $null $resumoFrete }
function Produtos([int]$i) { Chamar "#$i" "GET" "$LOJA/api/loja/produtos" $null $resumoProdutos }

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
        if ((Estado $cb) -eq "HALF_OPEN") { try { & $chamadaOk | Out-Null } catch {} } else { Start-Sleep -Seconds 1 }
    }
}

function Titulo([string]$t) {
    Write-Host ""; Write-Host ("=" * 72) -ForegroundColor Cyan
    Write-Host " $t" -ForegroundColor Cyan; Write-Host ("=" * 72) -ForegroundColor Cyan
}

# -----------------------------------------------------------------------------
function Cenario-Pagamento {
    Titulo "Pagamento com TIMEOUT -> fallback: pagamento PENDENTE"
    Sem-Caos $PAGAMENTO
    Garantir-Fechado "pagamento" { Invoke-RestMethod -Method Post -Uri "$LOJA/api/loja/pagamentos" -ContentType "application/json" -Body $PAG }
    $antes = Contar-Pendentes

    Write-Host "`n1) Tudo normal"
    1..2 | ForEach-Object { Pagar $_ }

    Write-Host "`n2) Pagamento trava por 60s"
    Caos $PAGAMENTO '{"mode":"TIMEOUT","latencyMs":60000}'
    3..9 | ForEach-Object { Pagar $_ }
    Write-Host "   -> No Passo 2 eram 504/503. Agora: HTTP 200 com o pagamento PENDENTE." -ForegroundColor Yellow
    Write-Host "      As 5 primeiras ainda esperam o timeout (~2s); com o circuito aberto, o fallback responde na hora." -ForegroundColor Yellow

    $depois = Contar-Pendentes
    Write-Host ("`n3) Fila de pendentes (GET /api/loja/pagamentos/pendentes): {0} pagamento(s) novo(s), nenhum pedido perdido" -f ($depois - $antes))

    Write-Host "`n4) Pagamento recuperado"
    Sem-Caos $PAGAMENTO
    Aguardar 11
    10..13 | ForEach-Object { Pagar $_ }
}

function Cenario-Entrega {
    Titulo "Entrega INTERMITENTE (50% de erro) -> fallback: frete estimado"
    Sem-Caos $ENTREGA
    Garantir-Fechado "entrega" { Invoke-RestMethod -Uri "$LOJA/api/loja/frete?cepDestino=60160-230&pesoKg=2" }

    Caos $ENTREGA '{"mode":"INTERMITTENT","failureRate":50}'
    Write-Host "`n20 cálculos de frete, um a cada 0,5s:"
    1..20 | ForEach-Object { Frete $_; Start-Sleep -Milliseconds 500 }
    Write-Host "   -> No Passo 2 as falhas eram 502/503. Agora toda chamada responde 200:" -ForegroundColor Yellow
    Write-Host "      frete real (fallback=false) quando o serviço responde, tabela de contingência (fallback=true) quando falha." -ForegroundColor Yellow

    Write-Host "`nAinda instável: se o circuito abriu, após 10s o HALF_OPEN testa o serviço com 3 chamadas"
    if ((Estado "entrega") -eq "OPEN") { Aguardar 11 }
    21..26 | ForEach-Object { Frete $_; Start-Sleep -Milliseconds 500 }

    Write-Host "`nEntrega estabilizada"
    Sem-Caos $ENTREGA
    if ((Estado "entrega") -eq "OPEN") { Aguardar 11 }
    27..30 | ForEach-Object { Frete $_ }
}

function Cenario-Catalogo {
    Titulo "Catálogo com ALTA LATÊNCIA (3s) -> fallback: vitrine do cache"
    Sem-Caos $CATALOGO
    Garantir-Fechado "catalogo" { Invoke-RestMethod -Uri "$LOJA/api/loja/produtos" }

    Write-Host "`n1) Tudo normal (esta resposta alimenta o cache da loja)"
    Produtos 1

    Write-Host "`n2) Catálogo passa a responder em 3s"
    Caos $CATALOGO '{"mode":"LATENCY","latencyMs":3000}'
    2..9 | ForEach-Object { Produtos $_ }
    Write-Host "   -> As 5 lentas vieram do próprio serviço (fallback=false). Com o circuito aberto," -ForegroundColor Yellow
    Write-Host "      a vitrine passou a vir do cache, instantânea, em vez do 503 do Passo 2." -ForegroundColor Yellow

    Write-Host "`n3) Latência normalizada"
    Sem-Caos $CATALOGO
    Aguardar 11
    10..13 | ForEach-Object { Produtos $_ }
}

function Cenario-Checkout {
    Titulo "Checkout com Pagamento e Entrega fora -> pedido em MODO DEGRADADO"
    foreach ($s in @($CATALOGO, $PAGAMENTO, $ENTREGA)) { Sem-Caos $s }
    Requisitar "GET" "$LOJA/api/loja/produtos" | Out-Null   # garante o produto no cache

    Write-Host "`n1) Checkout normal"
    $r = (Requisitar "POST" "$LOJA/api/loja/checkout" $CHECKOUT).json
    Write-Host ("   pedido {0}: status={1} modoDegradado={2} total=R$ {3}" -f $r.pedidoId, $r.status, $r.modoDegradado, $r.total)

    Write-Host "`n2) Pagamento travado e Entrega fora do ar"
    Caos $PAGAMENTO '{"mode":"TIMEOUT","latencyMs":60000}'
    Caos $ENTREGA '{"mode":"ERROR"}'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $r = (Requisitar "POST" "$LOJA/api/loja/checkout" $CHECKOUT).json
    $sw.Stop()
    Write-Host ("   pedido {0} em {1:N2}s: status={2} modoDegradado={3} total=R$ {4}" -f $r.pedidoId, $sw.Elapsed.TotalSeconds, $r.status, $r.modoDegradado, $r.total)
    Write-Host "   avisos:"
    $r.avisos | ForEach-Object { Write-Host "     - $_" }
    Write-Host "   -> Com dois serviços com problema, o pedido foi aceito: frete estimado e pagamento PENDENTE." -ForegroundColor Green

    foreach ($s in @($PAGAMENTO, $ENTREGA)) { Sem-Caos $s }
}

switch ($Cenario) {
    "pagamento" { Cenario-Pagamento }
    "entrega"   { Cenario-Entrega }
    "catalogo"  { Cenario-Catalogo }
    "checkout"  { Cenario-Checkout }
    "todos"     { Cenario-Pagamento; Cenario-Entrega; Cenario-Catalogo; Cenario-Checkout }
    default     { Write-Host "Use: pagamento | entrega | catalogo | checkout | todos" }
}
