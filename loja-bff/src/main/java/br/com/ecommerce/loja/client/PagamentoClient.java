package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import br.com.ecommerce.loja.common.FallbackMetrics;
import br.com.ecommerce.loja.common.MotivoFalha;
import br.com.ecommerce.loja.common.Resultado;
import io.github.resilience4j.bulkhead.annotation.Bulkhead;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.RestClient;

import java.time.Instant;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Cliente HTTP do Serviço de Pagamento.
 * PASSO 1: timeout. PASSO 2: Circuit Breaker. PASSO 3: fallback que registra o pagamento como PENDENTE. PASSO 5: Bulkhead.
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class PagamentoClient {

    @Qualifier("pagamentoRestClient")
    private final RestClient restClient;
    private final FallbackMetrics fallbackMetrics;   // PASSO 4

    /** PASSO 2: nome do Circuit Breaker; liga esta classe ao bloco resilience4j.circuitbreaker.instances.pagamento do application.yml */
    public static final String CIRCUIT_BREAKER = "pagamento";

    /** PASSO 3: pagamentos aceitos em contingência, à espera do serviço voltar (em produção seria uma fila). */
    private final List<PagamentoDto> pendentes = new CopyOnWriteArrayList<>();

    @CircuitBreaker(name = CIRCUIT_BREAKER, fallbackMethod = "processarFallback")
    // PASSO 5: no máximo 3 pagamentos em andamento ao mesmo tempo (application.yml, resilience4j.bulkhead).
    // Acima disso, BulkheadFullException -> fallback (PENDENTE), sem ocupar mais threads da loja.
    @Bulkhead(name = CIRCUIT_BREAKER)
    public Resultado<PagamentoDto> processar(PagamentoRequestDto request) {
        PagamentoDto pagamento = restClient.post()
                .uri("/pagamentos")
                .contentType(MediaType.APPLICATION_JSON)
                .body(request)
                .retrieve()
                .body(PagamentoDto.class);
        return Resultado.sucesso(pagamento);
    }

    public List<PagamentoDto> pendentes() {
        return List.copyOf(pendentes);
    }

    // ------------------------------------------------------------------ PASSO 3: fallback
    // Nunca aprovamos um pagamento sem o banco: o pedido NÃO se perde, fica PENDENTE para reprocessar.

    public Resultado<PagamentoDto> processarFallback(PagamentoRequestDto request, Throwable causa) {
        if (causa instanceof HttpClientErrorException erroDoCliente) {
            throw erroDoCliente; // dados inválidos: não é falha do serviço
        }
        fallbackMetrics.registrar(CIRCUIT_BREAKER, causa);   // PASSO 4
        PagamentoDto pendente = PagamentoDto.builder()
                .transacaoId("PENDENTE-" + UUID.randomUUID())
                .pedidoId(request.getPedidoId())
                .valor(request.getValor())
                .metodo(request.getMetodo())
                .status("PENDENTE")
                .mensagem("Pagamento recebido; será processado assim que o serviço normalizar")
                .processadoEm(Instant.now())
                .build();
        pendentes.add(pendente);
        log.warn("[fallback pagamento] pedido {} ficou PENDENTE ({} na fila). Motivo: {}",
                request.getPedidoId(), pendentes.size(), MotivoFalha.descrever(causa));
        return Resultado.contingencia(pendente,
                "Serviço de pagamento indisponível (" + MotivoFalha.descrever(causa) + "): pagamento registrado como PENDENTE");
    }
}
