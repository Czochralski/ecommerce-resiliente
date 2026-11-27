# =============================================================================
#  PASSO 0 - Mostra o PROBLEMA: falha em cascata sem nenhuma proteção
#  Uso: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo0.ps1
# =============================================================================
$LOJA      = if ($env:LOJA_URL)      { $env:LOJA_URL }      else { "http://localhost:8080" }
$PAGAMENTO = if ($env:PAGAMENTO_URL) { $env:PAGAMENTO_URL } else { "http://localhost:8082" }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Net.Http

function Medir([string]$desc, [string]$url) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = "000"
    try {
        $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20
        $status = $r.StatusCode
    } catch {
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
    }
    $sw.Stop()
    Write-Host ("   {0,-45} HTTP {1} em {2:N2}s" -f $desc, $status, $sw.Elapsed.TotalSeconds)
}

Write-Host "`n1) Tudo normal: a vitrine responde rápido"
Medir "GET /api/loja/produtos" "$LOJA/api/loja/produtos"

Write-Host "`n2) Sabotando o Pagamento: cada pagamento passa a demorar 60s"
Invoke-RestMethod -Method Put -Uri "$PAGAMENTO/chaos" -ContentType "application/json" -Body '{"mode":"TIMEOUT","latencyMs":60000}' | Out-Null

Write-Host "`n3) 12 clientes tentam pagar ao mesmo tempo (a loja tem só 10 threads)"
$cliente = New-Object System.Net.Http.HttpClient
$cliente.Timeout = [TimeSpan]::FromSeconds(70)
$tarefas = @()
for ($i = 1; $i -le 12; $i++) {
    $corpo = New-Object System.Net.Http.StringContent("{`"pedidoId`":`"PED-$i`",`"valor`":100,`"metodo`":`"PIX`"}", [System.Text.Encoding]::UTF8, "application/json")
    $tarefas += $cliente.PostAsync("$LOJA/api/loja/pagamentos", $corpo)
}
Start-Sleep -Seconds 2

Write-Host "`n4) Agora um cliente só quer VER os produtos (o Catálogo está saudável!)"
Medir "GET /api/loja/produtos (limite de 20s)" "$LOJA/api/loja/produtos"
Write-Host "   -> HTTP 000 = desistiu após 20s sem resposta: a vitrine caiu junto com o Pagamento." -ForegroundColor Yellow
Write-Host "      Isso é a FALHA EM CASCATA: todas as threads da loja estão presas esperando o Pagamento." -ForegroundColor Yellow

Write-Host "`n5) Desligando a sabotagem (as threads presas só voltam quando os 60s acabarem)"
Invoke-RestMethod -Method Delete -Uri "$PAGAMENTO/chaos" | Out-Null
Write-Host "   aguardando as requisições presas terminarem..."
try { [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tarefas) } catch {}
$cliente.Dispose()
Medir "GET /api/loja/produtos" "$LOJA/api/loja/produtos"
Write-Host "`nNo PASSO 1 vamos colocar TIMEOUT e repetir este mesmo teste."
