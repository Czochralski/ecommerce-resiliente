package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.ProdutoDto;
import br.com.ecommerce.loja.common.FallbackMetrics;
import br.com.ecommerce.loja.common.MotivoFalha;
import br.com.ecommerce.loja.common.Resultado;
import br.com.ecommerce.loja.common.ServicoIndisponivelException;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.stereotype.Component;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.RestClient;

import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Cliente HTTP do Serviço de Catálogo.
 * PASSO 1: timeout (RestClientConfig). PASSO 2: Circuit Breaker. PASSO 3: fallback com cache local.
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class CatalogoClient {

    @Qualifier("catalogoRestClient")
    private final RestClient restClient;
    private final FallbackMetrics fallbackMetrics;   // PASSO 4

    /** PASSO 2: nome do Circuit Breaker; liga esta classe ao bloco resilience4j.circuitbreaker.instances.catalogo do application.yml */
    public static final String CIRCUIT_BREAKER = "catalogo";

    /** PASSO 3: cache de contingência, alimentado a cada resposta BEM-SUCEDIDA do catálogo. */
    private final Map<Long, ProdutoDto> cache = new ConcurrentHashMap<>();

    // PASSO 2: toda chamada passa pelo Circuit Breaker "catalogo".
    // PASSO 3: se a chamada falhar OU o circuito estiver aberto, o Resilience4j chama o fallbackMethod.
    @CircuitBreaker(name = CIRCUIT_BREAKER, fallbackMethod = "listarProdutosFallback")
    public Resultado<List<ProdutoDto>> listarProdutos() {
        List<ProdutoDto> produtos = restClient.get()
                .uri("/produtos")
                .retrieve()
                .body(new ParameterizedTypeReference<List<ProdutoDto>>() { });
        if (produtos != null) {
            produtos.forEach(p -> cache.put(p.getId(), p));
        }
        return Resultado.sucesso(produtos);
    }

    @CircuitBreaker(name = CIRCUIT_BREAKER, fallbackMethod = "buscarProdutoFallback")
    public Resultado<ProdutoDto> buscarProduto(Long id) {
        ProdutoDto produto = restClient.get()
                .uri("/produtos/{id}", id)
                .retrieve()
                .body(ProdutoDto.class);
        if (produto != null) {
            cache.put(produto.getId(), produto);
        }
        return Resultado.sucesso(produto);
    }

    // ------------------------------------------------------------------ PASSO 3: fallbacks
    // Regra do Resilience4j: o fallback tem os MESMOS parâmetros do método original
    // + um Throwable no final, e o MESMO tipo de retorno.

    public Resultado<List<ProdutoDto>> listarProdutosFallback(Throwable causa) {
        fallbackMetrics.registrar(CIRCUIT_BREAKER, causa);   // PASSO 4
        List<ProdutoDto> doCache = cache.values().stream()
                .sorted(Comparator.comparing(ProdutoDto::getId))
                .toList();
        log.warn("[fallback catalogo] listarProdutos -> {} produto(s) do cache. Motivo: {}",
                doCache.size(), MotivoFalha.descrever(causa));
        return Resultado.contingencia(doCache,
                "Catálogo indisponível ou lento: exibindo " + doCache.size()
                        + " produto(s) do cache local (" + MotivoFalha.descrever(causa) + ")");
    }

    public Resultado<ProdutoDto> buscarProdutoFallback(Long id, Throwable causa) {
        if (causa instanceof HttpClientErrorException erroDoCliente) {
            throw erroDoCliente; // ex.: 404 - não é falha do serviço, repassa ao cliente
        }
        fallbackMetrics.registrar(CIRCUIT_BREAKER, causa);   // PASSO 4
        ProdutoDto produto = cache.get(id);
        if (produto == null) {
            throw new ServicoIndisponivelException(
                    "Catálogo indisponível e o produto " + id + " não está no cache local", causa);
        }
        log.warn("[fallback catalogo] buscarProduto({}) -> cache. Motivo: {}", id, MotivoFalha.descrever(causa));
        return Resultado.contingencia(produto, "Catálogo indisponível ou lento: dados do produto vieram do cache local");
    }
}
