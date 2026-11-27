# E-commerce Resiliente: padrões de resiliência passo a passo

Registro de estudo da pós-graduação: um e-commerce com três microsserviços críticos (**Catálogo**, **Pagamento** e **Entrega**) em que os padrões de resiliência são aplicados **um de cada vez**. Cada commit é um passo: primeiro o sistema sem proteção, para o problema aparecer, depois cada padrão resolvendo uma parte dele.

**Stack:** Java 21 · Spring Boot 3.5 · Lombok · Docker Compose · Resilience4j, Prometheus, Grafana e OpenTelemetry nos passos finais.

## O desafio

Os três serviços sofrem com lentidão e indisponibilidade parcial, afetando a experiência do usuário. O objetivo é tornar a arquitetura resiliente:

- Circuit Breaker com **Resilience4j** em cada serviço, abrindo após **5 falhas consecutivas** e ficando **10 segundos** aberto antes de testar de novo;
- métricas do Circuit Breaker no **Prometheus** e painel no **Grafana**, ambos em Docker;
- simulação de falhas: **Pagamento com timeout**, **Entrega intermitente** e **Catálogo com alta latência**.

## Roteiro

| Passo | Padrão | Problema que resolve | Status |
|---|---|---|---|
| 0 | Sistema sem proteção | Mostra o problema: falha em cascata | ✅ |
| 1 | Timeout | Threads presas para sempre esperando um serviço lento | ⏳ |
| 2 | Circuit Breaker com Resilience4j | Insistir num serviço que já está falhando | ⏳ |
| 3 | Fallback | Erro exposto ao usuário | ⏳ |
| 4 | Métricas com Prometheus e Grafana | Ver o circuito abrir e fechar em tempo real | ⏳ |
| 5 | Retry e Bulkhead | Falhas rápidas e isolamento de threads | ⏳ |
| 6 | APM (OpenTelemetry + Grafana Tempo) | Ver o caminho de cada requisição entre os serviços | ⏳ |

Para ver o código de um passo específico, use o histórico de commits (ou as tags `passo-N`, quando existirem).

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

