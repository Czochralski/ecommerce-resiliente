package br.com.ecommerce.catalogo.chaos;

/**
 * Falha injetada propositalmente pela simulação.
 */
public class ChaosException extends RuntimeException {

    public ChaosException(String message) {
        super(message);
    }
}
