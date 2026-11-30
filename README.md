# E-commerce Resiliente: padrões de resiliência passo a passo

Estudo da pós-graduação: um e-commerce com três microsserviços (**Catálogo**, **Pagamento** e **Entrega**) em que os padrões de resiliência entram **um de cada vez**. Cada passo é um commit marcado com uma tag: primeiro o sistema sem proteção, para o problema aparecer, depois cada padrão resolvendo uma parte dele.

**Stack:** Java 21 · Spring Boot 3.5 · Lombok · Resilience4j · Prometheus · Grafana · Docker Compose

## O desafio

- Circuit Breaker com **Resilience4j** em cada serviço: abre após **5 falhas consecutivas** e fica **10s** aberto antes de testar de novo.
- Métricas no **Prometheus** e painel no **Grafana**, em Docker.
- Simular falhas: **Pagamento com timeout**, **Entrega intermitente** e **Catálogo com alta latência**.

## A evolução

| Passo | Padrão | Problema que resolve | Tag |
|---|---|---|---|
| 0 | Sem proteção | Mostra o problema: falha em cascata | [`sem-protecao`](https://github.com/Czochralski/ecommerce-resiliente/tree/sem-protecao) |
| 1 | Timeout | Threads presas esperando um serviço lento | [`timeout`](https://github.com/Czochralski/ecommerce-resiliente/tree/timeout) |
| 2 | Circuit Breaker | Insistir num serviço que já está falhando | [`circuit-breaker`](https://github.com/Czochralski/ecommerce-resiliente/tree/circuit-breaker) |
| 3 | Fallback | Erro exposto ao usuário | [`fallback`](https://github.com/Czochralski/ecommerce-resiliente/tree/fallback) |
| 4 | Métricas (Prometheus + Grafana) | Ninguém vê o que está acontecendo | [`metricas`](https://github.com/Czochralski/ecommerce-resiliente/tree/metricas) |
| 5 | Retry e Bulkhead | Falhas passageiras e um serviço lento ocupando todas as threads | [`retry-bulkhead`](https://github.com/Czochralski/ecommerce-resiliente/tree/retry-bulkhead) |
| 6 | APM (OpenTelemetry + Tempo) | Ver o caminho de cada requisição | em breve |

Para rodar um passo: `git checkout <tag>`. Para ver o que ele mudou: `git diff <tag anterior> <tag>`.

## Arquitetura

| Serviço | Porta | O que faz |
|---|---|---|
| `catalogo-service` | 8081 | Lista os produtos |
| `pagamento-service` | 8082 | Processa pagamentos |
| `entrega-service` | 8083 | Calcula frete e prazo |
| `loja-bff` | 8080 | Porta de entrada da loja: chama os três serviços |

**Onde fica a resiliência:** na `loja-bff`, no pacote `client/` (`CatalogoClient`, `PagamentoClient`, `EntregaClient`). Toda chamada a um serviço passa por um desses arquivos.

**Simulação de falhas:** cada serviço tem um endpoint `/chaos` que injeta falhas sem mudar código (`LATENCY`, `TIMEOUT`, `ERROR`, `INTERMITTENT`). É o "sabotador" que cria os problemas para os padrões resolverem.

```bash
curl -X PUT localhost:8082/chaos -H "Content-Type: application/json" -d '{"mode":"TIMEOUT","latencyMs":10000}'
curl -X DELETE localhost:8082/chaos
```

## Como executar

Só precisa de Docker. O build acontece dentro dos containers.

```bash
docker compose up -d --build
```

Loja: http://localhost:8080/api/loja/produtos · Prometheus: http://localhost:9090 · Grafana: http://localhost:3000 (admin / admin)

Cada tag tem o script de teste do seu passo em `scripts/` (`.ps1` para PowerShell, `.sh` para bash).

---

## Passo 0: sem proteção

**Problema:** a loja chama os serviços sem nenhuma proteção. Para a falha aparecer com poucas requisições, ela roda com só 10 threads.

**Teste:** o Pagamento trava por 60s e 12 clientes pagam ao mesmo tempo. Depois, alguém só quer ver os produtos.

```
1) Tudo normal
   GET /api/loja/produtos                        HTTP 200 em 0,26s
4) Pagamento travado + 12 pagamentos ao mesmo tempo
   GET /api/loja/produtos (limite de 20s)        HTTP 000 em 20,03s   <- sem resposta
```

**Conclusão:** a vitrine parou de responder, mesmo sem usar o Pagamento. Isso é a **falha em cascata**: as 10 threads ficaram presas esperando o serviço lento.

## Passo 1: Timeout

**Solução:** um limite de espera em cada chamada. Estourou o limite, a loja desiste e a thread fica livre.

**Onde fica:**
- `application.yml`: `connect-timeout` (1s) e `read-timeout` (pagamento e entrega 2s, catálogo 5s) em cada serviço;
- `config/RestClientConfig.java`: aplica os tempos no cliente HTTP de cada serviço;
- `controller/ApiExceptionHandler.java`: timeout vira HTTP 504.

**Teste:**

```
Pagamento travado:  POST /api/loja/pagamentos   HTTP 500 em 2,03s   <- desistiu em 2s, não 60s
12 pagamentos:      GET  /api/loja/produtos     HTTP 200 em 0,02s   <- a vitrine voltou
60 pagamentos:      GET  /api/loja/produtos     HTTP 200 em 11,52s  <- o limite do timeout
```

**Conclusão:** cada chamada perde no máximo 2s, mas a loja continua insistindo num serviço que já sabemos que está ruim. Com muitas requisições, a vitrine volta a ficar lenta.

*O 500 era para ser 504: o cliente HTTP usado aqui lançava a exceção errada em `POST`. Foi corrigido no Passo 2.*

## Passo 2: Circuit Breaker (Resilience4j)

**Solução:** depois de **5 falhas seguidas**, o circuito **abre** e, por **10s**, recusa as chamadas na hora, sem tocar no serviço. Depois vai para **HALF_OPEN**, testa 3 chamadas e decide se fecha ou reabre.

```
CLOSED --(5 falhas seguidas)--> OPEN --(10s)--> HALF_OPEN --(3 testes OK)--> CLOSED
                                  ^                 |
                                  +--(teste falhou)-+
```

**Onde fica:**
- `pom.xml`: `resilience4j-spring-boot3` e `spring-boot-starter-aop`;
- `application.yml`, bloco `resilience4j.circuitbreaker`: janela de 5 chamadas com 100% de falha (= 5 seguidas), 10s aberto, 3 testes. No catálogo, 5 chamadas **lentas** (acima de 2s) também abrem;
- clients: `@CircuitBreaker(name = "pagamento")` no método que chama o serviço;
- `ApiExceptionHandler`: circuito aberto vira HTTP 503.

**Teste (Pagamento com timeout):**

```
  #3   HTTP 504 em  2,06s | circuito CLOSED    | timeout: esperou e desistiu
  ...
  #7   HTTP 504 em  2,05s | circuito OPEN      | <- 5ª falha seguida: abriu
  #8   HTTP 503 em  0,04s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  vitr HTTP 200 em  0,05s                      | <- 60 pagamentos de uma vez: vitrine rápida
  #13  HTTP 504 em  2,05s | circuito OPEN      | <- HALF_OPEN testou, serviço ainda ruim: reabriu
  #17  HTTP 200 em  0,12s | circuito CLOSED    | <- serviço recuperado: fechou
```

Nos outros cenários, a Entrega intermitente só abriu com **5 falhas seguidas** (falhas soltas não abrem), e o Catálogo lento abriu **sem nenhum erro**, só por lentidão.

**Conclusão:** com o circuito aberto, a resposta cai de 2s para 0,04s, e o ataque que deixava a vitrine em 11,52s agora não a afeta. Mas o usuário ainda recebe um erro 503.

## Passo 3: Fallback

**Solução:** quando a chamada falha ou o circuito está aberto, um método alternativo devolve uma resposta útil em vez do erro:

| Serviço | Fallback |
|---|---|
| Catálogo | Produtos do **cache local** (última resposta boa) |
| Pagamento | Pagamento **PENDENTE** numa fila, sem perder o pedido e sem aprovar sem o banco |
| Entrega | Frete pela **tabela de contingência** (estimativa conservadora) |

**Onde fica:** nos clients, `@CircuitBreaker(name = "...", fallbackMethod = "processarFallback")` e o método de fallback, com os mesmos parâmetros + `Throwable`. Erros 4xx são relançados: produto inexistente continua sendo 404. As respostas dizem se vieram do fallback (`"fallback": true`).

**Teste:**

```
Pagamento:  #3   HTTP 200 em  2,02s | circuito CLOSED | fallback=true  | status=PENDENTE
            #8   HTTP 200 em  0,01s | circuito OPEN   | fallback=true  | status=PENDENTE
            Fila de pendentes: 7 pagamento(s) novo(s), nenhum pedido perdido
Catálogo:   #7   HTTP 200 em  0,01s | circuito OPEN   | fallback=true  | 6 produto(s) na vitrine
Checkout com Pagamento travado e Entrega fora:
            pedido em 2,02s: status=AGUARDANDO_PAGAMENTO modoDegradado=True
```

**Conclusão:** nenhuma chamada devolveu erro ao usuário. O checkout foi concluído mesmo com dois serviços com problema ao mesmo tempo.

## Passo 4: Métricas com Prometheus e Grafana

**Solução:** os serviços publicam métricas, o Prometheus coleta a cada 5s e o Grafana mostra num painel já configurado.

**Onde fica:**
- `pom.xml` dos 4 serviços: `micrometer-registry-prometheus` (e `resilience4j-micrometer` na loja);
- `application.yml`: endpoint `/actuator/prometheus` exposto;
- `common/FallbackMetrics.java`: métrica própria `loja_fallback_total{servico, motivo}`;
- `docker-compose.yml`: containers do Prometheus e do Grafana;
- `monitoring/`: alvos do Prometheus, datasource e o painel do Grafana.

**Teste:** um roteiro de ~3 minutos com tráfego contínuo (1.068 requisições), ligando uma falha de cada vez.

![Alvos do Prometheus](docs/evidencias/passo4-prometheus-targets.png)

![Painel do Grafana](docs/evidencias/passo4-grafana-painel.png)

**Conclusão:** o painel mostra os três circuitos abrindo e fechando na ordem do roteiro. Destaques: o catálogo abriu com **0 falhas** (só por lentidão), e **174 chamadas** foram bloqueadas com o circuito aberto, sem chegar aos serviços doentes.

## Passo 5: Retry e Bulkhead

**Retry:** repete a chamada que falhou, com espera crescente (100ms, depois 200ms). Só na **Entrega**: calcular frete pode ser repetido sem efeito colateral. O **Pagamento não tem retry**, porque repetir uma cobrança pode cobrar o cliente duas vezes.

**Bulkhead:** no máximo **3 chamadas simultâneas** ao Pagamento. A 4ª é recusada na hora e vai para o fallback (PENDENTE). Assim o Pagamento lento nunca ocupa mais que 3 das 10 threads da loja, mesmo antes de o circuito abrir.

**Onde fica:**
- `application.yml`: blocos `resilience4j.retry` (entrega: 3 tentativas, backoff exponencial) e `resilience4j.bulkhead` (pagamento: 3 simultâneas);
- `EntregaClient`: `@CircuitBreaker` (com o fallback) e `@Retry`;
- `PagamentoClient`: `@Bulkhead(name = "pagamento")` junto do `@CircuitBreaker`;
- a recusa do bulkhead (`BulkheadFullException`) é ignorada pelo Circuit Breaker: o serviço não falhou, a loja é que se protegeu;
- Grafana: dois painéis novos, com as chamadas do Retry por resultado e as vagas do Bulkhead.

**Teste do Bulkhead:** o Pagamento fica lento (1,5s, abaixo do timeout) e 12 clientes pagam ao mesmo tempo.

```
   vitrine durante o ataque: 0,06s
   processados pelo Pagamento (APROVADO, ~1,5s) .......... 3
   recusados pelo bulkhead na hora (PENDENTE) ............ 9
   estado do circuito do pagamento: CLOSED
```

Só 3 threads ficaram presas no Pagamento lento, a vitrine seguiu rápida, e o circuito continuou fechado: o serviço não falhou, ele só estava lento.

**Teste do Retry, 1ª tentativa: a ordem dos padrões importa.** Na ordem padrão do Resilience4j, o Retry fica **por fora** do Circuit Breaker, e cada tentativa conta como uma chamada na janela do circuito:

```
  #1    0,12s | circuito CLOSED | fallback=false | frete R$ 37,90 (Correios)
  #2    0,35s | circuito CLOSED | fallback=true  | <- 3 tentativas (0 + 100ms + 200ms), todas falharam
  #3    0,32s | circuito OPEN   | fallback=true  | <- mais 2 falhas: 5 seguidas, o circuito abriu
  #4    0,01s | circuito OPEN   | fallback=true  |
  ...
  deram certo de primeira: 1 · o retry salvou: 0 · falharam: 19
```

Com uma janela de só 5 chamadas, 2 pedidos azarados (3 tentativas cada) já abriram o circuito, e o Retry não teve chance de ajudar. **Correção:** inverter a ordem no `application.yml` (`circuit-breaker-aspect-order: 1`, `retry-aspect-order: 2`). O Circuit Breaker fica por fora e conta **um resultado por pedido do usuário**, já depois das novas tentativas.

**Teste do Retry, depois da correção:**

```
  #1    0,38s | circuito CLOSED | fallback=true  | <- as 3 tentativas falharam: frete estimado
  #2    0,13s | circuito CLOSED | fallback=false | <- falhou 1 vez, o retry salvou na 2ª
  #4    0,01s | circuito CLOSED | fallback=false | <- deu certo de primeira
  #8    0,32s | circuito CLOSED | fallback=false | <- falhou 2 vezes, o retry salvou na 3ª
  ...
  deram certo de primeira: 11 · o retry salvou: 7 · falharam mesmo assim: 2
  Resultado: 18 fretes reais e 2 estimados.
```

**Conclusão:** com o serviço falhando em 50% das chamadas, o usuário recebeu o frete real em **18 de 20** pedidos (90%). Sem o Retry, no Passo 3, metade virava estimativa. O custo foi de no máximo 0,3s a mais nas chamadas salvas, e o circuito ficou fechado o tempo todo. O Bulkhead, por sua vez, segurou o Pagamento lento em 3 threads, sem abrir o circuito e sem afetar a vitrine.

Os dois padrões completam o Circuit Breaker. O **Retry** absorve falhas **passageiras**, e só faz sentido em operações que podem ser repetidas. O **Bulkhead** isola um serviço **lento**, que ainda responde e por isso não abre o circuito. E a **ordem** em que os padrões são combinados muda o resultado.
