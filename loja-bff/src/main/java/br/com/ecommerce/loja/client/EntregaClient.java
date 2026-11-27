package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.FreteDto;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

/**
 * Cliente HTTP do Serviço de Entrega. PASSO 1: timeout (RestClientConfig). PASSO 2: Circuit Breaker.
 */
@Component
@RequiredArgsConstructor
public class EntregaClient {

    @Qualifier("entregaRestClient")
    private final RestClient restClient;

    /** PASSO 2: nome do Circuit Breaker; liga esta classe ao bloco resilience4j.circuitbreaker.instances.entrega do application.yml */
    public static final String CIRCUIT_BREAKER = "entrega";

    // PASSO 2: toda chamada passa pelo Circuit Breaker "entrega". Com o circuito ABERTO,
    // o método nem executa: o Resilience4j lança CallNotPermittedException na hora.
    @CircuitBreaker(name = CIRCUIT_BREAKER)
    public FreteDto calcularFrete(String cepDestino, double pesoKg) {
        return restClient.get()
                .uri(uri -> uri.path("/entregas/frete")
                        .queryParam("cepDestino", cepDestino)
                        .queryParam("pesoKg", pesoKg)
                        .build())
                .retrieve()
                .body(FreteDto.class);
    }
}
