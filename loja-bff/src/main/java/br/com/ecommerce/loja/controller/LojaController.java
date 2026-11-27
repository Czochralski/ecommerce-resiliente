package br.com.ecommerce.loja.controller;

import br.com.ecommerce.loja.client.CatalogoClient;
import br.com.ecommerce.loja.client.EntregaClient;
import br.com.ecommerce.loja.client.PagamentoClient;
import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import br.com.ecommerce.loja.client.dto.ProdutoDto;
import br.com.ecommerce.loja.common.RespostaApi;
import br.com.ecommerce.loja.common.Resultado;
import br.com.ecommerce.loja.dto.CheckoutRequest;
import br.com.ecommerce.loja.dto.CheckoutResponse;
import br.com.ecommerce.loja.service.CheckoutService;
import io.github.resilience4j.circuitbreaker.CircuitBreakerRegistry;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * API pública da loja. O controller só repassa para os clients:
 * a resiliência NÃO fica aqui, fica nos clients (pacote client).
 *
 * PASSO 3: as respostas vêm num envelope (RespostaApi) que mostra se vieram do fallback
 * e o estado do Circuit Breaker.
 */
@RestController
@RequestMapping("/api/loja")
@RequiredArgsConstructor
public class LojaController {

    private final CatalogoClient catalogoClient;
    private final PagamentoClient pagamentoClient;
    private final EntregaClient entregaClient;
    private final CheckoutService checkoutService;
    private final CircuitBreakerRegistry circuitBreakerRegistry;

    @GetMapping("/produtos")
    public RespostaApi<List<ProdutoDto>> listarProdutos() {
        return responder(CatalogoClient.CIRCUIT_BREAKER, catalogoClient.listarProdutos());
    }

    @GetMapping("/produtos/{id}")
    public RespostaApi<ProdutoDto> buscarProduto(@PathVariable Long id) {
        return responder(CatalogoClient.CIRCUIT_BREAKER, catalogoClient.buscarProduto(id));
    }

    @PostMapping("/pagamentos")
    public RespostaApi<PagamentoDto> pagar(@Valid @RequestBody PagamentoRequestDto request) {
        return responder(PagamentoClient.CIRCUIT_BREAKER, pagamentoClient.processar(request));
    }

    /** PASSO 3: pagamentos aceitos em contingência, aguardando o serviço voltar. */
    @GetMapping("/pagamentos/pendentes")
    public List<PagamentoDto> pagamentosPendentes() {
        return pagamentoClient.pendentes();
    }

    @GetMapping("/frete")
    public RespostaApi<FreteDto> calcularFrete(@RequestParam String cepDestino,
                                               @RequestParam(defaultValue = "1.0") double pesoKg) {
        return responder(EntregaClient.CIRCUIT_BREAKER, entregaClient.calcularFrete(cepDestino, pesoKg));
    }

    @PostMapping("/checkout")
    public CheckoutResponse checkout(@Valid @RequestBody CheckoutRequest request) {
        return checkoutService.finalizar(request);
    }

    private <T> RespostaApi<T> responder(String circuitBreaker, Resultado<T> resultado) {
        return RespostaApi.<T>builder()
                .circuitBreaker(circuitBreaker)
                .estadoCircuitBreaker(circuitBreakerRegistry.circuitBreaker(circuitBreaker).getState().name())
                .fallback(resultado.isFallback())
                .mensagem(resultado.getMensagem())
                .dados(resultado.getDados())
                .build();
    }
}
