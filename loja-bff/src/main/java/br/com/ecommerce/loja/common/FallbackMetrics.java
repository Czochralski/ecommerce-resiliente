package br.com.ecommerce.loja.common;

import io.github.resilience4j.bulkhead.BulkheadFullException;
import io.github.resilience4j.circuitbreaker.CallNotPermittedException;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Component;

/**
 * PASSO 4 - Métrica customizada "loja_fallback_total{servico, motivo}".
 * O Resilience4j já publica as métricas do Circuit Breaker; esta conta quantas respostas
 * de CONTINGÊNCIA o usuário recebeu, e por quê.
 */
@Component
@RequiredArgsConstructor
public class FallbackMetrics {

    private final MeterRegistry meterRegistry;

    public void registrar(String servico, Throwable causa) {
        Counter.builder("loja.fallback")                 // no Prometheus vira loja_fallback_total
                .description("Respostas de contingência (fallback) entregues pela loja")
                .tag("servico", servico)
                .tag("motivo", motivo(causa))
                .register(meterRegistry)
                .increment();
    }

    private static String motivo(Throwable causa) {
        if (causa instanceof CallNotPermittedException) {
            return "circuito_aberto";
        }
        if (causa instanceof BulkheadFullException) {
            return "bulkhead_cheio";    // PASSO 5
        }
        return "falha_na_chamada";
    }
}
