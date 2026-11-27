package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.FreteDto;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

/**
 * Cliente HTTP do Serviço de Entrega. Sem nenhuma proteção ainda.
 */
@Component
@RequiredArgsConstructor
public class EntregaClient {

    @Qualifier("entregaRestClient")
    private final RestClient restClient;

    public FreteDto calcularFrete(String cepDestino, double pesoKg) {
        return restClient.get()
                .uri(uri -> uri.path("/entregas/frete")
                        .queryParam("cepDestino", cepDestino)
                        .queryParam("pesoKg", pesoKg)
                        .build())
                .retrieve()
                .body(FreteDto.class);
    }
}
