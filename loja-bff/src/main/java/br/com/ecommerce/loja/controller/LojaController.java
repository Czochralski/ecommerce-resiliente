package br.com.ecommerce.loja.controller;

import br.com.ecommerce.loja.client.CatalogoClient;
import br.com.ecommerce.loja.client.EntregaClient;
import br.com.ecommerce.loja.client.PagamentoClient;
import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import br.com.ecommerce.loja.client.dto.ProdutoDto;
import br.com.ecommerce.loja.dto.CheckoutRequest;
import br.com.ecommerce.loja.dto.CheckoutResponse;
import br.com.ecommerce.loja.service.CheckoutService;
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
 */
@RestController
@RequestMapping("/api/loja")
@RequiredArgsConstructor
public class LojaController {

    private final CatalogoClient catalogoClient;
    private final PagamentoClient pagamentoClient;
    private final EntregaClient entregaClient;
    private final CheckoutService checkoutService;

    @GetMapping("/produtos")
    public List<ProdutoDto> listarProdutos() {
        return catalogoClient.listarProdutos();
    }

    @GetMapping("/produtos/{id}")
    public ProdutoDto buscarProduto(@PathVariable Long id) {
        return catalogoClient.buscarProduto(id);
    }

    @PostMapping("/pagamentos")
    public PagamentoDto pagar(@Valid @RequestBody PagamentoRequestDto request) {
        return pagamentoClient.processar(request);
    }

    @GetMapping("/frete")
    public FreteDto calcularFrete(@RequestParam String cepDestino,
                                  @RequestParam(defaultValue = "1.0") double pesoKg) {
        return entregaClient.calcularFrete(cepDestino, pesoKg);
    }

    @PostMapping("/checkout")
    public CheckoutResponse checkout(@Valid @RequestBody CheckoutRequest request) {
        return checkoutService.finalizar(request);
    }
}
