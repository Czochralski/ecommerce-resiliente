package br.com.ecommerce.pagamento.chaos;

import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * Configuração de falha ativa no momento. Campos nulos assumem os valores padrão de {@link ChaosProperties}.
 */
@Data
@NoArgsConstructor
@AllArgsConstructor
public class ChaosSettings {

    private ChaosMode mode;
    private Long latencyMs;
    private Integer failureRate;
}
