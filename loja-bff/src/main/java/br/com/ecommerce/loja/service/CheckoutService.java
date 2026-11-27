package br.com.ecommerce.loja.service;

import br.com.ecommerce.loja.client.CatalogoClient;
import br.com.ecommerce.loja.client.EntregaClient;
import br.com.ecommerce.loja.client.PagamentoClient;
import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import br.com.ecommerce.loja.client.dto.ProdutoDto;
import br.com.ecommerce.loja.common.Resultado;
import br.com.ecommerce.loja.dto.CheckoutRequest;
import br.com.ecommerce.loja.dto.CheckoutResponse;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/**
 * Fluxo de compra: Catálogo -> Entrega -> Pagamento.
 * PASSO 3: mesmo com serviços falhando, o pedido é concluído em "modo degradado"
 * graças aos fallbacks, com a lista de avisos do que veio da contingência.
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
        List<String> avisos = new ArrayList<>();

        Resultado<ProdutoDto> produtoRes = catalogoClient.buscarProduto(request.getProdutoId());
        coletarAviso(avisos, produtoRes);
        ProdutoDto produto = produtoRes.getDados();
        BigDecimal subtotal = produto.getPreco()
                .multiply(BigDecimal.valueOf(request.getQuantidade()))
                .setScale(2, RoundingMode.HALF_UP);

        double peso = (produto.getPesoKg() == null ? 1.0 : produto.getPesoKg()) * request.getQuantidade();
        Resultado<FreteDto> freteRes = entregaClient.calcularFrete(request.getCepDestino(), peso);
        coletarAviso(avisos, freteRes);
        FreteDto frete = freteRes.getDados();
        BigDecimal total = subtotal.add(frete.getValor()).setScale(2, RoundingMode.HALF_UP);

        Resultado<PagamentoDto> pagamentoRes = pagamentoClient.processar(
                new PagamentoRequestDto(pedidoId, total, request.getMetodoPagamento()));
        coletarAviso(avisos, pagamentoRes);
        PagamentoDto pagamento = pagamentoRes.getDados();

        String status = switch (pagamento.getStatus()) {
            case "APROVADO" -> "CONFIRMADO";
            case "PENDENTE" -> "AGUARDANDO_PAGAMENTO";
            default -> "PAGAMENTO_RECUSADO";
        };

        log.info("Checkout {} -> {} (modo degradado: {})", pedidoId, status, !avisos.isEmpty());
        return CheckoutResponse.builder()
                .pedidoId(pedidoId)
                .status(status)
                .produto(produto)
                .quantidade(request.getQuantidade())
                .subtotal(subtotal)
                .frete(frete)
                .total(total)
                .pagamento(pagamento)
                .modoDegradado(!avisos.isEmpty())
                .avisos(avisos)
                .build();
    }

    private static void coletarAviso(List<String> avisos, Resultado<?> resultado) {
        if (resultado.isFallback()) {
            avisos.add(resultado.getMensagem());
        }
    }
}
