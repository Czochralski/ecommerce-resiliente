package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.PagamentoDto;
import br.com.ecommerce.loja.client.dto.PagamentoRequestDto;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

/**
 * Cliente HTTP do Serviço de Pagamento. Sem nenhuma proteção ainda.
 */
@Component
@RequiredArgsConstructor
public class PagamentoClient {

    @Qualifier("pagamentoRestClient")
    private final RestClient restClient;

    public PagamentoDto processar(PagamentoRequestDto request) {
        return restClient.post()
                .uri("/pagamentos")
                .contentType(MediaType.APPLICATION_JSON)
                .body(request)
                .retrieve()
                .body(PagamentoDto.class);
    }
}
