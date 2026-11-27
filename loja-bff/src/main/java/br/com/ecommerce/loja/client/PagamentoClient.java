package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

/**
 * Cliente HTTP do Serviço de Pagamento. PASSO 1: timeout (RestClientConfig). PASSO 2: Circuit Breaker.
 */
@Component
@RequiredArgsConstructor
public class PagamentoClient {

    @Qualifier("pagamentoRestClient")
    private final RestClient restClient;

    /** PASSO 2: nome do Circuit Breaker; liga esta classe ao bloco resilience4j.circuitbreaker.instances.pagamento do application.yml */
    public static final String CIRCUIT_BREAKER = "pagamento";

    // PASSO 2: toda chamada passa pelo Circuit Breaker "pagamento". Com o circuito ABERTO,
    // o método nem executa: o Resilience4j lança CallNotPermittedException na hora.
    @CircuitBreaker(name = CIRCUIT_BREAKER)
    public PagamentoDto processar(PagamentoRequestDto request) {
        return restClient.post()
                .uri("/pagamentos")
                .contentType(MediaType.APPLICATION_JSON)
                .body(request)
                .retrieve()
                .body(PagamentoDto.class);
    }
}
