package br.com.ecommerce.loja.dto;

import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.ProdutoDto;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.math.BigDecimal;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class CheckoutResponse {

    private String pedidoId;
    private ProdutoDto produto;
    private int quantidade;
    private BigDecimal subtotal;
    private FreteDto frete;
    private BigDecimal total;
    private PagamentoDto pagamento;
}
