package br.com.ecommerce.pagamento.chaos;

/**
 * Tipos de falha que podem ser injetados no serviço para simular problemas reais.
 */
public enum ChaosMode {
    /** Funcionamento normal. */
    NONE,
    /** Alta latência: a resposta chega, mas demora (latencyMs). */
    LATENCY,
    /** Timeout: o serviço "trava" por muito tempo (latencyMs, padrão 10s) e o cliente desiste. */
    TIMEOUT,
    /** Todas as chamadas falham com HTTP 503. */
    ERROR,
    /** Falhas aleatórias: failureRate% das chamadas retornam HTTP 503. */
    INTERMITTENT
}
