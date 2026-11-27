# Resiliência passo a passo: Catálogo, Pagamento e Entrega

Projeto didático: começamos com os microsserviços **sem nenhuma proteção** e aplicamos os padrões de resiliência **um de cada vez**, vendo em cada passo qual arquivo muda e qual problema é resolvido.

## Roteiro

| Passo | O que entra | Onde mexe | Problema que resolve |
|---|---|---|---|
| **0** | Serviços funcionando, sem proteção | (base) | Mostra o problema: falha em cascata |
| 1 | **Timeout** | `RestClientConfig`, `ServicosProperties`, `application.yml` | Threads presas para sempre |
| 2 | **Circuit Breaker escrito à mão** (classe própria, sem biblioteca) | nova classe `resiliencia/CircuitBreakerManual` + clients | Insistir num serviço que já está falhando |
| 3 | **Fallback** (cache, pagamento pendente, frete estimado) | clients | Erro exposto ao usuário |
| 4 | **Resilience4j** no lugar da classe manual (5 falhas, 10s aberto) | `pom.xml`, `application.yml`, `@CircuitBreaker` nos clients | Código pronto, testado e configurável |
| 5 | **Métricas: Actuator + Prometheus + Grafana** | `pom.xml`, `docker-compose.yml`, pasta `monitoring/` | Ver o circuito abrir e fechar |
| 6 | **Retry e Bulkhead** (complementares) | `application.yml` + anotações | Falhas rápidas e isolamento de threads |
| 7 | **APM: rastreamento distribuído** (OpenTelemetry + Grafana Tempo) | `docker-compose.yml`, agente Java | Ver o caminho de cada requisição entre os serviços |

Os comentários `// PASSO N` espalhados no código marcam onde cada coisa vai entrar.

---

## Passo 0: a base sem proteção

### Os serviços

| Serviço | Porta | O que faz |
|---|---|---|
| `catalogo-service` | 8081 | `GET /produtos`, `GET /produtos/{id}` |
| `pagamento-service` | 8082 | `POST /pagamentos` (aprova até R$ 20.000) |
| `entrega-service` | 8083 | `GET /entregas/frete?cepDestino=...&pesoKg=...` |
| `loja-bff` | 8080 | Porta de entrada: chama os três serviços |

Cada um dos três serviços também tem um endpoint `/chaos`, que é o nosso **sabotador**: com ele simulamos lentidão, timeout e erros sem mudar código. O `/chaos` **não faz parte da resiliência**; ele só cria os problemas que a resiliência vai resolver.

```bash
curl -X PUT localhost:8082/chaos -H 'Content-Type: application/json' -d '{"mode":"TIMEOUT","latencyMs":10000}'
curl -X DELETE localhost:8082/chaos      # volta ao normal
```

Os modos são: `NONE`, `LATENCY`, `TIMEOUT`, `ERROR` (sempre 503) e `INTERMITTENT` (`failureRate`% de 503).

### Onde fica cada coisa na loja-bff

```
loja-bff/src/main/java/br/com/ecommerce/loja/
├── config/
│   ├── ServicosProperties.java   lê o bloco "servicos:" do application.yml (URLs; no passo 1, os timeouts)
│   └── RestClientConfig.java     cria um cliente HTTP (RestClient) por serviço
├── client/                       <- ONDE A RESILIÊNCIA VAI FICAR
│   ├── CatalogoClient.java       toda chamada ao catálogo passa por aqui
│   ├── PagamentoClient.java      toda chamada ao pagamento passa por aqui
│   ├── EntregaClient.java        toda chamada à entrega passa por aqui
│   └── dto/                      objetos que vão e voltam pela rede
├── service/CheckoutService.java  fluxo de compra: catálogo -> entrega -> pagamento
└── controller/LojaController.java  endpoints /api/loja/... (só repassa para os clients)
```

**Por que a resiliência fica nos clients?** O client é o único lugar por onde **toda** chamada a um serviço passa. Protegendo ali, tanto o `LojaController` quanto o `CheckoutService` ficam protegidos sem mudar nada neles.

### Subindo

Se o projeto anterior (`ecommerce-resiliente`) estiver rodando, derrube-o primeiro (`docker compose down` na pasta dele), porque as portas são as mesmas.

```bash
docker compose up -d --build
curl localhost:8080/api/loja/produtos
```

### Vendo o problema acontecer

```bash
./scripts/demo-passo0.sh
# Windows: powershell -ExecutionPolicy Bypass -File .\scripts\demo-passo0.ps1
```

O que o script faz:

1. Mede a vitrine com tudo normal: responde em milissegundos.
2. Faz o Pagamento travar por 60s.
3. Dispara 12 pagamentos ao mesmo tempo. A loja foi configurada com só **10 threads** (`server.tomcat.threads.max: 10`), então todas ficam presas esperando o Pagamento.
4. Pede a **vitrine**, que usa só o Catálogo, e o Catálogo está saudável. Mesmo assim ela **não responde**: não sobrou thread na loja para atendê-la.

**Isso é a falha em cascata.** Um serviço lento derrubou funcionalidades que nem dependem dele. Os próximos passos vão resolver isso, um padrão por vez.
# ecommerce-resiliente
