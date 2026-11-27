package br.com.ecommerce.loja.client;

import br.com.ecommerce.loja.client.dto.ProdutoDto;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

import java.util.List;

/**
 * Cliente HTTP do Serviço de Catálogo.
 *
 * Este é o "ponto de contato" da loja com o catálogo: toda chamada ao catálogo passa por aqui.
 * Por isso é AQUI que os padrões de resiliência serão aplicados nos próximos passos.
 */
@Component
@RequiredArgsConstructor
public class CatalogoClient {

    @Qualifier("catalogoRestClient")
    private final RestClient restClient;

    public List<ProdutoDto> listarProdutos() {
        return restClient.get()
                .uri("/produtos")
                .retrieve()
                .body(new ParameterizedTypeReference<List<ProdutoDto>>() { });
    }

    public ProdutoDto buscarProduto(Long id) {
        return restClient.get()
                .uri("/produtos/{id}", id)
                .retrieve()
                .body(ProdutoDto.class);
    }
}
