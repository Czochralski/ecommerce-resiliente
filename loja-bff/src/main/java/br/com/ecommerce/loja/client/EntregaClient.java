package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.FreteDto;
import br.com.ecommerce.loja.common.FallbackMetrics;
import br.com.ecommerce.loja.common.MotivoFalha;
import br.com.ecommerce.loja.common.Resultado;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import io.github.resilience4j.retry.annotation.Retry;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.stereotype.Component;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.RestClient;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;

/**
 * Cliente HTTP do Serviço de Entrega.
 * PASSO 1: timeout. PASSO 2: Circuit Breaker. PASSO 3: fallback com tabela de frete de contingência. PASSO 5: Retry.
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class EntregaClient {

    @Qualifier("entregaRestClient")
    private final RestClient restClient;
    private final FallbackMetrics fallbackMetrics;   // PASSO 4

    /** PASSO 2: nome do Circuit Breaker; liga esta classe ao bloco resilience4j.circuitbreaker.instances.entrega do application.yml */
    public static final String CIRCUIT_BREAKER = "entrega";

    /** PASSO 3: tabela de contingência, conservadora (mais cara e mais lenta que a real). */
    private static final BigDecimal FRETE_CONTINGENCIA_BASE = new BigDecimal("34.90");
    private static final BigDecimal FRETE_CONTINGENCIA_POR_KG = new BigDecimal("3.00");
    private static final int PRAZO_CONTINGENCIA_DIAS = 12;

    // PASSO 5: @CircuitBreaker por FORA do @Retry (ordem definida no application.yml).
    // 1) o circuito decide se a chamada pode ser feita; 2) o Retry tenta até 3 vezes;
    // 3) só o resultado final conta na janela do circuito; 4) se falhar mesmo assim, o fallback responde.
    @CircuitBreaker(name = CIRCUIT_BREAKER, fallbackMethod = "calcularFreteFallback")
    @Retry(name = CIRCUIT_BREAKER)
    public Resultado<FreteDto> calcularFrete(String cepDestino, double pesoKg) {
        FreteDto frete = restClient.get()
                .uri(uri -> uri.path("/entregas/frete")
                        .queryParam("cepDestino", cepDestino)
                        .queryParam("pesoKg", pesoKg)
                        .build())
                .retrieve()
                .body(FreteDto.class);
        return Resultado.sucesso(frete);
    }

    // ------------------------------------------------------------------ PASSO 3: fallback

    public Resultado<FreteDto> calcularFreteFallback(String cepDestino, double pesoKg, Throwable causa) {
        if (causa instanceof HttpClientErrorException erroDoCliente) {
            throw erroDoCliente; // CEP inválido etc.
        }
        fallbackMetrics.registrar(CIRCUIT_BREAKER, causa);   // PASSO 4
        BigDecimal valor = FRETE_CONTINGENCIA_BASE
                .add(FRETE_CONTINGENCIA_POR_KG.multiply(BigDecimal.valueOf(pesoKg)))
                .setScale(2, RoundingMode.HALF_UP);
        FreteDto estimado = FreteDto.builder()
                .cepDestino(cepDestino)
                .regiao("Estimativa")
                .pesoKg(pesoKg)
                .valor(valor)
                .prazoDias(PRAZO_CONTINGENCIA_DIAS)
                .transportadora("Tabela de contingência")
                .calculadoEm(Instant.now())
                .build();
        log.warn("[fallback entrega] frete estimado para {}: R$ {}. Motivo: {}", cepDestino, valor, MotivoFalha.descrever(causa));
        return Resultado.contingencia(estimado,
                "Serviço de entrega instável (" + MotivoFalha.descrever(causa) + "): frete e prazo estimados pela tabela de contingência");
    }
}
