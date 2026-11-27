package br.com.ecommerce.loja.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.web.client.RestClient;

/**
 * Um RestClient (cliente HTTP) para cada serviço.
 *
 * PASSO 1 - Timeout: cada cliente tem connect-timeout e read-timeout.
 * Estourou o limite -> o RestClient lança ResourceAccessException e a thread é liberada.
 */
@Configuration
public class RestClientConfig {

    @Bean
    public RestClient catalogoRestClient(RestClient.Builder builder, ServicosProperties props) {
        return criar(builder, props.getCatalogo());
    }

    @Bean
    public RestClient pagamentoRestClient(RestClient.Builder builder, ServicosProperties props) {
        return criar(builder, props.getPagamento());
    }

    @Bean
    public RestClient entregaRestClient(RestClient.Builder builder, ServicosProperties props) {
        return criar(builder, props.getEntrega());
    }

    private RestClient criar(RestClient.Builder builder, ServicosProperties.Servico servico) {
        SimpleClientHttpRequestFactory factory = new SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(servico.getConnectTimeout());
        factory.setReadTimeout(servico.getReadTimeout());
        return builder.clone()
                .baseUrl(servico.getUrl())
                .requestFactory(factory)
                .build();
    }
}
