package br.com.ecommerce.loja.service;

import br.com.ecommerce.loja.client.CatalogoClient;
import br.com.ecommerce.loja.client.EntregaClient;
import br.com.ecommerce.loja.client.PagamentoClient;
import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import br.com.ecommerce.loja.client.dto.ProdutoDto;
import br.com.ecommerce.loja.dto.CheckoutRequest;
import br.com.ecommerce.loja.dto.CheckoutResponse;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.UUID;

/**
 * Fluxo de compra: Catálogo -> Entrega -> Pagamento.
 * PASSO 0: se qualquer um dos três falhar, o pedido inteiro falha.
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class CheckoutService {

    private final CatalogoClient catalogoClient;
    private final EntregaClient entregaClient;
    private final PagamentoClient pagamentoClient;

    public CheckoutResponse finalizar(CheckoutRequest request) {
        String pedidoId = "PED-" + UUID.randomUUID().toString().substring(0, 8).toUpperCase();

        ProdutoDto produto = catalogoClient.buscarProduto(request.getProdutoId());
        BigDecimal subtotal = produto.getPreco()
                .multiply(BigDecimal.valueOf(request.getQuantidade()))
                .setScale(2, RoundingMode.HALF_UP);

        double peso = (produto.getPesoKg() == null ? 1.0 : produto.getPesoKg()) * request.getQuantidade();
        FreteDto frete = entregaClient.calcularFrete(request.getCepDestino(), peso);
        BigDecimal total = subtotal.add(frete.getValor()).setScale(2, RoundingMode.HALF_UP);

        PagamentoDto pagamento = pagamentoClient.processar(
                new PagamentoRequestDto(pedidoId, total, request.getMetodoPagamento()));

        log.info("Checkout {} -> pagamento {}", pedidoId, pagamento.getStatus());
        return CheckoutResponse.builder()
                .pedidoId(pedidoId)
                .produto(produto)
                .quantidade(request.getQuantidade())
                .subtotal(subtotal)
                .frete(frete)
                .total(total)
                .pagamento(pagamento)
                .build();
    }
}
