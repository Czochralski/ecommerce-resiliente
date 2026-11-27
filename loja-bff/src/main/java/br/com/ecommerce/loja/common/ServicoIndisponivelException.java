package br.com.ecommerce.loja.common;

/**
 * PASSO 3 - O serviço está fora E o fallback também não tem como responder
 * (ex.: o produto pedido não está no cache local).
 */
public class ServicoIndisponivelException extends RuntimeException {

    public ServicoIndisponivelException(String message, Throwable cause) {
        super(message, cause);
    }
}
