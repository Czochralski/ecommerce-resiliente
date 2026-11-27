package br.com.ecommerce.loja.client.dto;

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
public class PagamentoRequestDto {

    @NotBlank
    private String pedidoId;

    @NotNull
    @Positive
    private BigDecimal valor;

    @NotBlank
    private String metodo;
}
