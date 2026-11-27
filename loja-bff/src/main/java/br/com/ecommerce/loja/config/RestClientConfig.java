package br.com.ecommerce.loja.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.client.JdkClientHttpRequestFactory;
import org.springframework.web.client.RestClient;

import java.net.http.HttpClient;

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
        // Cliente HTTP do próprio Java (java.net.http.HttpClient).
        // PASSO 2 (correção): antes era SimpleClientHttpRequestFactory (HttpURLConnection). Com ela, num POST
        // o timeout só estourava na leitura da resposta e chegava como RestClientException genérica (HTTP 500).
        // Com o HttpClient do Java, o timeout sempre chega como ResourceAccessException -> HTTP 504.
        HttpClient httpClient = HttpClient.newBuilder()
                .connectTimeout(servico.getConnectTimeout())   // tempo máximo para CONECTAR
                .version(HttpClient.Version.HTTP_1_1)
                .build();
        JdkClientHttpRequestFactory factory = new JdkClientHttpRequestFactory(httpClient);
        factory.setReadTimeout(servico.getReadTimeout());      // tempo máximo esperando a RESPOSTA
        return builder.clone()
                .baseUrl(servico.getUrl())
                .requestFactory(factory)
                .build();
    }
}
