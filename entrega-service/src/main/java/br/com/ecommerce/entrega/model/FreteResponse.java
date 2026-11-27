package br.com.ecommerce.entrega.model;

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
public class FreteResponse {

    private String cepOrigem;
    private String cepDestino;
    private String regiao;
    private Double pesoKg;
    private BigDecimal valor;
    private Integer prazoDias;
    private String transportadora;
    private Instant calculadoEm;
}
