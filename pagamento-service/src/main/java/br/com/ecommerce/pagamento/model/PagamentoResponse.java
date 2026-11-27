package br.com.ecommerce.pagamento.model;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.math.BigDecimal;
import java.time.Instant;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class PagamentoResponse {

    private String transacaoId;
    private String pedidoId;
    private BigDecimal valor;
    private String metodo;
    private StatusPagamento status;
    private String mensagem;
    private Instant processadoEm;
}
