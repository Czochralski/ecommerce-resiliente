# E-commerce Resiliente: padrões de resiliência passo a passo

Registro de estudo da pós-graduação: um e-commerce com três microsserviços críticos (**Catálogo**, **Pagamento** e **Entrega**) em que os padrões de resiliência são aplicados **um de cada vez**. Cada commit é um passo: primeiro o sistema sem proteção, para o problema aparecer, depois cada padrão resolvendo uma parte dele.

**Stack:** Java 21 · Spring Boot 3.5 · Lombok · Docker Compose · Resilience4j, Prometheus, Grafana e OpenTelemetry nos passos finais.

## O desafio

Os três serviços sofrem com lentidão e indisponibilidade parcial, afetando a experiência do usuário. O objetivo é tornar a arquitetura resiliente:

- Circuit Breaker com **Resilience4j** em cada serviço, abrindo após **5 falhas consecutivas** e ficando **10 segundos** aberto antes de testar de novo;
- métricas do Circuit Breaker no **Prometheus** e painel no **Grafana**, ambos em Docker;
- simulação de falhas: **Pagamento com timeout**, **Entrega intermitente** e **Catálogo com alta latência**.

## Roteiro

| Passo | Padrão | Problema que resolve | Tag | Status |
|---|---|---|---|---|
| 0 | Sistema sem proteção | Mostra o problema: falha em cascata | [`sem-protecao`](https://github.com/Czochralski/ecommerce-resiliente/tree/sem-protecao) | ✅ |
| 1 | Timeout | Threads presas para sempre esperando um serviço lento | [`timeout`](https://github.com/Czochralski/ecommerce-resiliente/tree/timeout) | ✅ |
| 2 | Circuit Breaker com Resilience4j | Insistir num serviço que já está falhando | `circuit-breaker` | ⏳ |
| 3 | Fallback | Erro exposto ao usuário | `fallback` | ⏳ |
| 4 | Métricas com Prometheus e Grafana | Ver o circuito abrir e fechar em tempo real | `metricas` | ⏳ |
| 5 | Retry e Bulkhead | Falhas rápidas e isolamento de threads | `retry-bulkhead` | ⏳ |
| 6 | APM (OpenTelemetry + Grafana Tempo) | Ver o caminho de cada requisição entre os serviços | `apm` | ⏳ |

Cada passo é um commit na `main`, marcado com uma tag. Para rodar o projeto como estava num passo: `git checkout <tag>`. Para ver só o que um passo mudou: `git diff sem-protecao timeout` (ou, no GitHub, `compare/sem-protecao...timeout`).

## Arquitetura

| Serviço | Porta | Responsabilidade |
|---|---|---|
| `catalogo-service` | 8081 | Lista e consulta os produtos (`GET /produtos`, `GET /produtos/{id}`) |
| `pagamento-service` | 8082 | Processa pagamentos (`POST /pagamentos`, aprova até R$ 20.000) |
| `entrega-service` | 8083 | Calcula frete e prazo (`GET /entregas/frete?cepDestino=...&pesoKg=...`) |
| `loja-bff` | 8080 | Porta de entrada da loja: chama os três serviços (`/api/loja/...`) |

Os padrões de resiliência ficam na `loja-bff`, no pacote **`client/`** (`CatalogoClient`, `PagamentoClient`, `EntregaClient`). É por esses arquivos que passa **toda** chamada a um serviço; protegendo ali, o `LojaController` e o `CheckoutService` ficam protegidos sem mudar nada neles.

### Simulação de falhas (`/chaos`)

Cada um dos três serviços tem um endpoint `/chaos` que injeta falhas em tempo de execução, sem mudar código. Ele **não faz parte da resiliência**: é o "sabotador" que cria os problemas para os padrões resolverem.

| Modo | Efeito |
|---|---|
| `NONE` | Normal |
| `LATENCY` | Responde, mas demora `latencyMs` |
| `TIMEOUT` | Trava por `latencyMs` (padrão 10s) |
| `ERROR` | Toda chamada retorna HTTP 503 |
| `INTERMITTENT` | `failureRate`% das chamadas retornam 503, ao acaso |

```bash
curl -X PUT localhost:8082/chaos -H "Content-Type: application/json" -d '{"mode":"TIMEOUT","latencyMs":10000}'
curl -X DELETE localhost:8082/chaos
```

## Como executar

Pré-requisito: Docker com Docker Compose. Não é preciso ter Java nem Maven instalados, porque o build é feito dentro dos containers.

```bash
docker compose up -d --build
curl localhost:8080/api/loja/produtos
```

---

## Passo 0: sistema sem proteção

**Objetivo:** ver o problema acontecer antes de resolvê-lo.

A `loja-bff` chama os três serviços sem timeout e sem nenhum outro padrão. Para a falha aparecer com poucas requisições, ela roda com apenas **10 threads** (`server.tomcat.threads.max: 10`; o padrão do Tomcat é 200).

### Teste

Este teste roda na tag `sem-protecao`:

```bash
git checkout sem-protecao
docker compose up -d --build
```

```bash
./scripts/demo-passo0.sh
```
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo0.ps1
```

O script trava o Pagamento por 60s e dispara 12 pagamentos ao mesmo tempo. Com só 10 threads, todas ficam presas esperando o Pagamento. Em seguida ele pede a **vitrine**, que usa apenas o Catálogo (saudável).

### Resultado obtido

```
1) Tudo normal: a vitrine responde rápido
   GET /api/loja/produtos                        HTTP 200 em 0,26s

2) Sabotando o Pagamento: cada pagamento passa a demorar 60s

3) 12 clientes tentam pagar ao mesmo tempo (a loja tem só 10 threads)

4) Agora um cliente só quer VER os produtos (o Catálogo está saudável!)
   GET /api/loja/produtos (limite de 20s)        HTTP 000 em 20,03s

5) Desligando a sabotagem (as threads presas só voltam quando os 60s acabarem)
   GET /api/loja/produtos                        HTTP 200 em 0,02s
```

### Conclusão

A vitrine passou de 0,26s para **nenhuma resposta em 20s**, mesmo sem depender do Pagamento. Isso é a **falha em cascata**: um serviço lento prende as threads de quem o chama e derruba funcionalidades que nem dependem dele. Um serviço lento é mais perigoso que um serviço fora do ar, porque o fora do ar recusa a conexão na hora, enquanto o lento segura a thread até desistir.

---

## Passo 1: Timeout

**Problema do Passo 0:** sem timeout, a loja espera o serviço pelo tempo que ele quiser, com a thread presa o tempo todo.

**Solução:** um limite de espera em cada chamada. Estourou o limite, a loja desiste, recebe uma exceção e a thread fica livre para atender outra requisição.

### Arquivos alterados (`loja-bff`)

| Arquivo | O que mudou |
|---|---|
| `src/main/resources/application.yml` | `connect-timeout` e `read-timeout` em cada serviço (pagamento e entrega: 2s; catálogo: 5s) |
| `config/ServicosProperties.java` | campos `connectTimeout` e `readTimeout` (`Duration`), que recebem os valores do YAML |
| `config/RestClientConfig.java` | método `criar(...)`: aplica os timeouts na `SimpleClientHttpRequestFactory` de cada `RestClient` |
| `controller/ApiExceptionHandler.java` (novo) | timeout (`ResourceAccessException`) vira **HTTP 504**, em vez do 500 genérico |

O caminho do valor: `application.yml` (`read-timeout: 2s`) → `ServicosProperties` (`readTimeout`) → `RestClientConfig.criar()` → `factory.setReadTimeout(...)`.

- **connect-timeout:** tempo máximo para abrir a conexão (estoura quando o servidor nem atende).
- **read-timeout:** tempo máximo esperando a resposta depois de conectado (estoura quando o servidor está lento).

### Teste

Este teste roda na tag `timeout`:

```bash
git checkout timeout
docker compose up -d --build
```

O `demo-passo1` repete o ataque do Passo 0 e acrescenta duas verificações: um pagamento isolado com o serviço travado e um ataque maior, com 60 pagamentos.

```bash
./scripts/demo-passo1.sh
```
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo1.ps1
```

### Resultado obtido

```
1) Tudo normal
   GET  /api/loja/produtos                       HTTP 200 em 0,16s
   POST /api/loja/pagamentos                     HTTP 200 em 0,17s

2) Sabotando o Pagamento: cada pagamento passa a demorar 60s
   POST /api/loja/pagamentos                     HTTP 500 em 2,03s
   -> HTTP 504 em ~2s: a loja DESISTIU no read-timeout em vez de esperar 60s.

3) O mesmo ataque do Passo 0: 12 pagamentos ao mesmo tempo
   GET  /api/loja/produtos                       HTTP 200 em 0,02s
   -> A vitrine voltou a responder: cada thread fica presa no máximo 2s, não 60s.

4) O LIMITE do timeout: 60 pagamentos de uma vez
   GET  /api/loja/produtos                       HTTP 200 em 11,52s
   -> Mais lenta: 10 threads x 2s de espera = no máximo 5 pagamentos por segundo.
      A loja continua INSISTINDO num serviço que já sabemos que está ruim.
      É isso que o Circuit Breaker (Passo 2) resolve: parar de chamar quem está falhando.

5) Voltando ao normal
   POST /api/loja/pagamentos                     HTTP 200 em 0,08s
```

### Conclusão

O timeout resolveu o problema do Passo 0. Com o Pagamento travado por 60s, cada pagamento passou a falhar em **~2s** (2,03s no teste), em vez de esperar o serviço indefinidamente. Assim, a thread da loja fica presa no máximo 2s e volta a atender outras requisições.

Com isso, o mesmo ataque do Passo 0 (12 pagamentos ao mesmo tempo) **não derrubou mais a vitrine**: ela respondeu em **0,02s**, contra nenhuma resposta em 20s no Passo 0.

Mas o timeout tem um limite. Com **60 pagamentos** de uma vez, a vitrine voltou a ficar lenta: **11,52s**, quase 600 vezes mais que os 0,02s anteriores. A loja continua tentando chamar um serviço que **já sabemos** que está ruim, e cada tentativa ainda prende uma thread por 2s. Com 10 threads, isso dá no máximo 5 pagamentos por segundo: os 60 pagamentos levam cerca de 12s para serem processados (60 ÷ 5), e quem só queria ver os produtos espera na mesma fila.

**O timeout limita quanto tempo se perde em cada chamada, mas não evita as chamadas inúteis.** Parar de chamar um serviço que está falhando é o papel do **Circuit Breaker** (Passo 2).
