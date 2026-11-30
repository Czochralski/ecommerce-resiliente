package br.com.ecommerce.loja.common;

import io.github.resilience4j.bulkhead.BulkheadFullException;
import io.github.resilience4j.circuitbreaker.CallNotPermittedException;
import org.springframework.web.client.HttpStatusCodeException;
import org.springframework.web.client.ResourceAccessException;

/**
 * PASSO 3 - Descreve em texto curto por que o fallback foi acionado.
 * Não usa a mensagem crua da exceção: num erro HTTP ela traz o corpo inteiro da resposta do serviço.
 */
public final class MotivoFalha {

    private MotivoFalha() {
    }

    public static String descrever(Throwable causa) {
        if (causa instanceof CallNotPermittedException) {
            return "circuito ABERTO, a chamada nem foi feita";
        }
        if (causa instanceof BulkheadFullException) {
            return "limite de chamadas simultâneas atingido (bulkhead)";
        }
        if (causa instanceof HttpStatusCodeException http) {
            return "o serviço respondeu HTTP " + http.getStatusCode().value();
        }
        if (causa instanceof ResourceAccessException) {
            return "o serviço não respondeu (timeout ou fora do ar)";
        }
        return causa.getClass().getSimpleName();
    }
}
