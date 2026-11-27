# =============================================================================
#  PASSO 1 - Timeout: o mesmo teste do Passo 0, agora com timeout de 2s no Pagamento
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo1.ps1
# =============================================================================
$LOJA      = if ($env:LOJA_URL)      { $env:LOJA_URL }      else { "http://localhost:8080" }
$PAGAMENTO = if ($env:PAGAMENTO_URL) { $env:PAGAMENTO_URL } else { "http://localhost:8082" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http
# permite muitas conexões simultâneas ao mesmo servidor (o padrão do .NET Framework pode ser 2)
[System.Net.ServicePointManager]::DefaultConnectionLimit = 200

function Medir([string]$desc, [string]$metodo, [string]$url, [string]$corpo = $null) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = "000"
    try {
        if ($corpo) {
            $r = Invoke-WebRequest -Method $metodo -Uri $url -Body $corpo -ContentType "application/json" -UseBasicParsing -TimeoutSec 20
        } else {
            $r = Invoke-WebRequest -Method $metodo -Uri $url -UseBasicParsing -TimeoutSec 20
        }
        $status = $r.StatusCode
    } catch {
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    }
    $sw.Stop()
    Write-Host ("   {0,-45} HTTP {1} em {2:N2}s" -f $desc, $status, $sw.Elapsed.TotalSeconds)
}

function Disparar-Pagamentos([int]$quantidade) {
    $cliente = New-Object System.Net.Http.HttpClient
    $cliente.Timeout = [TimeSpan]::FromSeconds(70)
    $tarefas = @()
    for ($i = 1; $i -le $quantidade; $i++) {
        $corpo = New-Object System.Net.Http.StringContent("{`"pedidoId`":`"PED-$i`",`"valor`":100,`"metodo`":`"PIX`"}", [System.Text.Encoding]::UTF8, "application/json")
        $tarefas += $cliente.PostAsync("$LOJA/api/loja/pagamentos", $corpo)
    }
    return @{ cliente = $cliente; tarefas = $tarefas }
}

function Aguardar($lote) {
    try { [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$lote.tarefas) } catch {}
    $lote.cliente.Dispose()
}

$pag = '{"pedidoId":"PED-0","valor":100,"metodo":"PIX"}'

Write-Host "`n1) Tudo normal"
Medir "GET  /api/loja/produtos" "GET" "$LOJA/api/loja/produtos"
Medir "POST /api/loja/pagamentos" "POST" "$LOJA/api/loja/pagamentos" $pag

Write-Host "`n2) Sabotando o Pagamento: cada pagamento passa a demorar 60s"
Invoke-RestMethod -Method Put -Uri "$PAGAMENTO/chaos" -ContentType "application/json" -Body '{"mode":"TIMEOUT","latencyMs":60000}' | Out-Null
Medir "POST /api/loja/pagamentos" "POST" "$LOJA/api/loja/pagamentos" $pag
Write-Host "   -> HTTP 504 em ~2s: a loja DESISTIU no read-timeout em vez de esperar 60s." -ForegroundColor Yellow

Write-Host "`n3) O mesmo ataque do Passo 0: 12 pagamentos ao mesmo tempo"
$lote = Disparar-Pagamentos 12
Start-Sleep -Seconds 2
Medir "GET  /api/loja/produtos" "GET" "$LOJA/api/loja/produtos"
Write-Host "   -> A vitrine voltou a responder: cada thread fica presa no máximo 2s, não 60s." -ForegroundColor Green
Aguardar $lote

Write-Host "`n4) O LIMITE do timeout: 60 pagamentos de uma vez"
$lote = Disparar-Pagamentos 60
Start-Sleep -Milliseconds 500
Medir "GET  /api/loja/produtos" "GET" "$LOJA/api/loja/produtos"
Write-Host "   -> Mais lenta: 10 threads x 2s de espera = no máximo 5 pagamentos por segundo." -ForegroundColor Yellow
Write-Host "      A loja continua INSISTINDO num serviço que já sabemos que está ruim." -ForegroundColor Yellow
Write-Host "      É isso que o Circuit Breaker (Passo 2) resolve: parar de chamar quem está falhando." -ForegroundColor Yellow
Aguardar $lote

Write-Host "`n5) Voltando ao normal"
Invoke-RestMethod -Method Delete -Uri "$PAGAMENTO/chaos" | Out-Null
Medir "POST /api/loja/pagamentos" "POST" "$LOJA/api/loja/pagamentos" $pag
