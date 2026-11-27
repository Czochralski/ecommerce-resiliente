package br.com.ecommerce.pagamento.chaos;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Valores padrão da simulação de falhas (application.yml, prefixo "chaos").
 */
@Data
@ConfigurationProperties(prefix = "chaos")
public class ChaosProperties {

    private ChaosMode mode = ChaosMode.NONE;
    private long latencyMs = 3000;
    private long timeoutMs = 10000;
    private int failureRate = 50;
}
