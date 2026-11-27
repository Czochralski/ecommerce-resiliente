package br.com.ecommerce.loja.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.client.RestClient;

/**
 * Um RestClient (cliente HTTP) para cada serviço.
 *
 * PASSO 0: nenhum timeout configurado. Se o serviço travar, a loja espera
 * indefinidamente, com a thread presa durante toda a espera.
 */
@Configuration
public class RestClientConfig {

    @Bean
    public RestClient catalogoRestClient(RestClient.Builder builder, ServicosProperties props) {
        return builder.clone().baseUrl(props.getCatalogo().getUrl()).build();
    }

    @Bean
    public RestClient pagamentoRestClient(RestClient.Builder builder, ServicosProperties props) {
        return builder.clone().baseUrl(props.getPagamento().getUrl()).build();
    }

    @Bean
    public RestClient entregaRestClient(RestClient.Builder builder, ServicosProperties props) {
        return builder.clone().baseUrl(props.getEntrega().getUrl()).build();
    }
}
