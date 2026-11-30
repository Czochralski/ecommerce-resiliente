# E-commerce Resiliente: padrões de resiliência passo a passo

Estudo da pós-graduação: um e-commerce com três microsserviços (**Catálogo**, **Pagamento** e **Entrega**) em que os padrões de resiliência entram **um de cada vez**. Cada passo é um commit com uma tag: primeiro o sistema sem proteção, para o problema aparecer, depois cada padrão resolvendo uma parte dele.

**Stack:** Java 21 · Spring Boot 3.5 · Lombok · Resilience4j · Prometheus · Grafana · OpenTelemetry · Grafana Tempo · Docker Compose

## O desafio

- Circuit Breaker com **Resilience4j** em cada serviço: abre após **5 falhas consecutivas** e fica **10s** aberto antes de testar de novo.
- Métricas no **Prometheus** e painel no **Grafana**, em Docker.
- Simular falhas: **Pagamento com timeout**, **Entrega intermitente** e **Catálogo com alta latência**.

## A evolução em uma tabela

| Passo | Padrão | O que trata | Tag |
|---|---|---|---|
| 0 | Sem proteção | (mostra o problema) um serviço lento derruba a loja inteira | [`sem-protecao`](https://github.com/Czochralski/ecommerce-resiliente/tree/sem-protecao) |
| 1 | Timeout | a loja esperava para sempre por um serviço lento | [`timeout`](https://github.com/Czochralski/ecommerce-resiliente/tree/timeout) |
| 2 | Circuit Breaker | a loja continuava chamando um serviço que já estava falhando | [`circuit-breaker`](https://github.com/Czochralski/ecommerce-resiliente/tree/circuit-breaker) |
| 3 | Fallback | o usuário recebia uma mensagem de erro | [`fallback`](https://github.com/Czochralski/ecommerce-resiliente/tree/fallback) |
| 4 | Métricas | ninguém via o que estava acontecendo | [`metricas`](https://github.com/Czochralski/ecommerce-resiliente/tree/metricas) |
| 5 | Retry e Bulkhead | falhas passageiras viravam erro; um serviço lento podia ocupar todas as threads | [`retry-bulkhead`](https://github.com/Czochralski/ecommerce-resiliente/tree/retry-bulkhead) |
| 6 | APM (rastreamento) | não dava para saber em qual serviço uma requisição lenta perdeu tempo | [`apm`](https://github.com/Czochralski/ecommerce-resiliente/tree/apm) |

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

| O quê | Endereço |
|---|---|
| Loja | http://localhost:8080/api/loja/produtos |
| Prometheus | http://localhost:9090 |
| Grafana (métricas e traces) | http://localhost:3000 (admin / admin) |

Cada tag tem o script de teste do seu passo em `scripts/` (`.ps1` para PowerShell, `.sh` para bash).

---

## Passo 0: sem proteção

> **O que trata:** nada ainda. Este passo mostra o problema: um serviço lento derruba funcionalidades que nem dependem dele.

**Como está:** a loja chama os serviços sem nenhuma proteção. Para a falha aparecer com poucas requisições, ela roda com só 10 threads.

**Teste:** o Pagamento trava por 60s e 12 clientes pagam ao mesmo tempo. Depois, alguém só quer ver os produtos.

```
Tudo normal:                       GET /api/loja/produtos   HTTP 200 em 0,26s
Pagamento travado + 12 pagamentos: GET /api/loja/produtos   HTTP 000 em 20,03s   <- sem resposta
```

**Resultado:** a vitrine parou, mesmo sem usar o Pagamento. É a **falha em cascata**: as 10 threads ficaram presas esperando o serviço lento.

## Passo 1: Timeout

> **O que trata:** a loja esperava indefinidamente por um serviço lento, com a thread presa o tempo todo.

**Como resolve:** cada chamada tem um limite de espera. Estourou o limite, a loja desiste e a thread fica livre.

**Onde fica:**
- `application.yml`: `connect-timeout` (1s) e `read-timeout` (pagamento e entrega 2s, catálogo 5s);
- `config/RestClientConfig.java`: aplica os tempos no cliente HTTP de cada serviço;
- `controller/ApiExceptionHandler.java`: timeout vira HTTP 504.

**Teste:**

```
Pagamento travado:  POST /api/loja/pagamentos   HTTP 500 em 2,03s   <- desistiu em 2s, não 60s
12 pagamentos:      GET  /api/loja/produtos     HTTP 200 em 0,02s   <- a vitrine voltou
60 pagamentos:      GET  /api/loja/produtos     HTTP 200 em 11,52s  <- o limite do timeout
```

**Resultado:** cada chamada perde no máximo 2s, mas a loja continua insistindo num serviço que já sabemos que está ruim. Com muitas requisições, a vitrine volta a ficar lenta.

*O 500 era para ser 504: o cliente HTTP usado aqui lançava a exceção errada em `POST`. Foi corrigido no Passo 2.*

## Passo 2: Circuit Breaker

> **O que trata:** mesmo com timeout, a loja continuava chamando um serviço que já estava falhando, e cada tentativa custava 2s de thread presa.

**Como resolve:** depois de **5 falhas seguidas**, o circuito **abre** e, por **10s**, recusa as chamadas na hora, sem tocar no serviço. Depois vai para **HALF_OPEN**, testa 3 chamadas e decide se fecha ou reabre.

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
  #3   HTTP 504 em  2,06s | circuito CLOSED | timeout: esperou e desistiu
  #7   HTTP 504 em  2,05s | circuito OPEN   | <- 5ª falha seguida: abriu
  #8   HTTP 503 em  0,04s | circuito OPEN   | <- nem chamou o serviço
  vitr HTTP 200 em  0,05s                   | <- 60 pagamentos de uma vez: vitrine rápida
  #13  HTTP 504 em  2,05s | circuito OPEN   | <- HALF_OPEN testou, serviço ainda ruim: reabriu
  #17  HTTP 200 em  0,12s | circuito CLOSED | <- serviço recuperado: fechou
```

**Resultado:** com o circuito aberto, a resposta cai de 2s para 0,04s, e o ataque que deixava a vitrine em 11,52s não a afeta mais. A Entrega intermitente só abriu com 5 falhas **seguidas**, e o Catálogo lento abriu **sem nenhum erro**, só por lentidão. Mas o usuário ainda recebe um erro 503.

## Passo 3: Fallback

> **O que trata:** o usuário recebia uma mensagem de erro (503) quando um serviço falhava.

**Como resolve:** quando a chamada falha ou o circuito está aberto, um método alternativo devolve uma resposta útil:

| Serviço | Resposta alternativa |
|---|---|
| Catálogo | Produtos do **cache local** (última resposta boa) |
| Pagamento | Pagamento **PENDENTE** numa fila: o pedido não se perde e nunca é aprovado sem o banco |
| Entrega | Frete pela **tabela de contingência** (estimativa conservadora) |

**Onde fica:** nos clients, `@CircuitBreaker(name = "...", fallbackMethod = "...")` e o método de fallback, com os mesmos parâmetros + `Throwable`. Erros 4xx são relançados: produto inexistente continua sendo 404. As respostas dizem se vieram do fallback (`"fallback": true`).

**Teste:**

```
Pagamento:  #3   HTTP 200 em 2,02s | circuito CLOSED | fallback=true | status=PENDENTE
            #8   HTTP 200 em 0,01s | circuito OPEN   | fallback=true | status=PENDENTE
            Fila de pendentes: 7 pagamento(s) novo(s), nenhum pedido perdido
Catálogo:   #7   HTTP 200 em 0,01s | circuito OPEN   | fallback=true | 6 produto(s) na vitrine
Checkout com Pagamento travado e Entrega fora:
            pedido em 2,02s: status=AGUARDANDO_PAGAMENTO modoDegradado=True
```

**Resultado:** nenhuma chamada devolveu erro ao usuário. O checkout foi concluído mesmo com dois serviços com problema ao mesmo tempo.

## Passo 4: Métricas com Prometheus e Grafana

> **O que trata:** a resiliência funcionava, mas ninguém via. A equipe não saberia que o Pagamento passou 10 minutos em contingência.

**Como resolve:** os serviços publicam métricas, o Prometheus coleta a cada 5s e o Grafana mostra num painel já configurado.

**Onde fica:**
- `pom.xml` dos 4 serviços: `micrometer-registry-prometheus` (e `resilience4j-micrometer` na loja);
- `application.yml`: endpoint `/actuator/prometheus` exposto;
- `common/FallbackMetrics.java`: métrica própria `loja_fallback_total{servico, motivo}`;
- `docker-compose.yml`: containers do Prometheus e do Grafana;
- `monitoring/`: alvos do Prometheus, datasource e o painel do Grafana.

**Teste:** um roteiro de ~3 minutos com tráfego contínuo (1.068 requisições), ligando uma falha de cada vez.

![Alvos do Prometheus](docs/evidencias/passo4-prometheus-targets.png)

![Painel do Grafana](docs/evidencias/passo4-grafana-painel.png)

**Resultado:** o painel mostra os três circuitos abrindo e fechando na ordem do roteiro. O catálogo abriu com **0 falhas** (só por lentidão), e **174 chamadas** foram bloqueadas com o circuito aberto, sem chegar aos serviços doentes.

## Passo 5: Retry e Bulkhead

> **O que trata:** duas coisas que o Circuit Breaker não resolve. Uma **falha passageira** (um erro isolado) virava resposta de contingência, e um serviço **lento, mas que responde**, não abre o circuito e podia ocupar todas as threads da loja.

**Como resolve:**
- **Retry:** repete a chamada que falhou, com espera crescente (100ms, depois 200ms). Só na **Entrega**, porque calcular frete pode ser repetido sem efeito colateral. O **Pagamento não tem retry**: repetir uma cobrança pode cobrar o cliente duas vezes.
- **Bulkhead:** no máximo **3 chamadas simultâneas** ao Pagamento. A 4ª é recusada na hora e vai para o fallback (PENDENTE). O Pagamento lento nunca ocupa mais que 3 das 10 threads da loja.

**Onde fica:**
- `application.yml`: blocos `resilience4j.retry` (entrega: 3 tentativas) e `resilience4j.bulkhead` (pagamento: 3 simultâneas);
- `EntregaClient`: `@CircuitBreaker` (com o fallback) + `@Retry`;
- `PagamentoClient`: `@Bulkhead` + `@CircuitBreaker`;
- `application.yml`, ordem dos padrões: `circuit-breaker-aspect-order: 1` e `retry-aspect-order: 2` (o Circuit Breaker por fora).

**Teste do Bulkhead:** o Pagamento fica lento (1,5s) e 12 clientes pagam ao mesmo tempo.

```
   vitrine durante o ataque: 0,06s
   processados pelo Pagamento (APROVADO) ... 3
   recusados pelo bulkhead (PENDENTE) ...... 9
   estado do circuito do pagamento: CLOSED   <- o serviço não falhou, só estava lento
```

**Teste do Retry:** a Entrega falha em 50% das chamadas.

```
  #1    0,38s | fallback=true  | <- as 3 tentativas falharam: frete estimado
  #2    0,13s | fallback=false | <- falhou 1 vez, o retry salvou na 2ª
  #4    0,01s | fallback=false | <- deu certo de primeira
  #8    0,32s | fallback=false | <- falhou 2 vezes, o retry salvou na 3ª
  deram certo de primeira: 11 · o retry salvou: 7 · falharam mesmo assim: 2
```

**Resultado:** 18 de 20 fretes reais (90%), contra metade no Passo 3. O Bulkhead segurou o Pagamento lento em 3 threads sem abrir o circuito.

**Aprendizado: a ordem dos padrões importa.** Na ordem padrão do Resilience4j, o Retry fica por fora do Circuit Breaker, e cada tentativa conta na janela do circuito. Na primeira execução, 2 pedidos azarados (3 tentativas cada) abriram o circuito, e o resultado foi **1 frete real em 20**. Com o Circuit Breaker por fora, ele conta um resultado por pedido, já depois das tentativas.

## Passo 6: APM (rastreamento distribuído)

> **O que trata:** as métricas dizem *quanto* e *quando* ("o checkout ficou lento às 17:40"), mas não *onde*. Uma compra passa por 4 serviços, e não dava para saber em qual deles o tempo foi gasto.

**Como resolve:** cada requisição vira um **trace**, uma árvore com cada chamada entre os serviços e o tempo de cada uma. O **agente do OpenTelemetry** coleta os traces sem mudar código, e o **Grafana Tempo** guarda os traces para consulta no Grafana.

**Onde fica (nenhuma linha de Java mudou):**
- `docker-compose.yml`: o container `otel-agent` baixa o agente uma vez; os 4 serviços o carregam pela variável `JAVA_TOOL_OPTIONS` (`-javaagent`) e enviam os traces para o `tempo`;
- `docker-compose.yml`: container `tempo` (Grafana Tempo);
- `monitoring/tempo/tempo.yaml`: configuração do Tempo;
- `monitoring/grafana/provisioning/datasources/datasource.yml`: datasource do Tempo no Grafana.

**Teste:**

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo6.ps1 todos
```

O script faz um checkout normal, um checkout com o Pagamento travado e um frete com a Entrega intermitente, e mostra no terminal a árvore de cada trace. No Grafana: **Explore → Tempo**, ou o link que o script imprime.

Checkout normal: a compra inteira levou 512 ms, e dá para ver quanto cada serviço gastou.

```
loja-bff           POST /api/loja/checkout                     512 ms [HTTP 200]
  loja-bff           GET -> catalogo-service                   128 ms [HTTP 200]
    catalogo-service   GET /produtos/{id}                       63 ms [HTTP 200]
  loja-bff           GET -> entrega-service                     48 ms [HTTP 200]
    entrega-service    GET /entregas/frete                      45 ms [HTTP 200]
  loja-bff           POST -> pagamento-service                 177 ms [HTTP 201]   <- o mais lento
    pagamento-service  POST /pagamentos                        172 ms [HTTP 201]
```

Pagamento travado (6s): o checkout respondeu em 2018 ms, e catálogo e entrega somam 11 ms. O resto foi a espera pelo Pagamento.

```
loja-bff           POST /api/loja/checkout                    2018 ms [HTTP 200]   <- a loja desistiu em 2s e usou o fallback
  loja-bff           GET -> catalogo-service                     6 ms [HTTP 200]
  loja-bff           GET -> entrega-service                      5 ms [HTTP 200]
  loja-bff           POST -> pagamento-service                6139 ms [HTTP 201]   <- mas a chamada seguiu por 6s...
    pagamento-service  POST /pagamentos                       6136 ms [HTTP 201]   <- ...e o pagamento FOI aprovado
```

Entrega intermitente: dentro de **um** pedido de frete aparecem 3 chamadas à Entrega. São as tentativas do Retry.

```
loja-bff           GET /api/loja/frete                         340 ms [HTTP 200]
  loja-bff           GET -> entrega-service                     14 ms [HTTP 503]   <- 1ª tentativa falhou
  loja-bff           GET -> entrega-service                      5 ms [HTTP 503]   <- 2ª falhou
  loja-bff           GET -> entrega-service                      4 ms [HTTP 200]   <- 3ª deu certo
```

**Resultado:** o trace mostra o que as métricas não mostravam. O tempo do checkout lento estava no Pagamento, e o frete "lento" de 340 ms era o Retry trabalhando (2 falhas e 1 sucesso), sem o cliente perceber.

**Aprendizado: o timeout não cancela o trabalho do outro lado.** O trace mostrou algo que nenhum passo anterior mostrava: a loja desistiu em 2s e marcou o pagamento como `PENDENTE`, mas o Pagamento continuou processando e **aprovou** a cobrança 6s depois (HTTP 201). Se alguém reprocessar essa fila de pendentes sem cuidado, cobra o cliente duas vezes. Por isso o reprocessamento precisa de **idempotência**: o mesmo pedido, enviado duas vezes, gera uma só cobrança. Por isso também se consulta o status antes de cobrar de novo. Na primeira execução, com o Pagamento travado por 60s, esses spans nem apareciam: um span só é enviado quando termina, e o script lia o trace antes disso.

---

## Conclusão

Cada padrão resolveu um problema que o anterior deixava em aberto:

1. **Timeout:** limita quanto tempo se perde em cada chamada.
2. **Circuit Breaker:** para de chamar quem está falhando.
3. **Fallback:** entrega uma resposta útil em vez do erro.
4. **Métricas:** mostram o comportamento em tempo real.
5. **Retry e Bulkhead:** absorvem falhas passageiras e isolam serviços lentos.
6. **APM:** mostra onde cada requisição perdeu tempo.

Juntos, eles fazem a loja continuar atendendo, rápido e com respostas coerentes, mesmo com os três serviços falhando de formas diferentes.
