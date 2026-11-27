package br.com.ecommerce.loja.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Lê o bloco "servicos:" do application.yml.
 */
@Data
@ConfigurationProperties(prefix = "servicos")
public class ServicosProperties {

    private Servico catalogo = new Servico();
    private Servico pagamento = new Servico();
    private Servico entrega = new Servico();

    @Data
    public static class Servico {
        private String url;
        // PASSO 1: aqui entram connectTimeout e readTimeout
    }
}
