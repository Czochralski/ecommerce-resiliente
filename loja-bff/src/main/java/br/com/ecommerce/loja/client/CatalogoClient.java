package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.ProdutoDto;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

import java.util.List;

/**
 * Cliente HTTP do Serviço de Catálogo.
 *
 * Este é o "ponto de contato" da loja com o catálogo: toda chamada ao catálogo passa por aqui.
 * Por isso é AQUI que os padrões de resiliência serão aplicados nos próximos passos.
 */
@Component
@RequiredArgsConstructor
public class CatalogoClient {

    @Qualifier("catalogoRestClient")
    private final RestClient restClient;

    /** PASSO 2: nome do Circuit Breaker; liga esta classe ao bloco resilience4j.circuitbreaker.instances.catalogo do application.yml */
    public static final String CIRCUIT_BREAKER = "catalogo";

    // PASSO 2: toda chamada passa pelo Circuit Breaker "catalogo". Com o circuito ABERTO,
    // o método nem executa: o Resilience4j lança CallNotPermittedException na hora.
    @CircuitBreaker(name = CIRCUIT_BREAKER)
    public List<ProdutoDto> listarProdutos() {
        return restClient.get()
                .uri("/produtos")
                .retrieve()
                .body(new ParameterizedTypeReference<List<ProdutoDto>>() { });
    }

    @CircuitBreaker(name = CIRCUIT_BREAKER)
    public ProdutoDto buscarProduto(Long id) {
        return restClient.get()
                .uri("/produtos/{id}", id)
                .retrieve()
                .body(ProdutoDto.class);
    }
}
