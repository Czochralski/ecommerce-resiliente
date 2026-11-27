package br.com.ecommerce.loja.client.dto;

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
public class PagamentoDto {

    private String transacaoId;
    private String pedidoId;
    private BigDecimal valor;
    private String metodo;
    /** APROVADO, RECUSADO ou PENDENTE (este último gerado pelo fallback). */
    private String status;
    private String mensagem;
    private Instant processadoEm;
}
