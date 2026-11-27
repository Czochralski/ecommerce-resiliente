package br.com.ecommerce.loja.config;

import io.github.resilience4j.circuitbreaker.CircuitBreaker;
import io.github.resilience4j.circuitbreaker.CircuitBreakerRegistry;
import jakarta.annotation.PostConstruct;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * PASSO 2 - Escreve no log os eventos dos Circuit Breakers,
 * principalmente as transições de estado (CLOSED -> OPEN -> HALF_OPEN -> CLOSED).
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class CircuitBreakerEventLogger {

    private final CircuitBreakerRegistry registry;

    @PostConstruct
    void registrarListeners() {
        registry.getAllCircuitBreakers().forEach(this::registrar);
        registry.getEventPublisher().onEntryAdded(evento -> registrar(evento.getAddedEntry()));
    }

    private void registrar(CircuitBreaker circuitBreaker) {
        circuitBreaker.getEventPublisher()
                .onStateTransition(e -> log.warn("####### [CircuitBreaker:{}] TRANSIÇÃO DE ESTADO: {} #######",
                        e.getCircuitBreakerName(), e.getStateTransition()))
                .onError(e -> log.info("[CircuitBreaker:{}] falha registrada após {} ms: {}",
                        e.getCircuitBreakerName(), e.getElapsedDuration().toMillis(), e.getThrowable().toString()))
                .onCallNotPermitted(e -> log.info("[CircuitBreaker:{}] chamada BLOQUEADA (circuito aberto)",
                        e.getCircuitBreakerName()));
        log.info("Listener de eventos registrado para o Circuit Breaker '{}'", circuitBreaker.getName());
    }
}
