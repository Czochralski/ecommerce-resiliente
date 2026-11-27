package br.com.ecommerce.entrega.controller;

import br.com.ecommerce.entrega.model.FreteResponse;
import br.com.ecommerce.entrega.service.FreteService;
import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Positive;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/entregas")
@RequiredArgsConstructor
public class EntregaController {

    private final FreteService freteService;

    /**
     * Exemplo: GET /entregas/frete?cepDestino=60160-230&pesoKg=2.5
     */
    @GetMapping("/frete")
    public FreteResponse calcularFrete(
            @RequestParam @Pattern(regexp = "\\d{5}-?\\d{3}", message = "CEP inválido") String cepDestino,
            @RequestParam(defaultValue = "1.0") @Positive @DecimalMax("1000") double pesoKg) {
        return freteService.calcular(cepDestino, pesoKg);
    }
}
