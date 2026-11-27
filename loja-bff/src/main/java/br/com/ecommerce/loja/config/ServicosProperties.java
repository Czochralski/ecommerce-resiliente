package br.com.ecommerce.loja.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;

import java.time.Duration;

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
        private Duration connectTimeout = Duration.ofSeconds(1);  // tempo máximo para CONECTAR
        private Duration readTimeout = Duration.ofSeconds(3);     // tempo máximo esperando a RESPOSTA
    }
}
