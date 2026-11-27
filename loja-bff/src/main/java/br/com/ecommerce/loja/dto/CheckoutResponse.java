package br.com.ecommerce.loja.dto;

import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.ProdutoDto;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.math.BigDecimal;
import java.util.List;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class CheckoutResponse {

    private String pedidoId;
    /** PASSO 3: CONFIRMADO, AGUARDANDO_PAGAMENTO ou PAGAMENTO_RECUSADO */
    private String status;
    private ProdutoDto produto;
    private int quantidade;
    private BigDecimal subtotal;
    private FreteDto frete;
    private BigDecimal total;
    private PagamentoDto pagamento;
    /** PASSO 3: true quando alguma parte do pedido foi atendida por fallback */
    private boolean modoDegradado;
    /** PASSO 3: o que veio da contingência */
    private List<String> avisos;
}
