package br.com.ecommerce.entrega.chaos;

/**
 * Falha injetada propositalmente pela simulação.
 */
public class ChaosException extends RuntimeException {

    public ChaosException(String message) {
        super(message);
    }
}
