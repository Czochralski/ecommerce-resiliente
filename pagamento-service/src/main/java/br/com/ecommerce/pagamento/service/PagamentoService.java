package br.com.ecommerce.pagamento.service;

import br.com.ecommerce.pagamento.chaos.ChaosService;
import br.com.ecommerce.pagamento.model.PagamentoRequest;
import br.com.ecommerce.pagamento.model.PagamentoResponse;
import br.com.ecommerce.pagamento.model.StatusPagamento;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ThreadLocalRandom;

@Slf4j
@Service
@RequiredArgsConstructor
public class PagamentoService {

    /** Regra antifraude simulada: valores acima deste limite são recusados. */
    private static final BigDecimal LIMITE_APROVACAO = new BigDecimal("20000.00");

    private final ChaosService chaosService;
    private final Map<String, PagamentoResponse> transacoes = new ConcurrentHashMap<>();

    public PagamentoResponse processar(PagamentoRequest request) {
        chaosService.aplicar("processarPagamento");
        simularComunicacaoComAdquirente();

        boolean aprovado = request.getValor().compareTo(LIMITE_APROVACAO) <= 0;
        PagamentoResponse response = PagamentoResponse.builder()
                .transacaoId("TX-" + UUID.randomUUID())
                .pedidoId(request.getPedidoId())
                .valor(request.getValor())
                .metodo(request.getMetodo().toUpperCase())
                .status(aprovado ? StatusPagamento.APROVADO : StatusPagamento.RECUSADO)
                .mensagem(aprovado ? "Pagamento aprovado" : "Pagamento recusado pela análise antifraude")
                .processadoEm(Instant.now())
                .build();

        transacoes.put(response.getTransacaoId(), response);
        log.info("Pagamento {} do pedido {} -> {}", response.getTransacaoId(), request.getPedidoId(), response.getStatus());
        return response;
    }

    public Optional<PagamentoResponse> buscar(String transacaoId) {
        return Optional.ofNullable(transacoes.get(transacaoId));
    }

    /** Latência "normal" de 50 a 150 ms para parecer uma integração real. */
    private static void simularComunicacaoComAdquirente() {
        try {
            Thread.sleep(ThreadLocalRandom.current().nextLong(50, 150));
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
