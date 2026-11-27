package br.com.ecommerce.loja.common;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * PASSO 3 - Envelope das respostas da loja: além dos dados, diz se a resposta veio do
 * fallback e qual o estado do Circuit Breaker no momento.
 */
@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class RespostaApi<T> {

    private String circuitBreaker;
    private String estadoCircuitBreaker;
    private boolean fallback;
    private String mensagem;
    private T dados;
}
