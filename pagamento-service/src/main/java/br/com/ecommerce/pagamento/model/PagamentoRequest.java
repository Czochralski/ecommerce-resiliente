package br.com.ecommerce.pagamento.model;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.math.BigDecimal;

@Data
@NoArgsConstructor
@AllArgsConstructor
public class PagamentoRequest {

    @NotBlank
    private String pedidoId;

    @NotNull
    @Positive
    private BigDecimal valor;

    /** PIX, CARTAO ou BOLETO */
    @NotBlank
    private String metodo;
}
