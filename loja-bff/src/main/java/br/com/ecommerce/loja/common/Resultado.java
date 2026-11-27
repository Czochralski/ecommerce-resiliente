package br.com.ecommerce.loja.common;

import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * PASSO 3 - Resultado de uma chamada a um serviço protegido:
 * ou veio do próprio serviço, ou veio do FALLBACK (resposta de contingência).
 */
@Data
@NoArgsConstructor
@AllArgsConstructor
public class Resultado<T> {

    private T dados;
    private boolean fallback;
    private String mensagem;

    /** A resposta veio do serviço. */
    public static <T> Resultado<T> sucesso(T dados) {
        return new Resultado<>(dados, false, null);
    }

    /** A resposta veio do fallback; a mensagem explica o que aconteceu. */
    public static <T> Resultado<T> contingencia(T dados, String mensagem) {
        return new Resultado<>(dados, true, mensagem);
    }
}
