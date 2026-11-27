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
| 2 | Circuit Breaker com Resilience4j | Insistir num serviço que já está falhando | [`circuit-breaker`](https://github.com/Czochralski/ecommerce-resiliente/tree/circuit-breaker) | ✅ |
| 3 | Fallback | Erro exposto ao usuário | [`fallback`](https://github.com/Czochralski/ecommerce-resiliente/tree/fallback) | ✅ |
| 4 | Métricas com Prometheus e Grafana | Ver o circuito abrir e fechar em tempo real | [`metricas`](https://github.com/Czochralski/ecommerce-resiliente/tree/metricas) | ✅ |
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

---

## Passo 2: Circuit Breaker com Resilience4j

**Problema do Passo 1:** mesmo com timeout, a loja continua chamando um serviço que está falhando, e cada tentativa custa 2s de thread presa.

**Solução:** o Circuit Breaker observa as chamadas recentes. Depois de **5 falhas seguidas** ele **abre** e, por **10 segundos**, recusa as chamadas na hora, sem tocar no serviço. Depois ele vai para **HALF_OPEN**, deixa passar 3 chamadas de teste e decide se fecha (serviço recuperado) ou reabre.

```
CLOSED --(5 falhas seguidas)--> OPEN --(10s)--> HALF_OPEN --(3 testes OK)--> CLOSED
                                  ^                 |
                                  +--(teste falhou)-+
```

### Arquivos alterados (`loja-bff`)

| Arquivo | O que mudou |
|---|---|
| `pom.xml` | dependências `resilience4j-spring-boot3` e `spring-boot-starter-aop` |
| `src/main/resources/application.yml` | bloco `resilience4j.circuitbreaker` (as regras) + endpoints do Actuator |
| `client/CatalogoClient`, `PagamentoClient`, `EntregaClient` | anotação `@CircuitBreaker(name = "...")` nos métodos que chamam o serviço |
| `controller/ApiExceptionHandler.java` | circuito aberto (`CallNotPermittedException`) vira **503**; erro 5xx do serviço vira **502**; outras falhas de chamada (`RestClientException`) viram **504** se a causa for de rede, senão **502** |
| `config/RestClientConfig.java` | **correção do Passo 1:** `SimpleClientHttpRequestFactory` trocada por `JdkClientHttpRequestFactory` (ver abaixo) |
| `config/CircuitBreakerEventLogger.java` (novo) | escreve no log cada transição de estado |

### Onde fica cada coisa

**1. As regras: `application.yml`**

```yaml
resilience4j:
  circuitbreaker:
    configs:
      default:
        sliding-window-type: COUNT_BASED     # janela = últimas N chamadas
        sliding-window-size: 5               # N = 5
        minimum-number-of-calls: 5           # só avalia com 5 chamadas na janela
        failure-rate-threshold: 100          # abre só com 100% de falha = 5 falhas seguidas
        wait-duration-in-open-state: 10s     # 10s aberto
        automatic-transition-from-open-to-half-open-enabled: true
        permitted-number-of-calls-in-half-open-state: 3
        ignore-exceptions:
          - org.springframework.web.client.HttpClientErrorException   # 4xx não é falha do serviço
    instances:
      catalogo:
        base-config: default
        slow-call-duration-threshold: 2s     # acima de 2s = chamada lenta
        slow-call-rate-threshold: 100        # 5 lentas seguidas também abrem
      pagamento:
        base-config: default
      entrega:
        base-config: default
```

Janela de 5 com limiar de 100% significa que o circuito só abre quando **todas** as 5 últimas chamadas falharam: um sucesso no meio derruba a taxa para 80%. Na prática, isso é "5 falhas consecutivas".

**2. A ligação: a anotação no client**

```java
@CircuitBreaker(name = "pagamento")
public PagamentoDto processar(PagamentoRequestDto request) { ... }
```

O `name` liga o método à instância `resilience4j.circuitbreaker.instances.pagamento` do YAML. A anotação funciona por **AOP**: o Spring cria um proxy em volta do client, e o proxy consulta o Circuit Breaker antes de deixar o método executar. Com o circuito aberto, o método nem roda e o Resilience4j lança `CallNotPermittedException`.

**3. O que o usuário recebe: `ApiExceptionHandler`**

| Situação | Exceção | Resposta | Tempo |
|---|---|---|---|
| Serviço lento além do timeout | `ResourceAccessException` | 504 | ~2s |
| Serviço respondeu 5xx | `HttpServerErrorException` | 502 | rápido |
| **Circuito aberto** | `CallNotPermittedException` | **503** | **milissegundos** |

**4. Onde ver o estado**

- `GET http://localhost:8080/actuator/circuitbreakers`: estado e taxas de cada circuito;
- `GET http://localhost:8080/actuator/circuitbreakerevents`: histórico de eventos;
- log da loja (`docker compose logs -f loja-bff`): linhas `TRANSIÇÃO DE ESTADO: CLOSED_TO_OPEN`.

### Correção do Passo 1: timeout respondendo 500

Nos testes dos Passos 1 e 2, o pagamento com timeout respondia **HTTP 500**, e não 504. O timeout funcionava (a loja desistia em ~2s), mas a exceção não era a esperada.

**Causa:** a `SimpleClientHttpRequestFactory` usa o `HttpURLConnection`. Numa requisição **com corpo** (o `POST /pagamentos`), ela envia o corpo e só espera a resposta depois, quando o `RestClient` vai ler o status. O timeout estourava nessa leitura e chegava como uma `RestClientException` genérica, não como `ResourceAccessException`. Como nenhum handler tratava essa exceção, o resultado era 500. Nos `GET` (catálogo, frete) isso não acontecia.

**Correção:**
- `RestClientConfig` passou a usar a `JdkClientHttpRequestFactory` (o `HttpClient` do próprio Java), em que o timeout sempre chega como `ResourceAccessException` → **504**;
- o `ApiExceptionHandler` ganhou um handler de segurança para `RestClientException`: se a causa for de rede, responde 504.

O Circuit Breaker não foi afetado: ele conta qualquer exceção como falha, então abriu corretamente mesmo com o 500.

### Teste

Este teste roda na tag `circuit-breaker`:

```bash
git checkout circuit-breaker
docker compose up -d --build
```

Um cenário para cada simulação pedida no desafio:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo2.ps1 pagamento
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo2.ps1 entrega
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo2.ps1 catalogo
```

| Cenário | Simulação | O que demonstra |
|---|---|---|
| `pagamento` | Pagamento com timeout (trava 60s) | 5 timeouts abrem o circuito; depois as respostas caem para milissegundos; HALF_OPEN reabre com o serviço ainda ruim e fecha quando ele se recupera |
| `entrega` | Entrega intermitente (70% de erro) | Falhas soltas não abrem; só 5 falhas seguidas |
| `catalogo` | Catálogo com alta latência (3s) | 5 chamadas **lentas** (sem erro nenhum) também abrem o circuito |

### Resultado obtido

**Cenário `pagamento` (timeout):**

```
1) Tudo normal
  #1   HTTP 200 em  0,21s | circuito CLOSED    | ok
  #2   HTTP 200 em  0,16s | circuito CLOSED    | ok

2) Pagamento trava por 60s (a loja desiste em 2s pelo timeout do Passo 1)
  #3   HTTP 504 em  2,06s | circuito CLOSED    | timeout: esperou e desistiu
  #4   HTTP 504 em  2,05s | circuito CLOSED    | timeout: esperou e desistiu
  #5   HTTP 504 em  2,05s | circuito CLOSED    | timeout: esperou e desistiu
  #6   HTTP 504 em  2,05s | circuito CLOSED    | timeout: esperou e desistiu
  #7   HTTP 504 em  2,05s | circuito OPEN      | timeout: esperou e desistiu
  #8   HTTP 503 em  0,04s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  #9   HTTP 503 em  0,04s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  #10  HTTP 503 em  0,04s | circuito OPEN      | circuito ABERTO: nem chamou o serviço

3) O ataque que travou a loja no Passo 1: 60 pagamentos de uma vez, com o circuito ABERTO
  vitr HTTP 200 em  0,05s | circuito CLOSED    | ok

4) Após 10s o circuito vai para HALF_OPEN e deixa passar 3 chamadas de teste
   estado agora: HALF_OPEN
  #11  HTTP 504 em  2,05s | circuito HALF_OPEN | timeout: esperou e desistiu
  #12  HTTP 504 em  2,05s | circuito HALF_OPEN | timeout: esperou e desistiu
  #13  HTTP 504 em  2,05s | circuito OPEN      | timeout: esperou e desistiu
  #14  HTTP 503 em  0,05s | circuito OPEN      | circuito ABERTO: nem chamou o serviço

5) Pagamento recuperado
  #15  HTTP 200 em  0,19s | circuito HALF_OPEN | ok
  #16  HTTP 200 em  0,15s | circuito HALF_OPEN | ok
  #17  HTTP 200 em  0,12s | circuito CLOSED    | ok
  #18  HTTP 200 em  0,11s | circuito CLOSED    | ok
```

**Cenário `entrega` (intermitente, 70% de erro):**

```
30 cálculos de frete, um a cada 0,5s:
  #1   HTTP 502 em  0,04s | circuito CLOSED    | o serviço respondeu com erro
  #2   HTTP 502 em  0,01s | circuito CLOSED    | o serviço respondeu com erro
  #3   HTTP 502 em  0,01s | circuito CLOSED    | o serviço respondeu com erro
  #4   HTTP 200 em  0,03s | circuito CLOSED    | ok
  #5   HTTP 200 em  0,01s | circuito CLOSED    | ok
  #6   HTTP 200 em  0,01s | circuito CLOSED    | ok
  #7   HTTP 502 em  0,01s | circuito CLOSED    | o serviço respondeu com erro
  #8   HTTP 502 em  0,01s | circuito CLOSED    | o serviço respondeu com erro
  #9   HTTP 502 em  0,01s | circuito CLOSED    | o serviço respondeu com erro
  #10  HTTP 502 em  0,01s | circuito CLOSED    | o serviço respondeu com erro
  #11  HTTP 502 em  0,01s | circuito OPEN      | o serviço respondeu com erro
  #12  HTTP 503 em  0,00s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  ...  (#13 a #30 iguais: 503 em ~0,00s, circuito OPEN)

Ainda instável: após 10s aberto, o HALF_OPEN testa o serviço com 3 chamadas
  #31  HTTP 502 em  0,01s | circuito HALF_OPEN | o serviço respondeu com erro
  #32  HTTP 502 em  0,01s | circuito HALF_OPEN | o serviço respondeu com erro
  #33  HTTP 502 em  0,01s | circuito OPEN      | o serviço respondeu com erro
  #34  HTTP 503 em  0,00s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  ...  (#35 a #38 iguais)

Entrega estabilizada
  #39  HTTP 200 em  0,01s | circuito HALF_OPEN | ok
  #40  HTTP 200 em  0,01s | circuito HALF_OPEN | ok
  #41  HTTP 200 em  0,01s | circuito CLOSED    | ok
  #42  HTTP 200 em  0,01s | circuito CLOSED    | ok
```

**Cenário `catalogo` (alta latência, 3s):**

```
1) Tudo normal
  #1   HTTP 200 em  0,02s | circuito CLOSED    | ok

2) Catálogo passa a responder em 3s (o limite de chamada LENTA é 2s)
  #2   HTTP 200 em  3,01s | circuito CLOSED    | ok
  #3   HTTP 200 em  3,02s | circuito CLOSED    | ok
  #4   HTTP 200 em  3,02s | circuito CLOSED    | ok
  #5   HTTP 200 em  3,02s | circuito CLOSED    | ok
  #6   HTTP 200 em  3,01s | circuito OPEN      | ok
  #7   HTTP 503 em  0,01s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  #8   HTTP 503 em  0,00s | circuito OPEN      | circuito ABERTO: nem chamou o serviço
  #9   HTTP 503 em  0,00s | circuito OPEN      | circuito ABERTO: nem chamou o serviço

3) Latência normalizada
  #10  HTTP 200 em  0,01s | circuito HALF_OPEN | ok
  #11  HTTP 200 em  0,01s | circuito HALF_OPEN | ok
  #12  HTTP 200 em  0,01s | circuito CLOSED    | ok
  #13  HTTP 200 em  0,01s | circuito CLOSED    | ok
```

### Conclusão

O Circuit Breaker cumpriu o requisito do desafio nos três cenários: **abriu após 5 falhas consecutivas e ficou 10s aberto antes de testar o serviço de novo**.

- **Pagamento com timeout:** as 5 primeiras falhas custaram ~2,05s cada (504). Na 5ª (#7) o circuito abriu e, a partir daí, as respostas caíram para **0,04s** (503), porque a loja deixou de chamar o Pagamento. O ataque de 60 pagamentos, que no Passo 1 deixou a vitrine em **11,52s**, agora a deixou em **0,05s**: as chamadas são recusadas na hora e não prendem threads. O ciclo completo apareceu: em HALF_OPEN, com o serviço ainda travado, os 3 testes falharam e o circuito **reabriu** (#13); com o serviço recuperado, os 3 testes passaram e ele **fechou** (#17).
- **Entrega intermitente:** falhas soltas não abriram o circuito. As 3 falhas de #1 a #3 foram interrompidas pelo sucesso em #4. Só a sequência de **5 falhas seguidas** (#7 a #11) abriu. No HALF_OPEN, a entrega ainda instável falhou nos 3 testes e o circuito reabriu; depois de estabilizada, fechou.
- **Catálogo com alta latência:** nenhuma chamada falhou, todas responderam 200, mas em ~3s. Mesmo assim, 5 chamadas **lentas** seguidas (acima de 2s) abriram o circuito. O Circuit Breaker protege contra lentidão, não só contra erro.

**O que ainda falta:** com o circuito aberto, o usuário recebe **503**. A loja está protegida, mas a experiência do usuário ainda não: a vitrine fica sem produtos e o pagamento é recusado. Entregar uma resposta alternativa útil em vez do erro é o papel do **Fallback** (Passo 3).

Este passo também corrigiu o 500 do Passo 1 (ver *Correção do Passo 1* acima): o timeout agora responde **504**.

---

## Passo 3: Fallback

**Problema do Passo 2:** com o circuito aberto, a loja fica protegida, mas o usuário recebe **503**: a vitrine fica vazia, o frete não é calculado e o pagamento é recusado.

**Solução:** um **fallback** (resposta de contingência) para cada serviço. Quando a chamada falha, ou nem é feita porque o circuito está aberto, o Resilience4j chama um método alternativo que devolve algo útil em vez do erro.

| Serviço | Fallback | Por que faz sentido para o negócio |
|---|---|---|
| Catálogo | Produtos do **cache local**, alimentado a cada resposta boa | Catálogo muda pouco: uma vitrine um pouco desatualizada é melhor que uma vitrine vazia |
| Pagamento | Pagamento registrado como **PENDENTE** numa fila | O pedido não se perde, e nunca se aprova um pagamento sem o banco |
| Entrega | Frete pela **tabela de contingência** (R$ 34,90 + R$ 3,00/kg, 12 dias) | Uma estimativa conservadora permite fechar a compra |

### Arquivos alterados (`loja-bff`)

| Arquivo | O que mudou |
|---|---|
| `client/CatalogoClient`, `PagamentoClient`, `EntregaClient` | `fallbackMethod` no `@CircuitBreaker` + os métodos de fallback; cache (catálogo) e fila de pendentes (pagamento) |
| `common/Resultado.java` (novo) | o que os clients devolvem: os dados + se vieram do fallback + mensagem |
| `common/RespostaApi.java` (novo) | envelope das respostas da loja: dados, `fallback`, `mensagem` e estado do circuito |
| `common/MotivoFalha.java` (novo) | descreve em texto por que o fallback foi acionado |
| `common/ServicoIndisponivelException.java` (novo) | quando nem o fallback consegue responder (produto fora do cache) |
| `controller/LojaController.java` | respostas em `RespostaApi` + `GET /api/loja/pagamentos/pendentes` |
| `service/CheckoutService.java` e `dto/CheckoutResponse.java` | pedido em **modo degradado** (`modoDegradado`, `avisos`) quando alguma parte veio do fallback |
| `controller/ApiExceptionHandler.java` | 4xx relançado pelo fallback mantém o status (ex.: 404); sem contingência possível → 503 |

### Onde fica cada coisa

**1. A ligação: `fallbackMethod` na anotação**

```java
@CircuitBreaker(name = CIRCUIT_BREAKER, fallbackMethod = "processarFallback")
public Resultado<PagamentoDto> processar(PagamentoRequestDto request) { ... }
```

**2. O fallback: mesma assinatura + `Throwable`**

```java
public Resultado<PagamentoDto> processarFallback(PagamentoRequestDto request, Throwable causa) {
    if (causa instanceof HttpClientErrorException erroDoCliente) {
        throw erroDoCliente;   // 4xx é erro de quem chamou: não vira contingência
    }
    PagamentoDto pendente = ...status("PENDENTE")...;
    pendentes.add(pendente);
    return Resultado.contingencia(pendente, "Serviço de pagamento indisponível (...): pagamento registrado como PENDENTE");
}
```

Regras do Resilience4j para o fallback:

- os **mesmos parâmetros** do método original, mais um `Throwable` no final, e o **mesmo tipo de retorno**;
- ele é chamado em **qualquer** exceção: na falha da chamada (timeout, 5xx) e também com o circuito aberto (`CallNotPermittedException`);
- inclusive nas exceções do `ignore-exceptions`. Por isso o fallback **relança os 4xx**: um produto inexistente tem que continuar sendo 404, não um produto do cache.

**3. A resposta: o usuário vê que é contingência**

```json
{
  "circuitBreaker": "pagamento",
  "estadoCircuitBreaker": "OPEN",
  "fallback": true,
  "mensagem": "Serviço de pagamento indisponível (circuito ABERTO, a chamada nem foi feita): pagamento registrado como PENDENTE",
  "dados": { "transacaoId": "PENDENTE-...", "status": "PENDENTE", "...": "..." }
}
```

### Teste

Este teste roda na tag `fallback`:

```bash
git checkout fallback
docker compose up -d --build
```

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo3.ps1 pagamento
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo3.ps1 entrega
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo3.ps1 catalogo
powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo3.ps1 checkout
```

| Cenário | O que demonstra |
|---|---|
| `pagamento` | Os 504/503 do Passo 2 viram **200 com pagamento PENDENTE**; a fila de pendentes guarda os pedidos |
| `entrega` | Toda chamada responde 200: frete real quando o serviço responde, estimado quando falha |
| `catalogo` | Com o circuito aberto, a vitrine vem do **cache**, instantânea, em vez do 503 |
| `checkout` | Com Pagamento e Entrega com problema ao mesmo tempo, o pedido é aceito em **modo degradado** |

### Resultado obtido

**Cenário `pagamento` (timeout):**

```
1) Tudo normal
  #1   HTTP 200 em  0,30s | circuito CLOSED    | fallback=false | status=APROVADO transacao=TX-3a9d0f57-2d10-4
  #2   HTTP 200 em  0,10s | circuito CLOSED    | fallback=false | status=APROVADO transacao=TX-1848e478-d304-4

2) Pagamento trava por 60s
  #3   HTTP 200 em  2,02s | circuito CLOSED    | fallback=true  | status=PENDENTE transacao=PENDENTE-483544f9-
  #4   HTTP 200 em  2,02s | circuito CLOSED    | fallback=true  | status=PENDENTE transacao=PENDENTE-e1df1c25-
  #5   HTTP 200 em  2,02s | circuito CLOSED    | fallback=true  | status=PENDENTE transacao=PENDENTE-2a0e7375-
  #6   HTTP 200 em  2,01s | circuito CLOSED    | fallback=true  | status=PENDENTE transacao=PENDENTE-b60957c6-
  #7   HTTP 200 em  2,02s | circuito OPEN      | fallback=true  | status=PENDENTE transacao=PENDENTE-0a1172fe-
  #8   HTTP 200 em  0,01s | circuito OPEN      | fallback=true  | status=PENDENTE transacao=PENDENTE-f4c373e8-
  #9   HTTP 200 em  0,05s | circuito OPEN      | fallback=true  | status=PENDENTE transacao=PENDENTE-9ffa8a40-

3) Fila de pendentes (GET /api/loja/pagamentos/pendentes): 7 pagamento(s) novo(s), nenhum pedido perdido

4) Pagamento recuperado
  #10  HTTP 200 em  0,12s | circuito HALF_OPEN | fallback=false | status=APROVADO transacao=TX-0f02fc49-58bf-4
  #11  HTTP 200 em  0,12s | circuito HALF_OPEN | fallback=false | status=APROVADO transacao=TX-535c41a4-df52-4
  #12  HTTP 200 em  0,12s | circuito CLOSED    | fallback=false | status=APROVADO transacao=TX-67a4b7fd-d2d8-4
  #13  HTTP 200 em  0,13s | circuito CLOSED    | fallback=false | status=APROVADO transacao=TX-22ac4530-6c80-4
```

**Cenário `entrega` (intermitente, 50% de erro):**

```
20 cálculos de frete, um a cada 0,5s:
  #1   HTTP 200 em  0,04s | circuito CLOSED    | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #2   HTTP 200 em  0,02s | circuito CLOSED    | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #3   HTTP 200 em  0,02s | circuito CLOSED    | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #4   HTTP 200 em  0,02s | circuito CLOSED    | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #5   HTTP 200 em  0,02s | circuito OPEN      | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #6   HTTP 200 em  0,01s | circuito OPEN      | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  ...  (#7 a #20 iguais: circuito OPEN, frete da tabela de contingência)

Ainda instável: se o circuito abriu, após 10s o HALF_OPEN testa o serviço com 3 chamadas
  #21  HTTP 200 em  0,02s | circuito HALF_OPEN | fallback=false | frete R$ 37.90 em 9 dias (Correios)
  #22  HTTP 200 em  0,02s | circuito HALF_OPEN | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #23  HTTP 200 em  0,02s | circuito CLOSED    | fallback=false | frete R$ 37.90 em 9 dias (Correios)
  #24  HTTP 200 em  0,02s | circuito CLOSED    | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)
  #25  HTTP 200 em  0,02s | circuito CLOSED    | fallback=false | frete R$ 37.90 em 9 dias (Correios)
  #26  HTTP 200 em  0,02s | circuito CLOSED    | fallback=true  | frete R$ 40.90 em 12 dias (Tabela de contingência)

Entrega estabilizada
  #27  HTTP 200 em  0,02s | circuito CLOSED    | fallback=false | frete R$ 37.90 em 9 dias (Correios)
  ...  (#28 a #30 iguais)
```

**Cenário `catalogo` (alta latência, 3s):**

```
1) Tudo normal (esta resposta alimenta o cache da loja)
  #1   HTTP 200 em  0,03s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine

2) Catálogo passa a responder em 3s
  #2   HTTP 200 em  3,02s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine
  #3   HTTP 200 em  3,02s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine
  #4   HTTP 200 em  3,02s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine
  #5   HTTP 200 em  3,02s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine
  #6   HTTP 200 em  3,02s | circuito OPEN      | fallback=false | 6 produto(s) na vitrine
  #7   HTTP 200 em  0,01s | circuito OPEN      | fallback=true  | 6 produto(s) na vitrine
  #8   HTTP 200 em  0,01s | circuito OPEN      | fallback=true  | 6 produto(s) na vitrine
  #9   HTTP 200 em  0,01s | circuito OPEN      | fallback=true  | 6 produto(s) na vitrine

3) Latência normalizada
  #10  HTTP 200 em  0,02s | circuito HALF_OPEN | fallback=false | 6 produto(s) na vitrine
  #11  HTTP 200 em  0,01s | circuito HALF_OPEN | fallback=false | 6 produto(s) na vitrine
  #12  HTTP 200 em  0,02s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine
  #13  HTTP 200 em  0,02s | circuito CLOSED    | fallback=false | 6 produto(s) na vitrine
```

**Cenário `checkout` (Pagamento travado + Entrega fora do ar):**

```
1) Checkout normal
   pedido PED-737FF33D: status=CONFIRMADO modoDegradado=False total=R$ 633,55

2) Pagamento travado e Entrega fora do ar
   pedido PED-3F96BEB0 em 2,02s: status=AGUARDANDO_PAGAMENTO modoDegradado=True total=R$ 635,70
   avisos:
     - Serviço de entrega instável (o serviço respondeu HTTP 503): frete e prazo estimados pela tabela de contingência
     - Serviço de pagamento indisponível (o serviço não respondeu (timeout ou fora do ar)): pagamento registrado como PENDENTE
```

### Conclusão

Com o fallback, **nenhuma chamada devolveu erro ao usuário** nos quatro cenários: todas responderam HTTP 200, com o campo `fallback` indicando quando a resposta veio da contingência.

- **Pagamento com timeout:** os 504/503 do Passo 2 viraram pagamentos **PENDENTE**. Os 7 pedidos feitos durante a falha foram para a fila de pendentes: nenhum se perdeu, e nenhum foi aprovado sem o banco. O Circuit Breaker continua trabalhando junto: as 5 primeiras chamadas ainda esperaram o timeout (~2s), mas depois que o circuito abriu o fallback respondeu em **0,01s**.
- **Entrega intermitente:** o usuário sempre recebeu um frete. Com o circuito fechado, as respostas alternaram entre o frete real (R$ 37,90 em 9 dias, Correios) e o estimado (R$ 40,90 em 12 dias, tabela de contingência), conforme o serviço respondia ou falhava (#23 a #26). Um detalhe: no HALF_OPEN, 2 dos 3 testes passaram (#21 e #23) e o circuito **fechou** mesmo com uma falha (#22). Com o limiar de 100%, ele só reabre se os 3 testes falharem.
- **Catálogo com alta latência:** enquanto o serviço estava só lento, a vitrine veio dele (`fallback=false`, 3s). Quando o circuito abriu, ela passou a vir do **cache, com os 6 produtos, em 0,01s**, em vez do 503 do Passo 2.
- **Checkout:** com dois serviços com problema **ao mesmo tempo**, o pedido foi aceito em 2,02s em **modo degradado** (`AGUARDANDO_PAGAMENTO`), com dois avisos claros. O total subiu de R$ 633,55 para R$ 635,70 porque o frete de contingência é propositalmente conservador.

O fallback é uma **decisão de negócio**: cada serviço tem uma contingência que faz sentido para ele (cache, pendência, estimativa), e o usuário é informado quando a resposta não é a definitiva.

**O que ainda falta:** tudo isso só é visível pelo terminal e pelos logs. Ninguém da equipe saberia que o pagamento ficou 10 minutos em contingência. Monitorar os circuitos e os fallbacks em tempo real é o papel das **métricas com Prometheus e Grafana** (Passo 4).

---

## Passo 4: Métricas com Prometheus e Grafana

**Problema do Passo 3:** a resiliência funciona, mas só é visível no terminal e nos logs. Ninguém da equipe saberia que o Pagamento passou 10 minutos em contingência, nem quantos clientes receberam frete estimado.

**Solução:** transformar o comportamento dos circuitos em **métricas**, coletá-las com o **Prometheus** e exibi-las em tempo real num painel do **Grafana**.

```
serviços (Micrometer) --/actuator/prometheus--> Prometheus (coleta a cada 5s) --PromQL--> Grafana (painel)
```

### Arquivos alterados

| Arquivo | O que mudou |
|---|---|
| `loja-bff/pom.xml` | `resilience4j-micrometer` (publica as métricas dos circuitos) e `micrometer-registry-prometheus` (formato do Prometheus) |
| `*-service/pom.xml` (os 3 serviços) | `micrometer-registry-prometheus` |
| `application.yml` (os 4) | endpoint `/actuator/prometheus` exposto + tag `application` em todas as métricas |
| `loja-bff/.../common/FallbackMetrics.java` (novo) | métrica customizada `loja_fallback_total{servico, motivo}` |
| `loja-bff/.../client/*Client.java` | cada fallback registra a métrica |
| `*-service/.../chaos/ChaosService.java` | métrica `chaos_injecoes_total{mode}`: quantas falhas a simulação injetou |
| `docker-compose.yml` | containers `prometheus` (porta 9090) e `grafana` (porta 3000) |
| `monitoring/prometheus/prometheus.yml` (novo) | quais serviços o Prometheus coleta e de quanto em quanto tempo |
| `monitoring/grafana/provisioning/` (novo) | datasource do Prometheus + provider do painel, carregados automaticamente |
| `monitoring/grafana/dashboards/resilience4j-circuit-breakers.json` (novo) | o painel |

### Onde fica cada coisa

**1. Gerar as métricas: Micrometer**

O Micrometer é a "fachada" de métricas do Spring Boot. Com o `resilience4j-micrometer` no classpath, o Resilience4j registra sozinho as métricas de cada circuito. Com o `micrometer-registry-prometheus`, o Actuator passa a expô-las no formato do Prometheus:

```yaml
management:
  endpoints:
    web:
      exposure:
        include: health,info,circuitbreakers,circuitbreakerevents,prometheus,metrics
  metrics:
    tags:
      application: ${spring.application.name}   # identifica o serviço em cada métrica
```

Basta abrir http://localhost:8080/actuator/prometheus para ver as métricas em texto.

**2. Uma métrica própria: `FallbackMetrics`**

```java
Counter.builder("loja.fallback")                 // no Prometheus vira loja_fallback_total
        .tag("servico", servico)                 // catalogo, pagamento ou entrega
        .tag("motivo", causa instanceof CallNotPermittedException ? "circuito_aberto" : "falha_na_chamada")
        .register(meterRegistry)
        .increment();
```

**3. Coletar: `monitoring/prometheus/prometheus.yml`**

```yaml
global:
  scrape_interval: 5s
scrape_configs:
  - job_name: loja-bff
    metrics_path: /actuator/prometheus
    static_configs:
      - targets: ["loja-bff:8080"]
  - job_name: servicos
    metrics_path: /actuator/prometheus
    static_configs:
      - targets: [catalogo-service:8081, pagamento-service:8082, entrega-service:8083]
```

O Prometheus funciona por *pull*: ele vai até cada serviço buscar as métricas. Os nomes `loja-bff:8080` etc. são os nomes dos serviços no `docker-compose`.

**4. Exibir: Grafana provisionado**

O Grafana sobe já com o datasource do Prometheus e o painel carregados dos arquivos em `monitoring/grafana/`, sem configuração manual.

### As métricas usadas no painel

| Métrica | Tipo | O que significa |
|---|---|---|
| `resilience4j_circuitbreaker_state{name, state}` | gauge | 1 no estado atual do circuito, 0 nos outros |
| `resilience4j_circuitbreaker_calls_seconds_count{kind}` | timer | chamadas por resultado: `successful`, `failed`, `ignored` |
| `resilience4j_circuitbreaker_not_permitted_calls_total` | counter | chamadas bloqueadas com o circuito aberto |
| `resilience4j_circuitbreaker_failure_rate` | gauge | % de falhas na janela de 5 chamadas (-1 = janela incompleta) |
| `resilience4j_circuitbreaker_slow_call_rate` | gauge | % de chamadas lentas na janela |
| `resilience4j_circuitbreaker_buffered_calls{kind}` | gauge | chamadas na janela, por resultado |
| `loja_fallback_total{servico, motivo}` | counter | respostas de contingência (métrica própria) |
| `chaos_injecoes_total{mode}` | counter | falhas injetadas pela simulação (métrica própria) |
| `http_server_requests_seconds` | timer | latência medida dentro de cada serviço (Spring Boot) |

### Os painéis

| Painel | O que mostra |
|---|---|
| **Estado atual** | CLOSED (verde), OPEN (vermelho), HALF_OPEN (amarelo) de cada circuito |
| **Linha do tempo dos estados** | quando cada circuito abriu, quanto tempo ficou aberto e quando fechou |
| **Falhas registradas / chamadas bloqueadas** | totais desde o início |
| **Chamadas por segundo por resultado** | sucesso, falha e bloqueio ao longo do tempo |
| **Taxa de falhas e de chamadas lentas (%)** | sobe até a linha vermelha de 100% no momento em que o circuito abre |
| **Chamadas na janela deslizante** | a janela de 5 chamadas que decide a abertura |
| **Latência média das chamadas protegidas** | despenca quando o circuito abre (o fallback responde na hora) |
| **Respostas de contingência por segundo** | fallbacks por serviço e motivo |
| **Latência nos serviços / falhas injetadas** | o lado dos serviços: o que a simulação está fazendo |

O estado vira número para caber num gráfico: `0 = CLOSED`, `1 = OPEN`, `2 = HALF_OPEN`, com a consulta `max by (name) (state{state="open"}) + 2 * max by (name) (state{state="half_open"})`.

### Teste

Este teste roda na tag `metricas`:

```bash
git checkout metricas
docker compose up -d --build
```

O `--build` reconstrói os **4 serviços**, porque todos ganharam a dependência do Prometheus, e sobe os containers novos do Prometheus e do Grafana.

1. Confira se está tudo de pé:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo4.ps1 verificar
   ```
   Os 4 alvos devem aparecer como **up** no Prometheus (também visível em http://localhost:9090/targets).
2. Abra o Grafana em http://localhost:3000 (usuário `admin`, senha `admin`). O painel **"E-commerce Resiliente - Circuit Breakers (Resilience4j)"** abre como página inicial.
3. Com o painel aberto ao lado, rode o roteiro (~3 minutos):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo4.ps1 roteiro
   ```

| Fase | Duração | O que acontece | O que ver no Grafana |
|---|---|---|---|
| 1 | 30s | Tudo normal | Tudo verde, chamadas com sucesso |
| 2 | 40s | Pagamento com timeout | `pagamento` em OPEN, latência caindo, fallbacks subindo |
| 3 | 40s | Pagamento recuperado; Entrega intermitente (60%) | `pagamento` fecha; `entrega` oscila entre os estados |
| 4 | 40s | Catálogo com alta latência (3s) | taxa de chamadas lentas do `catalogo` em 100%, circuito abre |
| 5 | 30s | Tudo normal | todos voltam a CLOSED |

### Resultado obtido

**Verificação do monitoramento:**

```
   [ok] loja-bff expõe /actuator/prometheus (18 séries de resilience4j_circuitbreaker_state)
   [up] Prometheus -> loja-bff:8080
   [up] Prometheus -> catalogo-service:8081
   [up] Prometheus -> pagamento-service:8082
   [up] Prometheus -> entrega-service:8083
   [ok] Grafana no ar (versão 11.3.0) -> http://localhost:3000  (admin / admin)
```

**Prometheus coletando os 4 serviços** (http://localhost:9090/targets):

![Alvos do Prometheus](docs/evidencias/passo4-prometheus-targets.png)

**Roteiro de ~3 minutos com tráfego contínuo** (estado dos circuitos a cada 5s):

```
Fase 1 (30s): tudo normal
   [ 30s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   ...    (igual até o fim da fase)

Fase 2 (40s): Pagamento com TIMEOUT
   [ 40s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   [ 35s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED
   [ 30s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED
   [ 25s] catalogo=CLOSED    pagamento=HALF_OPEN entrega=CLOSED
   [ 20s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED
   [ 15s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED
   [  9s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED
   [  4s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED

Fase 3 (40s): Pagamento recuperado, Entrega INTERMITENTE (60%)
   [ 40s] catalogo=CLOSED    pagamento=OPEN      entrega=CLOSED
   [ 35s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   [ 30s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   [ 25s] catalogo=CLOSED    pagamento=CLOSED    entrega=OPEN
   [ 20s] catalogo=CLOSED    pagamento=CLOSED    entrega=HALF_OPEN
   [ 15s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   [ 10s] catalogo=CLOSED    pagamento=CLOSED    entrega=OPEN
   [  4s] catalogo=CLOSED    pagamento=CLOSED    entrega=OPEN

Fase 4 (40s): Entrega estável, Catálogo com ALTA LATÊNCIA (3s)
   [ 40s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   [ 35s] catalogo=OPEN      pagamento=CLOSED    entrega=CLOSED
   [ 30s] catalogo=OPEN      pagamento=CLOSED    entrega=CLOSED
   [ 25s] catalogo=HALF_OPEN pagamento=CLOSED    entrega=CLOSED
   [ 20s] catalogo=OPEN      pagamento=CLOSED    entrega=CLOSED
   [ 15s] catalogo=OPEN      pagamento=CLOSED    entrega=CLOSED
   [ 10s] catalogo=HALF_OPEN pagamento=CLOSED    entrega=CLOSED
   [  4s] catalogo=OPEN      pagamento=CLOSED    entrega=CLOSED

Fase 5 (30s): tudo normal de novo
   [ 30s] catalogo=OPEN      pagamento=CLOSED    entrega=CLOSED
   [ 25s] catalogo=CLOSED    pagamento=CLOSED    entrega=CLOSED
   ...    (igual até o fim da fase)

Fim do roteiro: 356 rodadas de tráfego (1068 requisições).
```

**Painel do Grafana durante o roteiro:**

![Painel do Grafana após o roteiro](docs/evidencias/passo4-grafana-painel.png)

O que o painel mostra:

- **Estado atual:** os três circuitos de volta a CLOSED, depois do roteiro.
- **Falhas registradas:** entrega 28, pagamento 14 e **catálogo 0**. O catálogo abriu **sem nenhuma falha**: só por lentidão.
- **Chamadas bloqueadas pelo circuito aberto:** catálogo 70, pagamento 66 e entrega 38. Foram chamadas que nem chegaram ao serviço doente e foram respondidas na hora pelo fallback.
- **Linha do tempo dos estados:** os períodos em vermelho (OPEN) e amarelo (HALF_OPEN) de cada circuito, na ordem do roteiro: pagamento (fase 2), entrega (fase 3) e catálogo (fase 4).
- **Taxa de falhas na janela:** chega a 100%, a linha vermelha, exatamente quando o circuito abre.

### Conclusão

O monitoramento passou a mostrar em tempo real o que antes só aparecia no terminal. O Prometheus coletou as métricas dos **4 serviços** a cada 5s, e o painel do Grafana subiu já configurado, sem nenhum passo manual.

O roteiro, com **1.068 requisições** em ~3 minutos, mostrou o ciclo dos três circuitos sob tráfego contínuo:

- **Pagamento com timeout:** abriu em menos de 5s e ficou alternando entre OPEN e HALF_OPEN enquanto o serviço continuava travado. A cada 10s o circuito testava o serviço, os testes falhavam e ele reabria. Assim que o serviço voltou (início da fase 3), fechou em menos de 5s.
- **Entrega intermitente (60%):** com o tráfego contínuo, as sequências de 5 falhas apareceram várias vezes, e o circuito oscilou entre CLOSED, OPEN e HALF_OPEN dentro da mesma fase. É o comportamento esperado para um serviço instável, e não totalmente fora.
- **Catálogo com alta latência:** abriu por **lentidão**, sem nenhum erro, e repetiu o ciclo OPEN → HALF_OPEN → OPEN enquanto o serviço seguia lento. Na fase 5, com a latência normalizada, fechou.

O painel confirma os números: **0 falhas** registradas no catálogo, que mesmo assim abriu (por lentidão), e **174 chamadas bloqueadas** no total (70 + 66 + 38). Sem o Circuit Breaker, cada uma delas teria ido a um serviço doente, e no caso do pagamento esperado 2s de timeout.

A métrica própria `loja_fallback_total` complementa as do Resilience4j: além de saber **que** o circuito abriu, a equipe vê **quantos usuários** receberam uma resposta de contingência, e por quê (falha na chamada ou circuito aberto).

Com isso o desafio fica completo: **Circuit Breaker** nos três serviços (Passo 2), **simulação** dos três cenários de falha (Passos 2 e 3) e **métricas no Prometheus e no Grafana**, rodando em Docker (Passo 4).

**O que ainda dá para melhorar:** as métricas mostram *quanto* e *quando*, mas não o caminho de uma requisição específica entre os serviços ("este checkout levou 2s, e 2s foram esperando o Pagamento"). Isso é o papel do **APM com rastreamento distribuído** (Passo 6). Antes dele vem o Passo 5, com **Retry e Bulkhead**, padrões que complementam o Circuit Breaker.
