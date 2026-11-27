package br.com.ecommerce.pagamento.chaos;

import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Liga/desliga a simulação de falhas em tempo de execução.
 * <pre>
 * GET    /chaos                                          -> configuração atual
 * PUT    /chaos  {"mode":"LATENCY","latencyMs":3000}     -> altera
 * DELETE /chaos                                          -> volta ao normal (NONE)
 * </pre>
 */
@RestController
@RequestMapping("/chaos")
@RequiredArgsConstructor
public class ChaosController {

    private final ChaosService chaosService;

    @GetMapping
    public ChaosSettings consultar() {
        return chaosService.consultar();
    }

    @PutMapping
    public ChaosSettings configurar(@RequestBody ChaosSettings settings) {
        return chaosService.configurar(settings);
    }

    @DeleteMapping
    public ChaosSettings resetar() {
        return chaosService.resetar();
    }
}
