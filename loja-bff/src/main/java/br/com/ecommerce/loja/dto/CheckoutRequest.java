package br.com.ecommerce.loja.dto;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

@Data
@NoArgsConstructor
@AllArgsConstructor
public class CheckoutRequest {

    @NotNull
    private Long produtoId;

    @Min(1)
    private int quantidade = 1;

    @NotBlank
    private String cepDestino;

    /** PIX, CARTAO ou BOLETO */
    @NotBlank
    private String metodoPagamento;
}
